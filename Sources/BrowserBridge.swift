import AppKit
import Foundation

/// Talks to Grabbit's browser extension in Chrome, Arc, Brave, Edge, Vivaldi and other Chromium
/// browsers, through the grabbit-host helper (see Host/main.swift). Safari, and browsers without
/// the extension, fall back to the address of the page in front, read with AppleScript.
enum BrowserBridge {
    static let hostName = "no.wiltrus.grabbit"
    /// Fixed by the "key" in extension/manifest.json.
    static let extensionID = "dmhcohnnkblkdpkflpahappaelgnlgpi"

    struct Browser {
        let name: String
        /// Under ~/Library/Application Support. nil when the browser can't run the extension.
        let profile: String?
        /// The AppleScript expression for the address of the page in front.
        let urlScript: String
    }

    private static let chromium = "URL of active tab of front window"
    static let browsers: [String: Browser] = [
        "com.google.Chrome": Browser(name: "Chrome", profile: "Google/Chrome", urlScript: chromium),
        "com.google.Chrome.beta": Browser(name: "Chrome Beta", profile: "Google/Chrome Beta", urlScript: chromium),
        "com.google.Chrome.canary": Browser(name: "Chrome Canary", profile: "Google/Chrome Canary", urlScript: chromium),
        "org.chromium.Chromium": Browser(name: "Chromium", profile: "Chromium", urlScript: chromium),
        "company.thebrowser.Browser": Browser(name: "Arc", profile: "Arc/User Data", urlScript: chromium),
        "com.brave.Browser": Browser(name: "Brave", profile: "BraveSoftware/Brave-Browser", urlScript: chromium),
        "com.microsoft.edgemac": Browser(name: "Edge", profile: "Microsoft Edge", urlScript: chromium),
        "com.vivaldi.Vivaldi": Browser(name: "Vivaldi", profile: "Vivaldi", urlScript: chromium),
        "com.apple.Safari": Browser(name: "Safari", profile: nil, urlScript: "URL of current tab of front window"),
        "com.apple.SafariTechnologyPreview": Browser(name: "Safari", profile: nil,
                                                     urlScript: "URL of current tab of front window"),
    ]

    static func browser(_ bundleID: String?) -> Browser? { bundleID.flatMap { browsers[$0] } }

    enum Outcome {
        /// The post under the pointer, or the page itself.
        case link(String)
        /// The extension answered, but found nothing to save.
        case nothing
        /// The page can't be read (for example the browser's own pages).
        case unreadable
        /// No extension answered and the address couldn't be read either.
        case noAnswer
    }

    // MARK: Asking the extension

    private static var waiting: [String: (Outcome) -> Void] = [:]
    private static var observing = false
    private static let center = DistributedNotificationCenter.default()

    private static func observe() {
        guard !observing else { return }
        observing = true
        center.addObserver(forName: .init("no.wiltrus.grabbit.result"), object: nil, queue: .main) { note in
            let info = note.userInfo ?? [:]
            guard let id = info["id"] as? String, let done = waiting[id] else { return }
            // Several browsers can have the extension. Only the one in front answers for real.
            let from = info["browser"] as? String ?? ""
            let front = NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? ""
            if !from.isEmpty ? from != front : !(info["focused"] as? Bool ?? false) { return }
            waiting[id] = nil
            if let link = info["link"] as? String, link.hasPrefix("https://") { done(.link(link)) }
            else if !(info["error"] as? String ?? "").isEmpty { done(.unreadable) }
            else { done(.nothing) }
        }
    }

    /// Asks the browser in front for the post under the pointer. Calls back on the main queue.
    static func grab(from bundleID: String, done: @escaping (Outcome) -> Void) {
        observe()
        let id = UUID().uuidString
        waiting[id] = done
        center.postNotificationName(.init("no.wiltrus.grabbit.grab"), object: nil, userInfo: ["id": id],
                                    deliverImmediately: true)
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
            guard waiting.removeValue(forKey: id) != nil else { return }
            // No extension here. The page in front is better than nothing.
            if let page = pageAddress(of: bundleID) { done(.link(page)) } else { done(.noAnswer) }
        }
    }

    /// The address of the page in front, read with AppleScript. macOS asks once for permission.
    static func pageAddress(of bundleID: String) -> String? {
        guard let browser = browsers[bundleID] else { return nil }
        var error: NSDictionary?
        let script = NSAppleScript(source: "tell application id \"\(bundleID)\" to get \(browser.urlScript)")
        let value = script?.executeAndReturnError(&error).stringValue
        return value?.hasPrefix("https://") == true ? value : nil
    }

    /// The names of the browsers where the extension is connected right now.
    static func connectedBrowsers(done: @escaping ([String]) -> Void) {
        var found = Set<String>()
        let token = center.addObserver(forName: .init("no.wiltrus.grabbit.pong"), object: nil, queue: .main) { note in
            if let id = note.userInfo?["browser"] as? String { found.insert(browsers[id]?.name ?? id) }
        }
        center.postNotificationName(.init("no.wiltrus.grabbit.ping"), object: nil, userInfo: nil,
                                    deliverImmediately: true)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
            center.removeObserver(token)
            done(found.sorted())
        }
    }

    // MARK: Setup

    static var hostExecutable: URL { Bundle.main.bundleURL.appendingPathComponent("Contents/MacOS/grabbit-host") }
    static var extensionFolder: URL { Config.supportFolder.appendingPathComponent("Browser Extension") }

    /// Tells every installed Chromium browser where grabbit-host is. Safe to run at every launch.
    static func installHosts() {
        guard FileManager.default.isExecutableFile(atPath: hostExecutable.path) else { return }
        let manifest: [String: Any] = [
            "name": hostName,
            "description": "Grabbit",
            "path": hostExecutable.path,
            "type": "stdio",
            "allowed_origins": ["chrome-extension://\(extensionID)/"],
        ]
        guard let data = try? JSONSerialization.data(withJSONObject: manifest, options: [.prettyPrinted, .sortedKeys])
        else { return }
        let support = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
        // Arc reads Chrome's folder too on some versions, so both are written when they exist.
        for profile in Set(browsers.values.compactMap(\.profile)) {
            let browserFolder = support.appendingPathComponent(profile)
            guard FileManager.default.fileExists(atPath: browserFolder.path) else { continue }
            let folder = browserFolder.appendingPathComponent("NativeMessagingHosts")
            let file = folder.appendingPathComponent(hostName + ".json")
            if (try? Data(contentsOf: file)) == data { continue }
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try? data.write(to: file)
        }
    }

    /// Copies the extension out of the app, to a folder the browser can load and keep.
    static func copyExtension() {
        guard let bundled = Bundle.main.resourceURL?.appendingPathComponent("extension"),
              FileManager.default.fileExists(atPath: bundled.path) else { return }
        let manifest = { (url: URL) in try? Data(contentsOf: url.appendingPathComponent("manifest.json")) }
        let same = manifest(bundled) == manifest(extensionFolder) &&
            (try? Data(contentsOf: bundled.appendingPathComponent("generated/sites.js"))) ==
            (try? Data(contentsOf: extensionFolder.appendingPathComponent("generated/sites.js")))
        if same { return }
        try? FileManager.default.removeItem(at: extensionFolder)
        try? FileManager.default.createDirectory(at: Config.supportFolder, withIntermediateDirectories: true)
        try? FileManager.default.copyItem(at: bundled, to: extensionFolder)
    }

    /// Walks the user through loading the extension.
    static func showSetup() {
        copyExtension()
        installHosts()
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = "Add Grabbit to your browser"
        alert.informativeText = """
            Works in Chrome, Arc, Brave, Edge and Vivaldi.

            1. Click Continue. Grabbit copies the address chrome://extensions and shows the extension folder in Finder.
            2. Paste the address in your browser's address bar and press Return.
            3. Turn on Developer mode (top right).
            4. Click Load unpacked and choose the folder Grabbit showed you.
            5. Restart the browser.

            Then point at a post and press \(Config.shared.shortcut.display).

            Safari: no extension needed. Grabbit saves the page you're on, but can't see what you point at.
            """
        alert.addButton(withTitle: "Continue")
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString("chrome://extensions", forType: .string)
        NSWorkspace.shared.activateFileViewerSelecting([extensionFolder])
    }
}
