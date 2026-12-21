import Cocoa
import Carbon

// Only one Grabbit at a time. A second copy would fight over the menu bar and the shortcut.
if let id = Bundle.main.bundleIdentifier,
   NSRunningApplication.runningApplications(withBundleIdentifier: id).contains(where: { $0 != .current }) {
    exit(0)
}

// Writing to save.py's input after it has quit (say, Python failed to start) would otherwise kill
// Grabbit with SIGPIPE. Ignored, the write fails with an error that runEngine already handles.
signal(SIGPIPE, SIG_IGN)

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
let menu = NSMenu()
item.menu = menu
let resources = Bundle.main.resourcePath!
let worker = DispatchQueue(label: "grabbit")
var pending = 0
var lastSaved: [String] = []
var revision = 0
var updateProgress: String?
/// How far the running download is, in percent, when the downloader says. "convert" while a video
/// is turned into H.264 after it arrived.
var downloadProgress: Double?
var downloadStage: String?
let statusLine = menu.addItem(withTitle: "", action: nil, keyEquivalent: "")

func idleTitle() -> String { "Point at a post and press \(Config.shared.shortcut.display)" }

/// Next to the icon while downloads run: "↓ 42%" for the running one, "+1" for each one waiting.
func busySymbol() -> String {
    let waiting = pending > 1 ? " +\(pending - 1)" : ""
    if downloadStage == "convert" { return " ↓ …" + waiting }
    if let downloadProgress { return " ↓ \(Int(downloadProgress))%" + waiting }
    return " ↓\(pending)"
}

/// Shows the running download's progress in the menu bar and the menu.
func showProgress() {
    guard pending > 0 else { return }
    item.button?.title = busySymbol()
    guard updateProgress == nil else { return }
    if downloadStage == "convert" {
        statusLine.title = "Converting video to H.264 …"
    } else if let downloadProgress {
        statusLine.title = "Downloading … \(Int(downloadProgress))%"
    }
}

/// Shows a message in the menu and a short symbol next to the icon.
func show(_ message: String, _ symbol: String) {
    revision += 1
    let id = revision
    statusLine.title = updateProgress ?? message
    item.button?.toolTip = message
    item.button?.title = pending > 0 ? busySymbol() : " " + symbol
    DispatchQueue.main.asyncAfter(deadline: .now() + 5) {
        if revision == id && pending == 0 {
            item.button?.title = ""
            statusLine.title = updateProgress ?? idleTitle()
        }
    }
}
item.button?.image = {
    // The rabbit from the app icon, in its own black and white, so it matches the logo.
    if let icon = NSImage(named: "MenuBarIcon") {
        icon.isTemplate = false
        icon.size = NSSize(width: 20 * icon.size.width / max(icon.size.height, 1), height: 20)
        icon.accessibilityDescription = "Grabbit"
        return icon
    }
    return NSImage(systemSymbolName: "bookmark.fill", accessibilityDescription: "Grabbit")
}()
item.button?.imagePosition = .imageLeading

func linkData(_ clip: NSPasteboard) -> Data? {
    guard let s = clip.string(forType: .URL) ?? clip.string(forType: .string),
          s.utf8.count < 65536, s.contains("https://") else { return nil }
    return Data(s.utf8)
}

/// Runs save.py. Calls back on the main queue with its JSON answer, or nil if it could not run.
/// progress is called on the main queue for each progress line. Tool updates run on their own
/// queue, so a slow update never holds up a download.
let updater = DispatchQueue(label: "grabbit-update")
func runEngine(_ mode: String, input: Data = Data(), timeout: TimeInterval = 600, on queue: DispatchQueue = worker,
               job: EngineJob? = nil, progress: ((EngineProgress) -> Void)? = nil,
               done: @escaping ([String: Any]?) -> Void) {
    runScript(python: Runtime.python, script: resources + "/save.py", mode, input: input, timeout: timeout,
              on: queue, job: job, progress: progress, done: done)
}

/// The capture script with the site files filled in. Sites in Application Support override bundled ones.
func captureScript() -> URL? {
    var sites: [String: Any] = [:]
    for folder in [resources + "/sites", Config.supportFolder.appendingPathComponent("sites").path] {
        for name in ((try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []).sorted() where name.hasSuffix(".json") {
            if let data = FileManager.default.contents(atPath: folder + "/" + name),
               let json = try? JSONSerialization.jsonObject(with: data) { sites[name] = json }
        }
    }
    guard let source = try? String(contentsOfFile: resources + "/capture.js", encoding: .utf8),
          let json = try? JSONSerialization.data(withJSONObject: sites.keys.sorted().map { sites[$0]! }),
          let text = String(data: json, encoding: .utf8) else { return nil }
    let file = Config.supportFolder.appendingPathComponent("capture-run.js")
    try? FileManager.default.createDirectory(at: Config.supportFolder, withIntermediateDirectories: true)
    do { try source.replacingOccurrences(of: "/*SITES*/[]", with: text).write(to: file, atomically: true, encoding: .utf8) }
    catch { return nil }
    return file
}

let asideCLI = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".local/bin/aside")

class Actions: NSObject, NSMenuItemValidation {
    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        menuItem.action != #selector(showLast) || !lastSaved.isEmpty
    }

    var capturing = false

    @objc func openFolder() { NSWorkspace.shared.open(Config.shared.saveFolder) }
    @objc func showLast() {
        let urls = lastSaved.map { URL(fileURLWithPath: $0) }.filter { FileManager.default.fileExists(atPath: $0.path) }
        if urls.isEmpty { NSSound.beep() } else { NSWorkspace.shared.activateFileViewerSelecting(urls) }
    }
    @objc func openSettings() { SettingsWindow.shared.show() }
    @objc func quit() { app.terminate(nil) }

    @objc func updateTools() { SettingsWindow.shared.onUpdateTools {} }

    func capture() {
        let front = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        if let front, BrowserBridge.browser(front) != nil {
            captureFromBrowser(front)
            return
        }
        guard front == "at.studio.AsideBrowser" else {
            show("Press the shortcut in your browser, or use Save copied link", "Open a browser")
            NSSound.beep()
            return
        }
        guard FileManager.default.isExecutableFile(atPath: asideCLI.path), let script = captureScript() else {
            show("Aside's command-line tool is missing. Use Save copied link", "Aside?")
            NSSound.beep()
            return
        }
        guard !capturing else { NSSound.beep(); return }
        capturing = true
        show("Finding post in Aside …", "…")
        // Read the pointer right away, even while the previous download is running.
        DispatchQueue.global(qos: .userInitiated).async {
            let cli = Process(), output = Pipe()
            cli.executableURL = self.asideURL
            cli.arguments = ["repl", "--host", "local", "--agent", "other", "--title", "Grabbit", "--file", script.path]
            cli.standardOutput = output
            cli.standardError = FileHandle.nullDevice
            cli.standardInput = FileHandle.nullDevice
            var url: String?
            var failed = true
            do {
                try cli.run()
                DispatchQueue.global().asyncAfter(deadline: .now() + 5) {
                    if cli.isRunning { cli.terminate() }
                }
                let bytes = output.fileHandleForReading.readDataToEndOfFile()
                cli.waitUntilExit()
                failed = cli.terminationStatus != 0
                if !failed, let line = String(decoding: bytes, as: UTF8.self)
                    .split(whereSeparator: { $0.isNewline }).first(where: { $0.hasPrefix("GRABBIT:https://") }) {
                    url = String(line.dropFirst(8))
                }
            } catch {}
            let result = url
            DispatchQueue.main.async {
                self.capturing = false
                guard let link = result else {
                    show(failed ? Quips.say("noAnswer", "Aside isn't answering. Is it running?")
                                : Quips.say("nothing", "Point right at the picture or video."), "!")
                    NSSound.beep()
                    return
                }
                self.enqueue(Data(link.utf8), mode: "url", link: link)
            }
        }
    }
    var asideURL: URL { asideCLI }

    /// Chrome, Arc, Brave, Edge and others through the extension. Safari gives the page in front.
    func captureFromBrowser(_ bundleID: String) {
        guard !capturing else { NSSound.beep(); return }
        capturing = true
        let name = BrowserBridge.browser(bundleID)?.name ?? "the browser"
        show("Finding post in \(name) …", "…")
        BrowserBridge.grab(from: bundleID) { outcome in
            self.capturing = false
            switch outcome {
            case .link(let link):
                self.enqueue(Data(link.utf8), mode: "url", link: link)
            case .nothing:
                show(Quips.say("nothing", "Point right at the picture or video."), "!")
                NSSound.beep()
            case .unreadable:
                show(Quips.say("unreadable", "\(name) doesn't let extensions read this page."), "!")
                NSSound.beep()
            case .noAnswer:
                show(Quips.say("noAnswer", "Choose Set up browser extension in the menu."), "Set up")
                NSSound.beep()
            }
        }
    }

    @objc func setupBrowser() { BrowserBridge.showSetup() }

    // MARK: Cancel

    /// Stops the running download and the ones waiting.
    @objc func cancel() {
        guard !jobs.isEmpty else { return }
        jobs.forEach { $0.cancel() }
        statusLine.title = "Cancelling …"
    }

    func updateCancelItem() {
        cancelItem.isHidden = jobs.isEmpty
        cancelItem.title = jobs.count > 1 ? "Cancel \(jobs.count) Downloads" : "Cancel Download"
    }

    // MARK: History and folders

    @objc func showHistory() {
        HistoryWindow.shared.shortcut = Config.shared.shortcut.display
        HistoryWindow.shared.show()
    }

    @objc func revealGrab(_ sender: NSMenuItem) {
        let files = (sender.representedObject as? [URL] ?? []).filter { FileManager.default.fileExists(atPath: $0.path) }
        if files.isEmpty { NSSound.beep() } else { NSWorkspace.shared.activateFileViewerSelecting(files) }
    }

    @objc func pickFolder(_ sender: NSMenuItem) {
        guard let folder = sender.representedObject as? URL else { return }
        useFolder(folder)
    }

    @objc func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.prompt = "Save here"
        panel.message = "Where should Grabbit save what you download?"
        panel.directoryURL = Config.shared.saveFolder
        NSApp.activate(ignoringOtherApps: true)
        if panel.runModal() == .OK, let url = panel.url { useFolder(url) }
    }

    @objc func clearFolders() {
        Config.shared.clearRecentFolders()
        Config.shared.save()
    }

    /// The next grab uses the new folder.
    func useFolder(_ folder: URL) {
        Config.shared.folder = folder
        Config.shared.save()
        SettingsWindow.shared.reload()
        show("Saving to \(folder.lastPathComponent)", "→")
    }

    @objc func save() {
        guard let data = linkData(NSPasteboard.general) else {
            show("Copy the post link first", "Copy link")
            NSSound.beep()
            return
        }
        enqueue(data, mode: "url", link: nil)
    }

    @objc func saveImage() {
        let clip = NSPasteboard.general
        guard let png = clip.data(forType: .png) ?? clip.data(forType: .tiff).flatMap({
            NSBitmapImageRep(data: $0)?.representation(using: .png, properties: [:])
        }) else {
            show("Copy an image first", "?")
            NSSound.beep()
            return
        }
        enqueue(png, mode: "png", link: nil)
    }

    /// Downloads running or waiting, for Cancel.
    var jobs: [EngineJob] = []

    func enqueue(_ data: Data, mode: String, link: String?) {
        pending += 1
        // Save To applies to new grabs. Waiting ones keep the folder chosen for them.
        let job = EngineJob(folder: Config.shared.saveFolder)
        jobs.append(job)
        updateCancelItem()
        show("Saving …", "")
        // save.py stops a download itself after 15 seconds without progress, so a long limit here
        // only catches a stuck engine. Big files that keep coming in may take their time.
        runEngine(mode, input: data, timeout: 3 * 3600, job: job, progress: { event in
            // Only the running download, and not after it finished or was cancelled.
            guard !job.isCancelled, self.jobs.contains(where: { $0 === job }) else { return }
            switch event {
            case .percent(let value): downloadProgress = value; downloadStage = nil
            case .stage(let stage): downloadStage = stage
            }
            showProgress()
        }) { answer in
            pending -= 1
            downloadProgress = nil
            downloadStage = nil
            self.jobs.removeAll { $0 === job }
            self.updateCancelItem()
            if job.isCancelled && answer?["ok"] as? Bool != true {
                // The user asked for it. No joke, no sound, no notification.
                show("Download cancelled.", "×")
                return
            }
            guard let answer else {
                let message = Runtime.hasPython
                    ? "Grabbit couldn't run. Try quitting and opening it again."
                    : "Python 3 is missing. Run xcode-select --install in Terminal."
                let joke = Quips.line("crash")
                show([joke, message].compactMap { $0 }.joined(separator: " "), "!")
                Notifier.shared.failed(message, link: link, title: joke)
                NSSound.beep()
                return
            }
            let ok = answer["ok"] as? Bool ?? false
            let message = answer["message"] as? String ?? "Done"
            let files = answer["files"] as? [String] ?? []
            let reason = answer["reason"] as? String ?? (message.hasPrefix("Already in") ? "already" : nil)
            let joke = (ok && reason != "already") ? nil : Quips.line(ok ? reason : reason ?? "failed")
            show([joke, message].compactMap { $0 }.joined(separator: " "), ok ? "✓" : "!")
            if ok {
                lastSaved = files
                History.shared.record(files: files,
                                      page: answer["page"] as? String ?? link,
                                      site: answer["site"] as? String ?? (mode == "png" ? "Copied image" : nil),
                                      account: answer["account"] as? String)
                Notifier.shared.saved(message, files: files, title: joke)
            } else {
                Notifier.shared.failed(message, link: link, title: joke)
                NSSound.beep()
            }
        }
    }
}

let actions = Actions()
func add(_ title: String, _ selector: Selector, key: String = "") -> NSMenuItem {
    let entry = menu.addItem(withTitle: title, action: selector, keyEquivalent: key)
    entry.target = actions
    return entry
}
let cancelItem = add("Cancel Download", #selector(Actions.cancel), key: ".")
cancelItem.isHidden = true
menu.addItem(.separator())
_ = add("Save copied link", #selector(Actions.save))
_ = add("Save copied image", #selector(Actions.saveImage))
_ = add("Show last saved in Finder", #selector(Actions.showLast))
_ = add("Open save folder", #selector(Actions.openFolder))

/// Fills the Save To and Recent submenus each time one opens.
final class SubmenuFiller: NSObject, NSMenuDelegate {
    let saveTo = NSMenu(title: "Save To")
    let recent = NSMenu(title: "Recent")

    func menuNeedsUpdate(_ menu: NSMenu) {
        if menu === saveTo {
            Menus.fillSaveTo(menu, folders: Config.shared.recentFolders, current: Config.shared.saveFolder,
                             target: actions, pick: #selector(Actions.pickFolder(_:)),
                             choose: #selector(Actions.chooseFolder), clear: #selector(Actions.clearFolders))
        } else if menu === recent {
            Menus.fillRecent(menu, grabs: History.shared.recent(5), target: actions,
                             reveal: #selector(Actions.revealGrab(_:)), showAll: #selector(Actions.showHistory))
        }
    }
}
let submenus = SubmenuFiller()
func addSubmenu(_ submenu: NSMenu) {
    submenu.delegate = submenus
    submenu.autoenablesItems = false
    let entry = menu.addItem(withTitle: submenu.title, action: nil, keyEquivalent: "")
    entry.submenu = submenu
}
addSubmenu(submenus.saveTo)
menu.addItem(.separator())
_ = add("History …", #selector(Actions.showHistory), key: "y")
addSubmenu(submenus.recent)
menu.addItem(.separator())
_ = add("Settings …", #selector(Actions.openSettings), key: ",")
let updateItem = menu.addItem(withTitle: "Check for Updates …", action: #selector(Updater.performUpdate), keyEquivalent: "")
_ = add("Set up browser extension …", #selector(Actions.setupBrowser))
_ = add("Update download tools", #selector(Actions.updateTools))
menu.addItem(.separator())
_ = add("Quit Grabbit", #selector(Actions.quit), key: "q")
statusLine.title = updateProgress ?? idleTitle()

// MARK: Settings window wiring

let settings = SettingsWindow.shared
settings.tryShortcut = { shortcut in
    let status = Hotkey.register(shortcut)
    if status == noErr { return nil }
    return status == OSStatus(eventHotKeyExistsErr)
        ? "\(shortcut.display) is already used by another app or by macOS. Pick another."
        : "That shortcut can't be used (error \(status))."
}
settings.onChange = { statusLine.title = updateProgress ?? idleTitle() }
settings.runDoctor = { done in runEngine("doctor", timeout: 60) { done(($0?["checks"] as? [[String: Any]]) ?? []) } }
settings.onUpdateTools = { done in
    show("Updating download tools …", "↻")
    runEngine("update", timeout: 600, on: updater) { answer in
        let message = answer?["message"] as? String ?? "Could not update the tools."
        show(message, (answer?["ok"] as? Bool ?? false) ? "✓" : "!")
        done()
    }
}

// MARK: Start

// Downloaded copies carry macOS's quarantine mark on every file inside, which can stop Python,
// ffmpeg and the browser helper from running even after the user chose Open Anyway for Grabbit.
// The user has trusted the app by opening it, so clear the mark from its own files.
if getxattr(Bundle.main.bundlePath, "com.apple.quarantine", nil, 0, 0, 0) >= 0 {
    DispatchQueue.global(qos: .utility).async {
        let clear = Process()
        clear.executableURL = URL(fileURLWithPath: "/usr/bin/xattr")
        clear.arguments = ["-dr", "com.apple.quarantine", Bundle.main.bundlePath]
        try? clear.run()
        clear.waitUntilExit()
    }
}
Notifier.shared.setup()
DispatchQueue.main.async {
    updateItem.target = Updater.shared
    settings.appUpdateButton.target = Updater.shared
    settings.appUpdateButton.action = #selector(Updater.performUpdate)
    Updater.shared.changed = { title, progress in
        updateItem.title = progress ?? title + " …"
        settings.appUpdateButton.title = progress ?? title
        settings.appUpdateButton.isEnabled = progress == nil
        if updateProgress != progress {
            updateProgress = progress
            statusLine.title = progress ?? idleTitle()
        }
    }
    Updater.shared.start()
}
// Keep the browser extension and its helper in step with this version of the app.
BrowserBridge.copyExtension()
BrowserBridge.installHosts()
Hotkey.onPress = { actions.capture() }
let registered = Hotkey.register(Config.shared.shortcut)
if registered != noErr {
    show("\(Config.shared.shortcut.display) is taken. Open Settings to pick another.", "!")
}

// First launch: a short welcome that picks the folder and connects the browser.
Onboarding.shared.onFinish = { statusLine.title = updateProgress ?? idleTitle() }
if !Config.shared.setupDone || Config.shared.folder == nil {
    DispatchQueue.main.async { Onboarding.shared.show() }
}

// Keep the download tools fresh. Sites change often, and so do the downloaders.
func updateIfStale() {
    let stamp = Config.supportFolder.appendingPathComponent("last-update")
    let age = (try? FileManager.default.attributesOfItem(atPath: stamp.path)[.modificationDate] as? Date)
        .flatMap { $0 }.map { Date().timeIntervalSince($0) } ?? .infinity
    if age > 7 * 24 * 3600 { runEngine("update", timeout: 600, on: updater) { _ in } }
}
DispatchQueue.main.asyncAfter(deadline: .now() + 30) { updateIfStale() }
Timer.scheduledTimer(withTimeInterval: 24 * 3600, repeats: true) { _ in updateIfStale() }

app.run()
