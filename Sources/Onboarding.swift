import AppKit
import ServiceManagement

/// The first-launch window: what Grabbit does, where it saves, the browser, and the shortcut.
final class Onboarding: NSObject, NSWindowDelegate {
    static let shared = Onboarding()

    /// Called when the user finishes or closes the window.
    var onFinish: () -> Void = {}

    private var window: NSWindow?
    private var step = 0
    private let steps = 4
    private let body = NSStackView()
    private let back = NSButton(title: "Back", target: nil, action: nil)
    private let next = NSButton(title: "Continue", target: nil, action: nil)
    private let dots = NSTextField(labelWithString: "")
    private let folderLabel = NSTextField(labelWithString: "")
    private let browserStatus = NSTextField(labelWithString: "")
    private let loginCheck = NSButton(checkboxWithTitle: "Start Grabbit when I log in", target: nil, action: nil)
    private var poll: Timer?

    func show() {
        if window == nil { build() }
        step = 0
        render()
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    // MARK: Layout

    private func build() {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 480, height: 400),
                              styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: false)
        window.title = "Welcome to Grabbit"
        window.titlebarAppearsTransparent = true
        window.isReleasedWhenClosed = false
        window.delegate = self

        body.orientation = .vertical
        body.alignment = .centerX
        body.spacing = 14

        back.target = self
        back.action = #selector(goBack)
        next.target = self
        next.action = #selector(goNext)
        next.keyEquivalent = "\r"
        dots.textColor = .tertiaryLabelColor
        folderLabel.lineBreakMode = .byTruncatingMiddle
        folderLabel.alignment = .center
        folderLabel.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
        browserStatus.alignment = .center
        loginCheck.state = .on

        let spacer = NSView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let buttons = NSStackView(views: [dots, spacer, back, next])
        buttons.spacing = 8

        let root = NSStackView(views: [body, buttons])
        root.orientation = .vertical
        root.alignment = .centerX
        root.distribution = .fill
        root.spacing = 20
        root.edgeInsets = NSEdgeInsets(top: 44, left: 36, bottom: 22, right: 22)
        body.setContentHuggingPriority(.defaultLow, for: .vertical)
        buttons.translatesAutoresizingMaskIntoConstraints = false
        root.translatesAutoresizingMaskIntoConstraints = false

        let content = NSView()
        content.addSubview(root)
        NSLayoutConstraint.activate([
            root.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            root.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            root.topAnchor.constraint(equalTo: content.topAnchor),
            root.bottomAnchor.constraint(equalTo: content.bottomAnchor),
            buttons.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 36),
            buttons.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -22),
            content.widthAnchor.constraint(equalToConstant: 480),
            content.heightAnchor.constraint(equalToConstant: 400),
        ])
        window.contentView = content
        window.center()
        self.window = window
    }

    private func render() {
        poll?.invalidate()
        poll = nil
        body.views.forEach { $0.removeFromSuperview() }
        switch step {
        case 0: welcome()
        case 1: folder()
        case 2: browser()
        default: shortcut()
        }
        back.isHidden = step == 0
        next.title = step == steps - 1 ? "Start using Grabbit" : "Continue"
        dots.stringValue = (0..<steps).map { $0 == step ? "●" : "○" }.joined(separator: " ")
    }

    private func title(_ text: String) -> NSTextField {
        let label = NSTextField(labelWithString: text)
        label.font = .systemFont(ofSize: 22, weight: .semibold)
        label.alignment = .center
        return label
    }

    private func text(_ string: String) -> NSTextField {
        let label = NSTextField(wrappingLabelWithString: string)
        label.alignment = .center
        label.textColor = .secondaryLabelColor
        label.preferredMaxLayoutWidth = 380
        label.widthAnchor.constraint(equalToConstant: 380).isActive = true
        return label
    }

    private func image(_ image: NSImage?, size: CGFloat) -> NSImageView {
        let view = NSImageView()
        view.image = image
        view.imageScaling = .scaleProportionallyUpOrDown
        view.widthAnchor.constraint(equalToConstant: size).isActive = true
        view.heightAnchor.constraint(equalToConstant: size).isActive = true
        return view
    }

    private func symbol(_ name: String) -> NSImageView {
        let view = image(NSImage(systemSymbolName: name, accessibilityDescription: nil), size: 56)
        view.contentTintColor = .labelColor
        view.symbolConfiguration = .init(pointSize: 44, weight: .light)
        return view
    }

    // MARK: Steps

    private func welcome() {
        body.addArrangedSubview(image(NSApp.applicationIconImage, size: 112))
        body.addArrangedSubview(title("Save pictures and videos"))
        body.addArrangedSubview(text(
            "Copy a link or picture, click the rabbit in the menu bar at the top of your screen, " +
            "then choose Save from Clipboard. You can also set up a keyboard shortcut for your browser."))
    }

    private func folder() {
        body.addArrangedSubview(symbol("folder"))
        body.addArrangedSubview(title("Where should Grabbit save files?"))
        body.addArrangedSubview(text("Click Continue to use this folder. If your Mac asks for permission to save here, click Allow."))
        refreshFolder()
        body.addArrangedSubview(folderLabel)
        body.addArrangedSubview(NSButton(title: "Choose another folder …", target: self, action: #selector(chooseFolder)))
    }

    private func browser() {
        body.addArrangedSubview(symbol("safari"))
        body.addArrangedSubview(title("Browser shortcut"))
        body.addArrangedSubview(text(
            "In Safari, open a post or video and use the shortcut to save it. No setup needed. " +
            "For Chrome, Arc, Brave, Edge, Vivaldi or Firefox, add the extension to save what you point at."))
        body.addArrangedSubview(NSButton(title: "Set up extension …", target: self, action: #selector(setupBrowser)))
        body.addArrangedSubview(browserStatus)
        checkBrowsers()
        // Notice when the extension connects while the user installs it.
        poll = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in self?.checkBrowsers() }
    }

    private func shortcut() {
        let shortcut = Config.shared.shortcut.display
        let keys = NSTextField(labelWithString: shortcut)
        keys.font = .systemFont(ofSize: 44, weight: .medium)
        keys.alignment = .center
        body.addArrangedSubview(keys)
        body.addArrangedSubview(title("Try your first grab"))
        body.addArrangedSubview(text(
            "Open a video in Safari and press \(shortcut == Shortcut.standard.display ? "Control-Option-S" : shortcut), " +
            "or copy its link and choose Save from Clipboard. Click the rabbit and choose Recent to find your file. " +
            "Allow notifications if you want to know when it’s saved."))
        body.addArrangedSubview(loginCheck)
    }

    private func refreshFolder() {
        folderLabel.stringValue = Config.shared.saveFolder.path.replacingOccurrences(
            of: FileManager.default.homeDirectoryForCurrentUser.path, with: "~")
    }

    private func checkBrowsers() {
        BrowserBridge.connectedBrowsers { [weak self] names in
            guard let self else { return }
            if names.isEmpty {
                self.browserStatus.stringValue = "Click Continue to skip. You can set this up in Settings."
                self.browserStatus.textColor = .secondaryLabelColor
            } else {
                self.browserStatus.stringValue = "Connected in " + names.joined(separator: ", ")
                self.browserStatus.textColor = .systemGreen
            }
        }
    }

    // MARK: Actions

    @objc private func goBack() {
        step = max(0, step - 1)
        render()
    }

    @objc private func goNext() {
        if step == 1, Config.shared.folder == nil {
            // Keep the suggested folder, so it doesn't ask again.
            Config.shared.folder = Config.shared.saveFolder
            Config.shared.save()
        }
        if step < steps - 1 {
            step += 1
            render()
            return
        }
        if loginCheck.state == .on, SMAppService.mainApp.status != .enabled {
            do { try SMAppService.mainApp.register() }
            catch { SettingsWindow.showLoginHelp() }
        }
        window?.close()
    }

    @objc private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.prompt = "Save here"
        panel.message = "Where should Grabbit save what you download?"
        panel.directoryURL = Config.shared.saveFolder
        guard let window else { return }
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
        let config = Config.shared
        if config.folder == nil { config.folder = config.saveFolder }
        config.setupDone = true
        config.save()
        onFinish()
    }
}
