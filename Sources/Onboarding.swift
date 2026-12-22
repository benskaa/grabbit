import AppKit
import ServiceManagement

/// The first-launch window: what Grabbit does, where it saves, the browser, and a first real grab.
/// The rabbit ducks further behind the edge with each step, and jumps up when something is saved.
final class Onboarding: NSObject, NSWindowDelegate {
    static let shared = Onboarding()

    enum Step { case hello, folder, browser, grab }
    struct InstalledBrowser { let name: String; let icon: NSImage }

    /// Called when the user finishes or closes the window.
    var onFinish: () -> Void = {}
    /// Browsers on this Mac that need the extension.
    var browsersToSetUp: () -> [InstalledBrowser] = Onboarding.installedBrowsers

    private(set) var window: NSWindow?
    private(set) var steps: [Step] = []
    private(set) var index = 0
    private var browsers: [InstalledBrowser] = []
    private var history = History.shared
    private var startedAt = Date()
    private var observer: NSObjectProtocol?
    private var celebrated: Grab?
    private var poll: Timer?

    private var poster: PeekView!
    private var page = NSView()
    private let content = NSView()
    private var back: NSButton!
    private var next: InkButton!
    private var dots: StepDots!
    private let folderName = NSTextField.label("", .systemFont(ofSize: 13, weight: .semibold))
    private let folderPath = NSTextField.label("", .systemFont(ofSize: 11), .secondaryLabelColor)
    private let browserStatus = NSTextField.label("", .systemFont(ofSize: 11), .secondaryLabelColor)
    private var browserButton: NSButton?
    private var browserCheck: NSView?
    private let loginCheck = NSButton(checkboxWithTitle: "Start Grabbit when I log in", target: nil, action: nil)
    private let hint = NSTextField.wrapping("", .systemFont(ofSize: 12), .secondaryLabelColor, width: Onboarding.textWidth)

    private static let size = NSSize(width: 480, height: 528)
    private static let posterHeight: CGFloat = 212
    private static let textWidth: CGFloat = 372

    private var step: Step { steps[index] }

    func show(history: History = .shared) {
        guard window == nil else {
            NSApp.activate(ignoringOtherApps: true)
            window?.makeKeyAndOrderFront(nil)
            return
        }
        prepare(history: history)
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    /// Builds the window without showing it.
    func prepare(history: History = .shared) {
        self.history = history
        browsers = browsersToSetUp()
        // Safari needs nothing, so without another browser there's nothing to ask about.
        steps = browsers.isEmpty ? [.hello, .folder, .grab] : [.hello, .folder, .browser, .grab]
        index = 0
        celebrated = nil
        startedAt = Date()
        build()
        render()
        observer = NotificationCenter.default.addObserver(forName: History.didChange, object: history, queue: .main) {
            [weak self] _ in self?.celebrateIfGrabbed()
        }
    }

    // MARK: Layout

    private func build() {
        let window = QuietWindow(contentRect: NSRect(origin: .zero, size: Onboarding.size),
                                 styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: false)
        window.title = "Welcome to Grabbit"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isMovableByWindowBackground = true
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.goBack = { [weak self] in self?.goBack() }

        poster = PeekView(rabbitHeight: 186, peek: 0)
        // The edge the rabbit hides behind, as thick as the lines it's drawn with.
        let edge = NSBox()
        edge.boxType = .custom
        edge.borderWidth = 0
        edge.fillColor = .black
        back = NSButton(title: "Back", target: self, action: #selector(goBack))
        back.isBordered = false
        back.font = .systemFont(ofSize: 13)
        back.contentTintColor = .secondaryLabelColor
        next = InkButton(title: "Continue", target: self, action: #selector(goNext))
        next.keyEquivalent = "\r"
        dots = StepDots(count: steps.count)
        loginCheck.state = .on
        hint.alignment = .center

        let root = NSView()
        for view in [poster!, edge, content, dots!, back!, next!] as [NSView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            root.addSubview(view)
        }
        NSLayoutConstraint.activate([
            root.widthAnchor.constraint(equalToConstant: Onboarding.size.width),
            root.heightAnchor.constraint(equalToConstant: Onboarding.size.height),
            poster.topAnchor.constraint(equalTo: root.topAnchor),
            poster.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            poster.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            poster.heightAnchor.constraint(equalToConstant: Onboarding.posterHeight),
            edge.topAnchor.constraint(equalTo: poster.bottomAnchor),
            edge.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            edge.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            edge.heightAnchor.constraint(equalToConstant: 4),
            content.topAnchor.constraint(equalTo: edge.bottomAnchor),
            content.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            content.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            content.bottomAnchor.constraint(equalTo: next.topAnchor, constant: -8),
            next.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -24),
            next.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -22),
            back.trailingAnchor.constraint(equalTo: next.leadingAnchor, constant: -18),
            back.centerYAnchor.constraint(equalTo: next.centerYAnchor),
            dots.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 26),
            dots.centerYAnchor.constraint(equalTo: next.centerYAnchor),
        ])
        window.contentView = root
        // Only the close button is of use here, and it always sits on the light backdrop.
        window.standardWindowButton(.miniaturizeButton)?.isHidden = true
        window.standardWindowButton(.zoomButton)?.isHidden = true
        window.standardWindowButton(.closeButton)?.superview?.appearance = NSAppearance(named: .aqua)
        window.center()
        self.window = window
    }

    /// Shows the current step. forward is nil for the first one, which doesn't move.
    private func render(forward: Bool? = nil) {
        poll?.invalidate()
        poll = nil
        page.removeFromSuperview()
        page = NSView()
        let stack: NSStackView
        switch step {
        case .hello: stack = hello()
        case .folder: stack = folder()
        case .browser: stack = browser()
        case .grab: stack = celebrated.map(grabbed) ?? firstGrab()
        }
        for view in [page, stack] { view.translatesAutoresizingMaskIntoConstraints = false }
        content.addSubview(page)
        page.addSubview(stack)
        NSLayoutConstraint.activate([
            page.topAnchor.constraint(equalTo: content.topAnchor),
            page.bottomAnchor.constraint(equalTo: content.bottomAnchor),
            page.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            page.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            stack.centerXAnchor.constraint(equalTo: page.centerXAnchor),
            stack.topAnchor.constraint(equalTo: page.topAnchor, constant: step == .hello ? 34 : 24),
        ])
        let peeks: [Step: CGFloat] = [.hello: 0.95, .folder: 0.74, .browser: 0.56, .grab: 0.36]
        poster.move(to: celebrated != nil && step == .grab ? 0.95 : peeks[step]!, pop: celebrated != nil && step == .grab)
        poster.cheering = celebrated != nil && step == .grab
        back.isHidden = index == 0
        back.title = "Back"
        back.action = #selector(goBack)
        next.title = step == .hello ? "Let’s Go" : step == .grab ? "Done" : "Continue"
        dots.current = index
        if let forward {
            Motion.enter(page, dx: forward ? 28 : -28)
            NSAccessibility.post(element: window as Any, notification: .layoutChanged)
        }
        window?.makeFirstResponder(nil)
        stayInView(step == .grab)
    }

    /// The last step waits by the menu bar, above the browser, while the user goes to grab something.
    private func stayInView(_ stay: Bool) {
        guard let window, (window.level == .floating) != stay else { return }
        window.level = stay ? .floating : .normal
        window.collectionBehavior = stay ? [.canJoinAllSpaces, .fullScreenAuxiliary] : []
        guard stay, window.isVisible, let area = window.screen?.visibleFrame else { return }
        let origin = NSPoint(x: area.maxX - window.frame.width - 20, y: area.maxY - window.frame.height - 12)
        if Motion.reduced { window.setFrameOrigin(origin); return }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.28
            context.timingFunction = Motion.easeOut
            window.animator().setFrame(NSRect(origin: origin, size: window.frame.size), display: true)
        }
    }

    private func column(_ title: String, _ text: String, _ rest: [NSView] = [], big: Bool = false) -> NSStackView {
        let heading = NSTextField.label(title, Look.rounded(big ? 36 : 26))
        heading.alignment = .center
        let body = NSTextField.wrapping(text, .systemFont(ofSize: big ? 15.5 : 14), .secondaryLabelColor, width: Onboarding.textWidth)
        body.alignment = .center
        let stack = NSStackView(.vertical, spacing: 20, alignment: .centerX, [heading, body] + rest)
        stack.setCustomSpacing(8, after: heading)
        body.widthAnchor.constraint(lessThanOrEqualToConstant: Onboarding.textWidth).isActive = true
        return stack
    }

    /// An icon, two lines of text and something to do, on a panel.
    private func row(_ icons: [NSImage], _ title: NSTextField, _ detail: NSTextField, _ trailing: NSView) -> NSView {
        let pictures = icons.prefix(3).map { icon -> NSView in
            let view = NSImageView(image: icon)
            view.imageScaling = .scaleProportionallyUpOrDown
            view.widthAnchor.constraint(equalToConstant: 30).isActive = true
            view.heightAnchor.constraint(equalToConstant: 30).isActive = true
            view.setAccessibilityElement(false)
            return view
        }
        let text = NSStackView(.vertical, spacing: 2, alignment: .leading, [title, detail])
        for label in [title, detail] { label.setContentCompressionResistancePriority(.init(200), for: .horizontal) }
        text.setHuggingPriority(.init(1), for: .horizontal)
        (trailing as? NSStackView)?.setHuggingPriority(.required, for: .horizontal)
        trailing.setContentHuggingPriority(.required, for: .horizontal)
        let group = NSStackView(.horizontal, spacing: -8, alignment: .centerY, pictures)
        group.setHuggingPriority(.required, for: .horizontal)
        let line = NSStackView(.horizontal, spacing: 12, alignment: .centerY, [group, text, trailing])
        line.distribution = .fill
        line.translatesAutoresizingMaskIntoConstraints = false
        let plate = PlateView()
        plate.addSubview(line)
        NSLayoutConstraint.activate([
            plate.widthAnchor.constraint(equalToConstant: 420),
            plate.heightAnchor.constraint(equalToConstant: 56),
            line.leadingAnchor.constraint(equalTo: plate.leadingAnchor, constant: 13),
            line.trailingAnchor.constraint(equalTo: plate.trailingAnchor, constant: -13),
            line.centerYAnchor.constraint(equalTo: plate.centerYAnchor),
        ])
        return plate
    }

    private func check(_ label: String) -> NSImageView {
        let view = NSImageView(image: NSImage(systemSymbolName: "checkmark", accessibilityDescription: label) ?? NSImage())
        view.symbolConfiguration = .init(pointSize: 13, weight: .bold)
        view.contentTintColor = .labelColor
        return view
    }

    // MARK: Steps

    /// "Control-Option-S", for people who don't read ⌃⌥.
    static func spoken(_ shortcut: Shortcut) -> String {
        shortcut.keys.map { ($0.name ?? $0.symbol).capitalized }.joined(separator: "-")
    }

    private func hello() -> NSStackView {
        column("Meet Grabbit",
               "Point at a picture or video in your browser\nand press \(Onboarding.spoken(Config.shared.shortcut)).\n" +
               "The rabbit runs off with the original.", big: true)
    }

    private func folder() -> NSStackView {
        refreshFolder()
        let icon = NSWorkspace.shared.icon(for: .folder)
        let change = NSButton(title: "Change…", target: self, action: #selector(chooseFolder))
        return column("Where should the loot go?",
                      "Every grab lands in this folder. If your Mac asks for permission to save here, click Allow.",
                      [row([icon], folderName, folderPath, change), loginCheck])
    }

    private func browser() -> NSStackView {
        let safari = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Safari")
            .map { NSWorkspace.shared.icon(forFile: $0.path) }
        let button = NSButton(title: "Set Up…", target: self, action: #selector(setupBrowser))
        let done = check("Connected")
        done.isHidden = true
        browserButton = button
        browserCheck = done
        browserStatus.stringValue = "Needs the Grabbit extension"
        let rows = NSStackView(.vertical, spacing: 8, alignment: .centerX, [
            row(browsers.map(\.icon), .label(browsers.map(\.name).listed,
                                             .systemFont(ofSize: 13, weight: .semibold)), browserStatus,
                NSStackView(.horizontal, spacing: 0, alignment: .centerY, [button, done])),
            row([safari].compactMap { $0 }, .label("Safari", .systemFont(ofSize: 13, weight: .semibold)),
                .label("No setup needed. Open the post or video first.", .systemFont(ofSize: 11), .secondaryLabelColor),
                check("Ready")),
        ])
        checkBrowsers()
        // Notice when the extension connects while the user installs it.
        poll = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in self?.checkBrowsers() }
        return column("Give the rabbit eyes",
                      "An extension lets it see what you’re pointing at. You can also add it later, in Settings.",
                      [rows])
    }

    private func firstGrab() -> NSStackView {
        let keys = NSStackView(.horizontal, spacing: 8, alignment: .centerY,
                               Config.shared.shortcut.keys.map { KeyCap(symbol: $0.symbol, name: $0.name) })
        keys.setAccessibilityElement(true)
        keys.setAccessibilityRole(.staticText)
        keys.setAccessibilityLabel(Onboarding.spoken(Config.shared.shortcut))
        showHint()
        let stack = column("Your first heist", "Point at a picture or video in your browser and press", [keys, hint])
        stack.setCustomSpacing(14, after: stack.arrangedSubviews[1])
        stack.setCustomSpacing(16, after: keys)
        return stack
    }

    private func showHint() {
        hint.stringValue = "Or copy a picture or link, click the rabbit in the menu bar at the top of your screen "
            + "and choose Save from Clipboard."
        hint.textColor = .secondaryLabelColor
    }

    private func grabbed(_ grab: Grab) -> NSStackView {
        let picture = CaughtView()
        if let file = grab.existing.first {
            let size = CGSize(width: 280, height: 118)
            Thumbnails.shared.load(file, size: size, scale: window?.backingScaleFactor ?? 2) { image in
                picture.show(image, within: size)
            }
        }
        picture.setAccessibilityLabel(grab.title)
        let folder = grab.urls.first?.deletingLastPathComponent().lastPathComponent ?? "Grabbit"
        let stack = column("Clean getaway!", "It’s in the \(folder) folder.\nClick the rabbit and choose Recent to find it again.", [picture])
        stack.setCustomSpacing(16, after: stack.arrangedSubviews[1])
        return stack
    }

    /// The first grab since the window opened, however it was made.
    private func celebrateIfGrabbed() {
        guard celebrated == nil, let grab = history.grabs.first, grab.date >= startedAt else { return }
        celebrated = grab
        guard step == .grab else { return }
        render()
        Motion.enter(page, dy: Motion.reduced ? 0 : -10)
    }

    /// What Grabbit is doing, or why a grab didn't work, while the last step waits for one.
    func status(_ message: String, failed: Bool) {
        guard window != nil, step == .grab, celebrated == nil else { return }
        hint.stringValue = message
        hint.textColor = failed ? .labelColor : .secondaryLabelColor
    }

    private func refreshFolder() {
        let folder = Config.shared.saveFolder
        folderName.stringValue = folder.lastPathComponent
        folderPath.stringValue = (folder.path as NSString).abbreviatingWithTildeInPath
        folderPath.lineBreakMode = .byTruncatingMiddle
    }

    private func checkBrowsers() {
        BrowserBridge.connectedBrowsers { [weak self] names in self?.connected(names) }
    }

    func connected(_ names: [String]) {
        guard !names.isEmpty else { return }
        browserStatus.stringValue = names.count < browsers.count ? "Connected in " + names.listed : "Connected"
        browserButton?.isHidden = names.count >= browsers.count
        browserCheck?.isHidden = names.count < browsers.count
    }

    static func installedBrowsers() -> [InstalledBrowser] {
        var ids = ["com.google.Chrome", "company.thebrowser.Browser", "com.brave.Browser", "com.microsoft.edgemac",
                   "com.vivaldi.Vivaldi", "org.chromium.Chromium", "org.mozilla.firefox"]
        // The Mac's default browser too, when it's another one Grabbit knows (Opera, Dia, Comet, Aside and so on).
        if let standard = BrowserBridge.defaultBrowser, !ids.contains(standard),
           BrowserBridge.browser(standard).map({ $0.family != .safari }) == true { ids.append(standard) }
        return ids.compactMap { id in
            guard let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id),
                  let browser = BrowserBridge.browser(id) else { return nil }
            return InstalledBrowser(name: browser.name, icon: NSWorkspace.shared.icon(forFile: app.path))
        }
    }

    // MARK: Actions

    @objc func goBack() {
        guard index > 0 else { return }
        index -= 1
        render(forward: false)
    }

    @objc func goNext() {
        if step == .folder, Config.shared.folder == nil {
            // Keep the suggested folder, so it doesn't ask again.
            Config.shared.folder = Config.shared.saveFolder
            Config.shared.save()
        }
        if index < steps.count - 1 {
            index += 1
            render(forward: true)
            return
        }
        if loginCheck.state == .on, SMAppService.mainApp.status != .enabled {
            do { try SMAppService.mainApp.register() }
            catch { SettingsWindow.showLoginHelp() }
        }
        window?.close()
    }

    @objc private func chooseFolder() {
        guard let window else { return }
        let panel = NSOpenPanel.forSaveFolder()
        panel.beginSheetModal(for: window) { [weak self] result in
            guard result == .OK, let url = panel.url else { return }
            Config.shared.folder = url
            Config.shared.save()
            self?.refreshFolder()
        }
    }

    @objc private func setupBrowser() { BrowserBridge.showSetup() }

    func windowWillClose(_ notification: Notification) {
        poll?.invalidate()
        poll = nil
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
        let config = Config.shared
        if config.folder == nil { config.folder = config.saveFolder }
        config.setupDone = true
        config.save()
        // The big rabbit isn't needed again. Let go of it once AppKit is done closing the window.
        DispatchQueue.main.async {
            self.page.removeFromSuperview()
            self.window = nil
            self.poster = nil
            self.page = NSView()
        }
        onFinish()
    }
}

/// Where you are: a dot for each step, a longer one for this step.
private final class StepDots: NSView {
    private let count: Int
    var current = 0 {
        didSet {
            needsDisplay = true
            setAccessibilityLabel("Step \(current + 1) of \(count)")
        }
    }

    init(count: Int) {
        self.count = count
        super.init(frame: .zero)
        setAccessibilityElement(true)
        setAccessibilityRole(.staticText)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override var intrinsicContentSize: NSSize { NSSize(width: CGFloat(count) * 13 + 12, height: 7) }

    override func draw(_ dirtyRect: NSRect) {
        var x: CGFloat = 0
        for index in 0..<count {
            let width: CGFloat = index == current ? 19 : 7
            (index == current ? Look.ink : NSColor.tertiaryLabelColor).setFill()
            NSBezierPath(roundedRect: NSRect(x: x, y: 0, width: width, height: 7), xRadius: 3.5, yRadius: 3.5).fill()
            x += width + 6
        }
    }
}

/// A key as it looks on the keyboard, drawn with the logo's thick line.
private final class KeyCap: NSView {
    private let symbol: String
    private let name: String?

    init(symbol: String, name: String?) {
        self.symbol = symbol
        self.name = name
        super.init(frame: .zero)
        setAccessibilityElement(false)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override var intrinsicContentSize: NSSize { NSSize(width: name == nil ? 50 : 66, height: 50) }

    override func draw(_ dirtyRect: NSRect) {
        let shape = NSBezierPath(roundedRect: bounds.insetBy(dx: 1.25, dy: 1.25), xRadius: 10, yRadius: 10)
        Look.plate.setFill()
        shape.fill()
        Look.ink.setStroke()
        shape.lineWidth = 2.5
        shape.stroke()
        func centre(_ text: String, _ font: NSFont, y: CGFloat) {
            let string = NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: Look.ink])
            string.draw(at: NSPoint(x: (bounds.width - string.size().width) / 2, y: y))
        }
        if let name {
            centre(symbol, .systemFont(ofSize: 16, weight: .semibold), y: 22)
            centre(name, Look.rounded(10.5, .semibold), y: 8)
        } else {
            let font = Look.rounded(20)
            centre(symbol, font, y: (bounds.height - (symbol as NSString).size(withAttributes: [.font: font]).height) / 2)
        }
    }
}

/// The first grab: its picture, with a check mark on the corner.
private final class CaughtView: NSView {
    private let picture = CALayer()
    private let mark = NSImageView()
    private var fitted = NSSize(width: 144, height: 108) { didSet { invalidateIntrinsicContentSize(); needsLayout = true } }

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        picture.cornerRadius = 8
        picture.cornerCurve = .continuous
        picture.masksToBounds = true
        layer?.addSublayer(picture)
        mark.image = CaughtView.check
        addSubview(mark)
        setAccessibilityElement(true)
        setAccessibilityRole(.image)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override var intrinsicContentSize: NSSize { fitted }

    func show(_ image: NSImage, within box: CGSize) {
        let scale = min(box.width / max(image.size.width, 1), box.height / max(image.size.height, 1))
        fitted = NSSize(width: (image.size.width * scale).rounded(), height: (image.size.height * scale).rounded())
        picture.contents = image.layerContents(forContentsScale: window?.backingScaleFactor ?? 2)
        if !Motion.reduced {
            Motion.from(0.82, "transform.scale", on: picture, duration: 0.28, timing: Motion.pop)
        }
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        picture.frame = bounds
        CATransaction.commit()
        mark.frame = NSRect(x: bounds.maxX - 17, y: -9, width: 28, height: 28)
    }

    override func updateLayer() {
        picture.backgroundColor = Look.plate.cgColor
        picture.borderWidth = 1
        picture.borderColor = Look.hairline.cgColor
    }

    override var wantsUpdateLayer: Bool { true }

    static let check = NSImage(size: NSSize(width: 28, height: 28), flipped: false) { rect in
        Look.caught.setFill()
        NSColor.white.setStroke()
        let disc = NSBezierPath(ovalIn: rect.insetBy(dx: 1.5, dy: 1.5))
        disc.lineWidth = 3
        disc.fill()
        disc.stroke()
        let tick = NSBezierPath.tick(in: rect.insetBy(dx: 8.5, dy: 8.5))
        tick.lineWidth = 3
        tick.stroke()
        return true
    }
}

extension NSBezierPath {
    static func tick(in rect: NSRect) -> NSBezierPath {
        let path = NSBezierPath()
        path.lineCapStyle = .round
        path.lineJoinStyle = .round
        path.move(to: NSPoint(x: rect.minX, y: rect.minY + rect.height * 0.48))
        path.line(to: NSPoint(x: rect.minX + rect.width * 0.36, y: rect.minY + rect.height * 0.12))
        path.line(to: NSPoint(x: rect.maxX, y: rect.minY + rect.height * 0.88))
        return path
    }
}

extension NSOpenPanel {
    /// Asks for the folder grabs are saved in.
    static func forSaveFolder() -> NSOpenPanel {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.prompt = "Save Here"
        panel.message = "Where should Grabbit save your grabs?"
        panel.directoryURL = Config.shared.saveFolder
        return panel
    }
}
