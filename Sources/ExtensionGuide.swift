import AppKit

/// Walks the user through adding the extension to a Chromium browser (Chrome, Arc, Brave, Edge, Vivaldi).
/// A small window that stays in front while they work in the browser, so the steps never have to be
/// remembered, and that notices by itself when the extension connects. The alert it replaces was gone
/// after one click, and told people to paste an address that had been copied in secret.
final class ExtensionGuide: NSObject, NSWindowDelegate {
    struct Choice { let id: String; let name: String }

    /// The browsers whose extensions page isn't chrome://extensions.
    private static let pages = [
        "com.microsoft.edgemac": "edge://extensions", "com.brave.Browser": "brave://extensions",
        "com.vivaldi.Vivaldi": "vivaldi://extensions", "company.thebrowser.Browser": "arc://extensions",
        "com.operasoftware.Opera": "opera://extensions", "com.operasoftware.OperaGX": "opera://extensions",
        "com.naver.Whale": "whale://extensions", "ru.yandex.desktop.yandex-browser": "browser://extensions",
        "com.brave.Browser.beta": "brave://extensions", "com.brave.Browser.nightly": "brave://extensions",
        "com.microsoft.edgemac.Beta": "edge://extensions", "com.microsoft.edgemac.Dev": "edge://extensions",
    ]
    private static var current: ExtensionGuide?
    private static let width: CGFloat = 440

    /// Shows the guide, or brings the one that's open to the front.
    @discardableResult
    static func show(_ choices: [Choice], preferring front: String?, folder: URL) -> ExtensionGuide {
        if let current { current.window.makeKeyAndOrderFront(nil); return current }
        let guide = ExtensionGuide(choices, preferring: front, folder: folder)
        current = guide
        guide.window.center()
        guide.window.makeKeyAndOrderFront(nil)
        return guide
    }

    private(set) var window: NSWindow!
    private let choices: [Choice]
    private let folder: URL
    private let popup = NSPopUpButton()
    private let heading = NSTextField.label("", Look.rounded(22))
    private let openButton: InkButton
    private let status = NSTextField.wrapping("", .systemFont(ofSize: 13), .labelColor, width: 280)
    private let spinner = NSProgressIndicator()
    private let tick = NSImageView(image: NSImage(systemSymbolName: "checkmark.circle.fill",
                                                  accessibilityDescription: "Connected") ?? NSImage())
    private let close: NSButton
    private var poll: Timer?
    private var startedAt = Date()
    private(set) var isConnected = false

    private var chosen: Choice { choices[max(0, popup.indexOfSelectedItem)] }

    init(_ choices: [Choice], preferring front: String?, folder: URL) {
        self.choices = choices
        self.folder = folder
        openButton = InkButton(title: "Open Extensions", target: nil, action: #selector(openExtensions))
        close = NSButton(title: "Not now", target: nil, action: #selector(closeWindow))
        super.init()
        for choice in choices { popup.addItem(withTitle: choice.name) }
        if let index = choices.firstIndex(where: { $0.id == front }) { popup.selectItem(at: index) }
        build()
        refresh()
        poll = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in self?.check() }
        check()
    }

    // MARK: Layout

    private func build() {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: Self.width, height: 100),
                              styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.title = "Add Grabbit to your browser"
        window.titlebarAppearsTransparent = true
        window.isMovableByWindowBackground = true
        window.isReleasedWhenClosed = false
        // In front of the browser, so the steps stay in sight while the user does them there.
        window.level = .floating
        window.delegate = self
        self.window = window

        openButton.target = self
        close.target = self
        close.bezelStyle = .rounded
        popup.target = self
        popup.action = #selector(browserChanged)
        popup.isHidden = choices.count < 2
        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.isIndeterminate = true
        spinner.startAnimation(nil)
        tick.symbolConfiguration = .init(pointSize: 16, weight: .semibold)
        tick.contentTintColor = Look.caught
        tick.isHidden = true

        let intro = NSTextField.wrapping("Three short steps. This window stays here while you do them.",
                                         .systemFont(ofSize: 13), .secondaryLabelColor, width: Self.width - 56)
        let folderTile = FolderTile(folder)
        let finder = NSButton(title: "Show in Finder", target: self, action: #selector(showInFinder))
        finder.isBordered = false
        finder.attributedTitle = NSAttributedString(string: "Show in Finder", attributes: [
            .font: NSFont.systemFont(ofSize: 12), .foregroundColor: NSColor.linkColor])
        let statusLine = NSStackView(.horizontal, spacing: 8, alignment: .centerY, [spinner, tick, status])

        let steps = NSStackView(.vertical, spacing: 14, alignment: .leading, [
            step(1, "Open the Extensions page", "Then turn on Developer mode, in the top right corner.", openButton),
            step(2, "Drag this folder onto that page",
                 "Or click Load unpacked, and choose the folder.", folderTile, below: finder),
            step(3, "Grabbit connects by itself", nil, nil, view: statusLine),
        ])
        let top = NSStackView(.horizontal, spacing: 10, alignment: .firstBaseline, [heading, popup])
        let buttons = NSStackView(.horizontal, spacing: 0, alignment: .centerY, [close])
        let stack = NSStackView(.vertical, spacing: 16, alignment: .leading, [top, intro, steps, buttons])
        stack.setCustomSpacing(6, after: top)
        stack.setCustomSpacing(22, after: steps)
        buttons.setHuggingPriority(.required, for: .horizontal)
        stack.edgeInsets = NSEdgeInsets(top: 12, left: 28, bottom: 22, right: 28)
        stack.translatesAutoresizingMaskIntoConstraints = false
        let content = NSView()
        content.addSubview(stack)
        window.contentView = content
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            stack.topAnchor.constraint(equalTo: content.topAnchor),
            stack.bottomAnchor.constraint(equalTo: content.bottomAnchor),
            steps.widthAnchor.constraint(equalToConstant: Self.width - 56),
        ])
        window.layoutIfNeeded()
    }

    /// A number, two lines of text, and something to do or look at, on a panel.
    private func step(_ number: Int, _ title: String, _ detail: String?, _ trailing: NSView?,
                      below: NSView? = nil, view: NSView? = nil) -> NSView {
        let badge = NSImageView(image: NSImage(systemSymbolName: "\(number).circle.fill",
                                               accessibilityDescription: "Step \(number)") ?? NSImage())
        badge.symbolConfiguration = .init(pointSize: 22, weight: .regular)
        badge.contentTintColor = Look.ink
        badge.imageScaling = .scaleProportionallyUpOrDown
        badge.setContentHuggingPriority(.required, for: .horizontal)
        badge.widthAnchor.constraint(equalToConstant: 26).isActive = true
        badge.heightAnchor.constraint(equalToConstant: 26).isActive = true
        let heading = NSTextField.label(title, .systemFont(ofSize: 14, weight: .semibold))
        var lines: [NSView] = [heading]
        if let detail {
            lines.append(NSTextField.wrapping(detail, .systemFont(ofSize: 12), .secondaryLabelColor, width: 220))
        }
        if let view { lines.append(view) }
        if let below { lines.append(below) }
        let text = NSStackView(.vertical, spacing: 4, alignment: .leading, lines)
        text.setHuggingPriority(.init(1), for: .horizontal)
        var views: [NSView] = [badge, text]
        if let trailing {
            trailing.setContentHuggingPriority(.required, for: .horizontal)
            views.append(trailing)
        }
        let line = NSStackView(.horizontal, spacing: 12, alignment: .top, views)
        line.translatesAutoresizingMaskIntoConstraints = false
        let plate = PlateView()
        plate.addSubview(line)
        NSLayoutConstraint.activate([
            line.leadingAnchor.constraint(equalTo: plate.leadingAnchor, constant: 14),
            line.trailingAnchor.constraint(equalTo: plate.trailingAnchor, constant: -14),
            line.topAnchor.constraint(equalTo: plate.topAnchor, constant: 12),
            line.bottomAnchor.constraint(equalTo: plate.bottomAnchor, constant: -12),
        ])
        return plate
    }

    // MARK: State

    private func refresh() {
        heading.stringValue = choices.count < 2 ? "Add Grabbit to \(chosen.name)" : "Add Grabbit to"
        openButton.title = "Open in \(chosen.name)"
        if isConnected {
            status.stringValue = "Connected in \(chosen.name). Point at a post and press \(Config.shared.shortcut.display)."
        } else {
            let late = Date().timeIntervalSince(startedAt) > 25
            status.stringValue = "Waiting for Grabbit to show up in \(chosen.name)…" +
                (late ? "\nStill nothing? Quit and reopen \(chosen.name), then try step 2 again." : "")
        }
        spinner.isHidden = isConnected
        tick.isHidden = !isConnected
        close.title = isConnected ? "Done" : "Not now"
        window.layoutIfNeeded()
    }

    private func check() {
        BrowserBridge.connectedBrowsers { [weak self] names in
            guard let self else { return }
            self.connected(names.contains(self.chosen.name))
        }
    }

    func connected(_ yes: Bool) {
        isConnected = yes
        refresh()
    }

    // MARK: Actions

    @objc private func browserChanged() {
        isConnected = false
        startedAt = Date()
        refresh()
        check()
    }

    @objc private func openExtensions() {
        let address = Self.pages[chosen.id] ?? "chrome://extensions"
        guard let url = URL(string: address),
              let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: chosen.id) else { return }
        NSWorkspace.shared.open([url], withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration()) { _, error in
            // Some browsers refuse to open their own pages from outside. Then the address goes on the clipboard.
            guard error != nil else { return }
            DispatchQueue.main.async {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(address, forType: .string)
                NSWorkspace.shared.open(app)
                self.status.stringValue = "Paste \(address) into \(self.chosen.name)’s address bar. It’s copied."
            }
        }
    }

    @objc private func showInFinder() { NSWorkspace.shared.activateFileViewerSelecting([folder]) }
    @objc private func closeWindow() { window.close() }

    func windowWillClose(_ notification: Notification) {
        poll?.invalidate()
        Self.current = nil
    }
}

/// The extension folder as something to pick up: dragging it onto the browser's Extensions page loads it.
private final class FolderTile: NSView, NSDraggingSource {
    private let url: URL
    private let icon: NSImage

    init(_ url: URL) {
        self.url = url
        icon = NSWorkspace.shared.icon(forFile: url.path)
        super.init(frame: NSRect(x: 0, y: 0, width: 84, height: 78))
        translatesAutoresizingMaskIntoConstraints = false
        widthAnchor.constraint(equalToConstant: 84).isActive = true
        heightAnchor.constraint(equalToConstant: 78).isActive = true
        setAccessibilityElement(true)
        setAccessibilityLabel("Browser Extension folder. Drag it onto the browser's Extensions page.")
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func draw(_ dirtyRect: NSRect) {
        icon.draw(in: NSRect(x: 18, y: 28, width: 48, height: 48))
        let text = NSAttributedString(string: "Browser Extension", attributes: [
            .font: NSFont.systemFont(ofSize: 10), .foregroundColor: NSColor.secondaryLabelColor])
        text.draw(at: NSPoint(x: (bounds.width - text.size().width) / 2, y: 8))
    }

    override func resetCursorRects() { addCursorRect(bounds, cursor: .openHand) }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        let item = NSDraggingItem(pasteboardWriter: url as NSURL)
        item.setDraggingFrame(NSRect(x: 18, y: 28, width: 48, height: 48), contents: icon)
        beginDraggingSession(with: [item], event: event, source: self)
    }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation { .copy }
}
