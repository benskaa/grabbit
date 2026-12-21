import AppKit
import Carbon
import ServiceManagement

/// The settings window: shortcut, save folder, quality, notifications, login, and a tool check.
final class SettingsWindow: NSObject, NSWindowDelegate {
    static let shared = SettingsWindow()

    /// Called after the shortcut, folder or other settings change.
    var onChange: () -> Void = {}
    /// Runs the update (tools) and reports back when it is done.
    var onUpdateTools: (@escaping () -> Void) -> Void = { $0() }
    /// Tries to register a shortcut. Returns an error text, or nil if it worked.
    var tryShortcut: (Shortcut) -> String? = { _ in nil }
    /// Runs the tool check. Calls back with the results.
    var runDoctor: (@escaping ([[String: Any]]) -> Void) -> Void = { $0([]) }

    private(set) var window: NSWindow?
    private let shortcutButton = NSButton()
    private let shortcutNote = NSTextField(labelWithString: "")
    private let folderLabel = NSTextField(labelWithString: "")
    private let qualityPopup = NSPopUpButton()
    private let namingPopup = NSPopUpButton()
    private let namingExample = NSTextField(wrappingLabelWithString: "")
    /// Values for namingPopup, in order. save.py knows these names.
    private let namings: [(title: String, value: String)] = [
        ("Date, site and post", "date"),
        ("Date, account, site and post", "date-account"),
        ("Account, date, site and post", "account-date"),
    ]
    private let notifyCheck = NSButton(checkboxWithTitle: "Show a notification when a download finishes or fails", target: nil, action: nil)
    private let loginCheck = NSButton(checkboxWithTitle: "Start Grabbit when I log in", target: nil, action: nil)
    private let cookiesPopup = NSPopUpButton()
    private let browsersLabel = NSTextField(labelWithString: "")
    /// Values for cookiesPopup, in order. yt-dlp and gallery-dl know these names.
    /// Only browsers on this Mac, so nobody picks one Grabbit can't read. A choice made earlier stays listed.
    private lazy var cookieChoices: [(title: String, value: String)] = {
        let all: [(String, String, String)] = [
            ("Aside", "aside", "Aside/Default"), ("Chrome", "chrome", "Google/Chrome/Default"), ("Safari", "safari", ""),
            ("Firefox", "firefox", "Firefox/Profiles"), ("Brave", "brave", "BraveSoftware/Brave-Browser/Default"),
            ("Edge", "edge", "Microsoft Edge/Default"), ("Vivaldi", "vivaldi", "Vivaldi/Default"),
            ("Chromium", "chromium", "Chromium/Default"),
        ]
        let support = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
        return [("Off", "")] + all.filter { _, value, folder in
            folder.isEmpty || value == Config.shared.cookiesFrom
                || FileManager.default.fileExists(atPath: support.appendingPathComponent(folder).path)
        }.map { ($0.0, $0.1) }
    }()
    private let toolsStack = NSStackView()
    let appUpdateButton = NSButton(title: "Check for Updates", target: nil, action: nil)
    private let updateButton = NSButton(title: "Update download tools", target: nil, action: nil)
    private var recording = false
    private var monitor: Any?

    func show() {
        if window == nil { build() }
        refresh()
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
        checkTools()
    }

    // MARK: Layout

    func build() {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 520, height: 10),
                              styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.title = "Grabbit Settings"
        window.isReleasedWhenClosed = false
        window.delegate = self

        shortcutButton.bezelStyle = .rounded
        shortcutButton.target = self
        shortcutButton.action = #selector(recordShortcut)
        shortcutButton.widthAnchor.constraint(equalToConstant: 150).isActive = true
        let reset = NSButton(title: "Reset", target: self, action: #selector(resetShortcut))
        shortcutNote.textColor = .secondaryLabelColor
        shortcutNote.font = .systemFont(ofSize: 11)

        folderLabel.lineBreakMode = .byTruncatingMiddle
        folderLabel.widthAnchor.constraint(equalToConstant: 270).isActive = true
        let choose = NSButton(title: "Choose …", target: self, action: #selector(chooseFolder))

        namingPopup.addItems(withTitles: namings.map(\.title))
        namingPopup.target = self
        namingPopup.action = #selector(namingChanged)
        namingExample.textColor = .secondaryLabelColor
        namingExample.font = .systemFont(ofSize: 11)

        qualityPopup.addItems(withTitles: ["Compatible: H.264, up to 1080p", "Best available"])
        qualityPopup.target = self
        qualityPopup.action = #selector(qualityChanged)

        notifyCheck.target = self
        notifyCheck.action = #selector(notifyChanged)
        loginCheck.target = self
        loginCheck.action = #selector(loginChanged)

        cookiesPopup.addItems(withTitles: cookieChoices.map(\.title))
        cookiesPopup.target = self
        cookiesPopup.action = #selector(cookiesChanged)
        let cookies = NSTextField(wrappingLabelWithString:
            "Instagram shows most pictures only to people who are logged in. Pick the browser you're " +
            "logged in with, and Grabbit borrows that login when it downloads. Off still saves public " +
            "videos. The first time, macOS asks to let Grabbit read the browser's login: click Always Allow. " +
            "Nothing leaves your Mac.")
        cookies.textColor = .secondaryLabelColor
        cookies.font = .systemFont(ofSize: 11)
        browsersLabel.textColor = .secondaryLabelColor
        let setupBrowser = NSButton(title: "Set up …", target: self, action: #selector(setupBrowser))

        let quality = NSTextField(wrappingLabelWithString:
            "Applies to YouTube. Compatible files open in Premiere and QuickTime without conversion. " +
            "Best available can be VP9 or AV1 and in 4K.")
        quality.textColor = .secondaryLabelColor
        quality.font = .systemFont(ofSize: 11)

        toolsStack.orientation = .vertical
        toolsStack.alignment = .leading
        toolsStack.spacing = 4
        updateButton.target = self
        updateButton.action = #selector(updateTools)
        let recheck = NSButton(title: "Check again", target: self, action: #selector(checkTools))

        let grid = NSStackView(views: [
            row("Shortcut", NSStackView(views: [shortcutButton, reset])),
            indented(shortcutNote),
            row("Save to", NSStackView(views: [folderLabel, choose])),
            row("File names", namingPopup),
            indented(namingExample),
            row("Video quality", qualityPopup),
            indented(quality),
            row("Browser", NSStackView(views: [browsersLabel, setupBrowser])),
            row("Logged in with", cookiesPopup),
            indented(cookies),
            row("", notifyCheck),
            row("", loginCheck),
            row("Version " + UpdateFiles.current, appUpdateButton),
            separator(),
            heading("Download tools"),
            toolsStack,
            NSStackView(views: [updateButton, recheck]),
        ])
        grid.orientation = .vertical
        grid.alignment = .leading
        grid.spacing = 10
        grid.edgeInsets = NSEdgeInsets(top: 20, left: 20, bottom: 20, right: 20)

        window.contentView = grid
        window.center()
        self.window = window
    }

    private func row(_ title: String, _ control: NSView) -> NSStackView {
        let label = NSTextField(labelWithString: title)
        label.alignment = .right
        label.widthAnchor.constraint(equalToConstant: 104).isActive = true
        let stack = NSStackView(views: [label, control])
        stack.spacing = 12
        stack.alignment = .centerY
        return stack
    }

    private func indented(_ view: NSView) -> NSStackView {
        let spacer = NSView()
        spacer.widthAnchor.constraint(equalToConstant: 104).isActive = true
        let stack = NSStackView(views: [spacer, view])
        stack.spacing = 12
        stack.alignment = .top
        view.widthAnchor.constraint(lessThanOrEqualToConstant: 390).isActive = true
        return stack
    }

    private func separator() -> NSView {
        let box = NSBox()
        box.boxType = .separator
        box.widthAnchor.constraint(equalToConstant: 480).isActive = true
        return box
    }

    private func heading(_ text: String) -> NSTextField {
        let label = NSTextField(labelWithString: text)
        label.font = .boldSystemFont(ofSize: 13)
        return label
    }

    // MARK: State

    /// Shows the current settings. askBrowsers checks which browsers have the extension connected.
    func refresh(askBrowsers: Bool = true) {
        let config = Config.shared
        stopRecording()
        shortcutButton.title = config.shortcut.display
        shortcutNote.stringValue = "Click the shortcut, then press the keys you want."
        folderLabel.stringValue = config.saveFolder.path.replacingOccurrences(
            of: FileManager.default.homeDirectoryForCurrentUser.path, with: "~")
        qualityPopup.selectItem(at: config.quality == "best" ? 1 : 0)
        namingPopup.selectItem(at: namings.firstIndex { $0.value == config.naming } ?? 0)
        showNamingExample()
        notifyCheck.state = config.notifications ? .on : .off
        cookiesPopup.selectItem(at: cookieChoices.firstIndex { $0.value == config.cookiesFrom } ?? 0)
        browsersLabel.stringValue = "Checking …"
        if askBrowsers {
            BrowserBridge.connectedBrowsers { [weak self] names in
                self?.browsersLabel.stringValue = names.isEmpty
                    ? "Extension not connected" : "Connected in " + names.joined(separator: ", ")
            }
        }
        loginCheck.state = SMAppService.mainApp.status == .enabled ? .on : .off
    }

    func windowWillClose(_ notification: Notification) {
        stopRecording()
        let config = Config.shared
        if !config.setupDone {
            config.setupDone = true
            config.save()
        }
    }

    // MARK: Actions

    @objc private func recordShortcut() {
        if recording { stopRecording(); return }
        recording = true
        shortcutButton.title = "Press keys …"
        shortcutNote.stringValue = "Hold at least one of ⌃ ⌥ ⌘, then press a key. Esc cancels."
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, self.recording else { return event }
            if event.keyCode == UInt16(kVK_Escape) { self.stopRecording(); self.refresh(); return nil }
            if let shortcut = Self.shortcut(from: event) {
                self.apply(shortcut)
            } else {
                self.shortcutNote.stringValue = "Use ⌃, ⌥ or ⌘ together with a key."
                NSSound.beep()
            }
            return nil
        }
    }

    private func apply(_ shortcut: Shortcut) {
        stopRecording()
        if let error = tryShortcut(shortcut) {
            refresh()
            shortcutNote.stringValue = error
            shortcutNote.textColor = .systemRed
            return
        }
        shortcutNote.textColor = .secondaryLabelColor
        Config.shared.shortcut = shortcut
        Config.shared.save()
        refresh()
        onChange()
    }

    @objc private func resetShortcut() { apply(.standard) }

    private func stopRecording() {
        recording = false
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        shortcutNote.textColor = .secondaryLabelColor
        shortcutButton.title = Config.shared.shortcut.display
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
            self?.refresh()
            self?.onChange()
        }
    }

    @objc private func namingChanged() {
        Config.shared.naming = namings[max(0, namingPopup.indexOfSelectedItem)].value
        Config.shared.save()
        showNamingExample()
    }

    /// "2026-12-21_@natgeo_Instagram_C0ffee_01.jpg, or without @natgeo when the site doesn't say"
    private func showNamingExample() {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd"
        let date = formatter.string(from: Date())
        switch Config.shared.naming {
        case "date-account":
            namingExample.stringValue = "\(date)_@natgeo_Instagram_C0ffee_01.jpg. Without the account when the site doesn't name it."
        case "account-date":
            namingExample.stringValue = "@natgeo_\(date)_Instagram_C0ffee_01.jpg. Without the account when the site doesn't name it."
        default:
            namingExample.stringValue = "\(date)_Instagram_C0ffee_01.jpg"
        }
    }

    /// Shows changes made elsewhere, like a folder picked in the menu bar.
    func reload() {
        if window?.isVisible == true { refresh() }
    }

    @objc private func qualityChanged() {
        Config.shared.quality = qualityPopup.indexOfSelectedItem == 1 ? "best" : "compatible"
        Config.shared.save()
    }

    @objc private func cookiesChanged() {
        Config.shared.cookiesFrom = cookieChoices[max(0, cookiesPopup.indexOfSelectedItem)].value
        Config.shared.save()
    }

    @objc private func setupBrowser() { BrowserBridge.showSetup() }

    @objc private func notifyChanged() {
        Config.shared.notifications = notifyCheck.state == .on
        Config.shared.save()
    }

    @objc private func loginChanged() {
        do {
            if loginCheck.state == .on { try SMAppService.mainApp.register() }
            else { try SMAppService.mainApp.unregister() }
        } catch {
            loginCheck.state = SMAppService.mainApp.status == .enabled ? .on : .off
            let alert = NSAlert()
            alert.messageText = "Couldn't change the login setting"
            alert.informativeText = "Move Grabbit to your Applications folder, then try again.\n\(error.localizedDescription)"
            alert.runModal()
        }
    }

    @objc private func updateTools() {
        updateButton.isEnabled = false
        updateButton.title = "Updating …"
        onUpdateTools { [weak self] in
            self?.updateButton.isEnabled = true
            self?.updateButton.title = "Update download tools"
            self?.checkTools()
        }
    }

    @objc func checkTools() {
        toolsStack.views.forEach { $0.removeFromSuperview() }
        toolsStack.addArrangedSubview(NSTextField(labelWithString: "Checking …"))
        runDoctor { [weak self] checks in
            guard let self else { return }
            self.toolsStack.views.forEach { $0.removeFromSuperview() }
            for check in checks {
                let ok = check["ok"] as? Bool ?? false
                let name = check["name"] as? String ?? ""
                let detail = check["detail"] as? String ?? ""
                let line = NSTextField(labelWithString: "\(ok ? "✓" : "✗")  \(name): \(detail)")
                line.textColor = ok ? .labelColor : .systemRed
                self.toolsStack.addArrangedSubview(line)
                if !ok, let fix = check["fix"] as? String {
                    let hint = NSTextField(wrappingLabelWithString: "    " + fix)
                    hint.font = .monospacedSystemFont(ofSize: 11, weight: .regular)
                    hint.isSelectable = true
                    hint.textColor = .secondaryLabelColor
                    hint.preferredMaxLayoutWidth = 470
                    self.toolsStack.addArrangedSubview(hint)
                }
            }
            self.window?.layoutIfNeeded()
            if let window = self.window, let content = window.contentView {
                window.setContentSize(content.fittingSize)
            }
        }
    }

    // MARK: Recording keys

    static func shortcut(from event: NSEvent) -> Shortcut? {
        var modifiers: UInt32 = 0
        let flags = event.modifierFlags
        if flags.contains(.control) { modifiers |= UInt32(controlKey) }
        if flags.contains(.option) { modifiers |= UInt32(optionKey) }
        if flags.contains(.command) { modifiers |= UInt32(cmdKey) }
        if flags.contains(.shift) { modifiers |= UInt32(shiftKey) }
        // Shift alone, or no modifier, would take over normal typing.
        guard modifiers & UInt32(controlKey | optionKey | cmdKey) != 0 else { return nil }
        let names: [Int: String] = [
            kVK_Space: "Space", kVK_Return: "↩", kVK_Tab: "⇥", kVK_Delete: "⌫",
            kVK_LeftArrow: "←", kVK_RightArrow: "→", kVK_UpArrow: "↑", kVK_DownArrow: "↓",
            kVK_F1: "F1", kVK_F2: "F2", kVK_F3: "F3", kVK_F4: "F4", kVK_F5: "F5", kVK_F6: "F6",
            kVK_F7: "F7", kVK_F8: "F8", kVK_F9: "F9", kVK_F10: "F10", kVK_F11: "F11", kVK_F12: "F12",
        ]
        let label = names[Int(event.keyCode)] ?? event.charactersIgnoringModifiers?.uppercased() ?? ""
        guard !label.isEmpty else { return nil }
        return Shortcut(keyCode: UInt32(event.keyCode), modifiers: modifiers, label: label)
    }
}
