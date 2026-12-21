import Cocoa
import Carbon

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
let menu = NSMenu()
item.menu = menu
// The save folder is stored in ~/Library/Application Support/Grabbit/config.json.
let configFile = FileManager.default.homeDirectoryForCurrentUser
    .appendingPathComponent("Library/Application Support/Grabbit/config.json")
func savedFolder() -> URL? {
    guard let data = try? Data(contentsOf: configFile),
          let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
          let path = json["folder"] as? String, !path.isEmpty else { return nil }
    return URL(fileURLWithPath: (path as NSString).expandingTildeInPath)
}
let defaultFolder = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Documents/Grabbit")
var folder: URL = savedFolder() ?? defaultFolder
// Asks where to save. Returns false if the user cancels.
@discardableResult
func chooseFolder(first: Bool) -> Bool {
    NSApp.activate(ignoringOtherApps: true)
    let panel = NSOpenPanel()
    panel.canChooseFiles = false
    panel.canChooseDirectories = true
    panel.canCreateDirectories = true
    panel.allowsMultipleSelection = false
    panel.prompt = "Save here"
    panel.title = first ? "Welcome to Grabbit" : "Change save folder"
    panel.message = "Where should Grabbit save what you download?"
    panel.directoryURL = first ? FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first : folder
    guard panel.runModal() == .OK, let url = panel.url else { return false }
    do {
        try FileManager.default.createDirectory(at: configFile.deletingLastPathComponent(), withIntermediateDirectories: true)
        let data = try JSONSerialization.data(withJSONObject: ["folder": url.path])
        try data.write(to: configFile)
        folder = url
        return true
    } catch { return false }
}
let worker = DispatchQueue(label: "grabbit")
var pending = 0
let status = menu.addItem(withTitle: "Point at a post in Aside    ⌃⌥S", action: nil, keyEquivalent: "")
var revision = 0
func show(_ message: String, _ symbol: String) {
    revision += 1
    let id = revision
    status.title = message
    item.button?.toolTip = message
    item.button?.title = pending > 0 ? " ↓\(pending)" : " " + symbol
    DispatchQueue.main.asyncAfter(deadline: .now() + 5) {
        if revision == id && pending == 0 { item.button?.title = "" }
    }
}
item.button?.image = NSImage(systemSymbolName: "bookmark.fill", accessibilityDescription: "Grabbit")
item.button?.imagePosition = .imageLeading
func linkData(_ clip: NSPasteboard) -> Data? {
    guard let s = clip.string(forType: .URL) ?? clip.string(forType: .string),
          s.utf8.count < 65536, s.contains("https://") else { return nil }
    return Data(s.utf8)
}

class Actions: NSObject {
    @objc func openFolder() { NSWorkspace.shared.open(folder) }
    @objc func changeFolder() {
        if chooseFolder(first: false) { show("Saving to \(folder.lastPathComponent)", "✓") }
    }
    @objc func quit() { app.terminate(nil) }
    var capturing = false
    func capture() {
        guard NSWorkspace.shared.frontmostApplication?.bundleIdentifier == "at.studio.AsideBrowser" else {
            show("Open the post in Aside, or choose Save copied link in the menu", "Open Aside")
            NSSound.beep()
            return
        }
        guard !capturing else { NSSound.beep(); return }
        capturing = true
        show("Finding post in Aside …", "…")
        // Read the pointer right away, even while the previous download is running.
        DispatchQueue.global(qos: .userInitiated).async {
            let cli = Process(), output = Pipe()
            cli.executableURL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".local/bin/aside")
            cli.arguments = ["repl", "--host", "local", "--agent", "other", "--title", "Grabbit",
                             "--file", Bundle.main.resourcePath! + "/capture.js"]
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
                    .split(whereSeparator: { $0.isNewline }).first(where: { $0.hasPrefix("STIL:https://") }) {
                    url = String(line.dropFirst(5))
                }
            } catch {}
            let result = url
            let error = failed ? "Could not reach Aside" : "Point at or open a post"
            DispatchQueue.main.async {
                self.capturing = false
                guard let link = result else {
                    show(error, failed ? "Aside?" : "Point at a post")
                    NSSound.beep()
                    return
                }
                self.enqueue(Data(link.utf8), mode: "url")
            }
        }
    }
    @objc func save() {
        guard let data = linkData(NSPasteboard.general) else {
            show("Copy the post link first", "Copy link")
            NSSound.beep()
            return
        }
        enqueue(data, mode: "url")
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
        enqueue(png, mode: "png")
    }
    func enqueue(_ data: Data, mode inputMode: String) {
        pending += 1
        show("Saving …", "")
        worker.async {
            let p = Process(), input = Pipe(), output = Pipe()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
            p.arguments = ["-I", Bundle.main.resourcePath! + "/save.py", inputMode]
            p.standardInput = input
            p.standardOutput = output
            var result = "Could not save. Check folder access."
            do {
                try p.run()
                try input.fileHandleForWriting.write(contentsOf: data)
                try input.fileHandleForWriting.close()
                let out = output.fileHandleForReading.readDataToEndOfFile()
                p.waitUntilExit()
                if p.terminationStatus == 0, let msg = String(data: out, encoding: .utf8) {
                    result = msg.trimmingCharacters(in: .whitespacesAndNewlines)
                }
            } catch {}
            let message = result
            DispatchQueue.main.async {
                pending -= 1
                let ok = message.hasPrefix("Saved") || message.hasPrefix("Already")
                show(message, ok ? "✓" : "!")
                if !ok { NSSound.beep() }
            }
        }
    }
}
let actions = Actions()
func add(_ title: String, _ selector: Selector) {
    menu.addItem(withTitle: title, action: selector, keyEquivalent: "").target = actions
}
menu.addItem(.separator())
add("Save copied link", #selector(Actions.save))
add("Save copied image", #selector(Actions.saveImage))
add("Open save folder", #selector(Actions.openFolder))
add("Change save folder …", #selector(Actions.changeFolder))
menu.addItem(.separator())
add("Quit Grabbit", #selector(Actions.quit))
var key: EventHotKeyRef?
var event = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
let handler = InstallEventHandler(GetApplicationEventTarget(), { _,_,_ in
    actions.capture()
    return noErr
}, 1, &event, nil, nil)
let registered = RegisterEventHotKey(UInt32(kVK_ANSI_S), UInt32(controlKey | optionKey),
    EventHotKeyID(signature: 0x5354494C, id: 1), GetApplicationEventTarget(), 0, &key)
if handler != noErr || registered != noErr { show("Hotkey ⌃⌥S is taken. Use the menu.", "!") }
print("handler=\(handler) hotkey=\(registered)")
fflush(stdout)
// First launch: ask where to save. Cancelling falls back to ~/Documents/Grabbit.
if savedFolder() == nil {
    DispatchQueue.main.async {
        if !chooseFolder(first: true) { show("Saving to \(folder.lastPathComponent)", "✓") }
    }
}
app.run()
