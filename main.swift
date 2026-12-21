import Cocoa
import Carbon

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
let menu = NSMenu()
item.menu = menu
// Mappen velges ved installasjon og ligger i ~/Library/Application Support/Grabbit/config.json.
let folder: URL = {
    let home = FileManager.default.homeDirectoryForCurrentUser
    let file = home.appendingPathComponent("Library/Application Support/Grabbit/config.json")
    if let data = try? Data(contentsOf: file),
       let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
       let path = json["mappe"] as? String, !path.isEmpty {
        return URL(fileURLWithPath: (path as NSString).expandingTildeInPath)
    }
    return home.appendingPathComponent("Documents/Grabbit")
}()
let worker = DispatchQueue(label: "grabbit")
var pending = 0
let status = menu.addItem(withTitle: "Pek på innlegg i Aside    ⌃⌥S", action: nil, keyEquivalent: "")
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
    @objc func quit() { app.terminate(nil) }
    var capturing = false
    func capture() {
        guard NSWorkspace.shared.frontmostApplication?.bundleIdentifier == "at.studio.AsideBrowser" else {
            show("Åpne innlegget i Aside, eller velg Lagre kopiert lenke i menyen", "Åpne Aside")
            NSSound.beep()
            return
        }
        guard !capturing else { NSSound.beep(); return }
        capturing = true
        show("Finner innlegg i Aside …", "…")
        // Les pekeren med én gang, også mens forrige nedlasting pågår.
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
            let error = failed ? "Fikk ikke kontakt med Aside" : "Pek på eller åpne innlegget"
            DispatchQueue.main.async {
                self.capturing = false
                guard let link = result else {
                    show(error, failed ? "Aside?" : "Pek på innlegg")
                    NSSound.beep()
                    return
                }
                self.enqueue(Data(link.utf8), mode: "url")
            }
        }
    }
    @objc func save() {
        guard let data = linkData(NSPasteboard.general) else {
            show("Kopier lenken til innlegget først", "Kopier lenke")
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
            show("Kopier et bilde først", "?")
            NSSound.beep()
            return
        }
        enqueue(png, mode: "png")
    }
    func enqueue(_ data: Data, mode inputMode: String) {
        pending += 1
        show("Lagrer …", "")
        worker.async {
            let p = Process(), input = Pipe(), output = Pipe()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
            p.arguments = ["-I", Bundle.main.resourcePath! + "/save.py", inputMode]
            p.standardInput = input
            p.standardOutput = output
            var result = "Kunne ikke lagre. Sjekk tilgang til Dokumenter."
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
                let ok = message.hasPrefix("Lagret") || message.hasPrefix("Finnes")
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
add("Lagre kopiert lenke", #selector(Actions.save))
add("Lagre kopiert bilde", #selector(Actions.saveImage))
add("Åpne lagringsmappen", #selector(Actions.openFolder))
menu.addItem(.separator())
add("Avslutt Grabbit", #selector(Actions.quit))
var key: EventHotKeyRef?
var event = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
let handler = InstallEventHandler(GetApplicationEventTarget(), { _,_,_ in
    actions.capture()
    return noErr
}, 1, &event, nil, nil)
let registered = RegisterEventHotKey(UInt32(kVK_ANSI_S), UInt32(controlKey | optionKey),
    EventHotKeyID(signature: 0x5354494C, id: 1), GetApplicationEventTarget(), 0, &key)
if handler != noErr || registered != noErr { show("Hurtigtasten er opptatt. Bruk menyen.", "!") }
print("handler=\(handler) hotkey=\(registered)")
fflush(stdout)
app.run()
