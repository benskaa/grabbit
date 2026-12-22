import AppKit
import Foundation

/// Talks to Grabbit's browser extension in Chrome, Arc, Brave, Edge, Vivaldi and other Chromium
/// browsers, and in Firefox, through the grabbit-host helper (see Host/main.swift). Safari, and
/// Chromium browsers without the extension, fall back to the address of the page in front, read
/// with AppleScript. Firefox can't be asked with AppleScript, so there it's the extension or nothing.
enum BrowserBridge {
    static let hostName = "no.wiltrus.grabbit"
    /// Fixed by the "key" in extension/manifest.json.
    static let extensionID = "dmhcohnnkblkdpkflpahappaelgnlgpi"
    /// Firefox's id for the extension, GECKO_ID in scripts/build-extension.py.
    static let firefoxExtensionID = "grabbit@wiltrus.no"
    /// What the extension answers when the browser hasn't given it access to websites.
    private static let noAccess = "no-host-permission"

    enum Family { case chromium, firefox, safari }

    struct Browser {
        let name: String
        let family: Family
        /// Chromium: the browser's folder under ~/Library/Application Support.
        let profile: String?
        /// The AppleScript expression for the address of the page in front, if the browser has one.
        let urlScript: String?
    }

    private static let chromium = "URL of active tab of front window"
    private static let safari = "URL of current tab of front window"
    static let browsers: [String: Browser] = [
        "com.google.Chrome": Browser(name: "Chrome", family: .chromium, profile: "Google/Chrome", urlScript: chromium),
        "com.google.Chrome.beta": Browser(name: "Chrome Beta", family: .chromium, profile: "Google/Chrome Beta",
                                          urlScript: chromium),
        "com.google.Chrome.canary": Browser(name: "Chrome Canary", family: .chromium, profile: "Google/Chrome Canary",
                                            urlScript: chromium),
        "org.chromium.Chromium": Browser(name: "Chromium", family: .chromium, profile: "Chromium", urlScript: chromium),
        "company.thebrowser.Browser": Browser(name: "Arc", family: .chromium, profile: "Arc/User Data",
                                              urlScript: chromium),
        "com.brave.Browser": Browser(name: "Brave", family: .chromium, profile: "BraveSoftware/Brave-Browser",
                                     urlScript: chromium),
        "com.microsoft.edgemac": Browser(name: "Edge", family: .chromium, profile: "Microsoft Edge", urlScript: chromium),
        "com.vivaldi.Vivaldi": Browser(name: "Vivaldi", family: .chromium, profile: "Vivaldi", urlScript: chromium),
        // More Chromium browsers, and the beta and developer editions of the ones above. A wrong folder
        // name only means no host file is written for it, and a wrong id means the browser isn't found.
        "com.google.Chrome.dev": Browser(name: "Chrome Dev", family: .chromium, profile: "Google/Chrome Dev",
                                         urlScript: chromium),
        "com.brave.Browser.beta": Browser(name: "Brave Beta", family: .chromium,
                                          profile: "BraveSoftware/Brave-Browser-Beta", urlScript: chromium),
        "com.brave.Browser.nightly": Browser(name: "Brave Nightly", family: .chromium,
                                             profile: "BraveSoftware/Brave-Browser-Nightly", urlScript: chromium),
        "com.microsoft.edgemac.Beta": Browser(name: "Edge Beta", family: .chromium, profile: "Microsoft Edge Beta",
                                              urlScript: chromium),
        "com.microsoft.edgemac.Dev": Browser(name: "Edge Dev", family: .chromium, profile: "Microsoft Edge Dev",
                                             urlScript: chromium),
        "com.operasoftware.Opera": Browser(name: "Opera", family: .chromium, profile: "com.operasoftware.Opera",
                                           urlScript: chromium),
        "com.operasoftware.OperaGX": Browser(name: "Opera GX", family: .chromium, profile: "com.operasoftware.OperaGX",
                                             urlScript: chromium),
        "company.thebrowser.dia": Browser(name: "Dia", family: .chromium, profile: "Dia/User Data", urlScript: chromium),
        "ai.perplexity.comet": Browser(name: "Comet", family: .chromium, profile: "Comet", urlScript: chromium),
        "at.studio.AsideBrowser": Browser(name: "Aside", family: .chromium, profile: "Aside", urlScript: chromium),
        "com.naver.Whale": Browser(name: "Whale", family: .chromium, profile: "Naver/Whale", urlScript: chromium),
        "org.chromium.Thorium": Browser(name: "Thorium", family: .chromium, profile: "Thorium", urlScript: chromium),
        "ru.yandex.desktop.yandex-browser": Browser(name: "Yandex Browser", family: .chromium, profile: "YandexBrowser",
                                                    urlScript: chromium),
        // All Firefox editions share ~/Library/Application Support/Firefox and Mozilla's host folder.
        "org.mozilla.firefox": Browser(name: "Firefox", family: .firefox, profile: nil, urlScript: nil),
        "org.mozilla.firefoxdeveloperedition": Browser(name: "Firefox Developer Edition", family: .firefox,
                                                       profile: nil, urlScript: nil),
        "org.mozilla.nightly": Browser(name: "Firefox Nightly", family: .firefox, profile: nil, urlScript: nil),
        "com.apple.Safari": Browser(name: "Safari", family: .safari, profile: nil, urlScript: safari),
        "com.apple.SafariTechnologyPreview": Browser(name: "Safari", family: .safari, profile: nil, urlScript: safari),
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

    private static var waiting: [String: (browser: String, done: (Outcome) -> Void)] = [:]
    private static var observing = false
    private static let center = DistributedNotificationCenter.default()

    private static func observe() {
        guard !observing else { return }
        observing = true
        center.addObserver(forName: .init("no.wiltrus.grabbit.result"), object: nil, queue: .main) { note in
            let info = note.userInfo ?? [:]
            guard let id = info["id"] as? String, let asked = waiting[id] else { return }
            // Several browsers can have the extension. Only the one in front answers for real.
            let from = info["browser"] as? String ?? ""
            let front = NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? ""
            if !from.isEmpty ? from != front : !(info["focused"] as? Bool ?? false) { return }
            waiting[id] = nil
            let error = info["error"] as? String ?? ""
            if let link = info["link"] as? String, link.hasPrefix("https://") { asked.done(.link(link)) }
            // The extension is there but may not read pages. Same as no extension: set it up.
            else if error == noAccess { fallback(asked.browser, asked.done) }
            else if !error.isEmpty { asked.done(.unreadable) }
            else { asked.done(.nothing) }
        }
    }

    /// Asks the browser in front for the post under the pointer. Calls back on the main queue.
    static func grab(from bundleID: String, done: @escaping (Outcome) -> Void) {
        observe()
        let id = UUID().uuidString
        waiting[id] = (bundleID, done)
        center.postNotificationName(.init("no.wiltrus.grabbit.grab"), object: nil, userInfo: ["id": id],
                                    deliverImmediately: true)
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
            guard waiting.removeValue(forKey: id) != nil else { return }
            fallback(bundleID, done)
        }
    }

    /// No extension here. The page in front is better than nothing, where the browser can tell.
    private static func fallback(_ bundleID: String, _ done: (Outcome) -> Void) {
        if let page = pageAddress(of: bundleID) { done(.link(page)) } else { done(.noAnswer) }
    }

    /// The address of the page in front, read with AppleScript. macOS asks once for permission.
    /// nil for browsers without AppleScript, like Firefox.
    static func pageAddress(of bundleID: String) -> String? {
        guard let expression = browsers[bundleID]?.urlScript else { return nil }
        var error: NSDictionary?
        let script = NSAppleScript(source: "tell application id \"\(bundleID)\" to get \(expression)")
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

    private static let support = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support")
    static var hostExecutable: URL { Bundle.main.bundleURL.appendingPathComponent("Contents/MacOS/grabbit-host") }
    static var extensionFolder: URL { Config.supportFolder.appendingPathComponent("Browser Extension") }
    static var firefoxExtensionFolder: URL { Config.supportFolder.appendingPathComponent("Browser Extension (Firefox)") }
    /// The same Firefox extension as one file, for Developer Edition and Nightly.
    static var firefoxPackage: URL { Config.supportFolder.appendingPathComponent("Grabbit for Firefox.xpi") }

    private static func exists(_ url: URL) -> Bool { FileManager.default.fileExists(atPath: url.path) }

    /// Tells every installed Chromium browser, and Firefox, where grabbit-host is. Safe to run at every launch.
    static func installHosts() {
        guard FileManager.default.isExecutableFile(atPath: hostExecutable.path) else { return }
        let base: [String: Any] = [
            "name": hostName,
            "description": "Grabbit",
            "path": hostExecutable.path,
            "type": "stdio",
        ]
        // Arc reads Chrome's folder too on some versions, so both are written when they exist.
        let chromiumProfiles = Set(browsers.values.filter { $0.family == .chromium }.compactMap(\.profile))
        for profile in chromiumProfiles where exists(support.appendingPathComponent(profile)) {
            writeHost(base.merging(["allowed_origins": ["chrome-extension://\(extensionID)/"]]) { $1 },
                      into: support.appendingPathComponent(profile))
        }
        // Every Firefox edition reads ~/Library/Application Support/Mozilla/NativeMessagingHosts.
        if exists(support.appendingPathComponent("Firefox")) {
            writeHost(base.merging(["allowed_extensions": [firefoxExtensionID]]) { $1 },
                      into: support.appendingPathComponent("Mozilla"))
        }
    }

    private static func writeHost(_ manifest: [String: Any], into browserFolder: URL) {
        guard let data = try? JSONSerialization.data(withJSONObject: manifest, options: [.prettyPrinted, .sortedKeys])
        else { return }
        let folder = browserFolder.appendingPathComponent("NativeMessagingHosts")
        let file = folder.appendingPathComponent(hostName + ".json")
        if (try? Data(contentsOf: file)) == data { return }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? data.write(to: file)
    }

    /// Copies the extensions out of the app, to folders the browsers can load and keep.
    static func copyExtension() {
        copy("extension", to: extensionFolder)
        copy("extension-firefox", to: firefoxExtensionFolder)
        copy("extension-firefox.xpi", to: firefoxPackage)
    }

    private static func copy(_ resource: String, to target: URL) {
        guard let bundled = Bundle.main.resourceURL?.appendingPathComponent(resource), exists(bundled) else { return }
        // A folder is compared by the files that matter, a single file (the .xpi) by itself.
        let isFolder = (try? bundled.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory ?? false
        let files = isFolder ? ["manifest.json", "background.js", "popup.js", "popup.html", "generated/core.js",
                                "generated/sites.js"] : [""]
        let same = files.allSatisfy { file in
            let read = { (url: URL) in try? Data(contentsOf: file.isEmpty ? url : url.appendingPathComponent(file)) }
            return read(bundled) == read(target)
        }
        if same && exists(target) { return }
        try? FileManager.default.removeItem(at: target)
        try? FileManager.default.createDirectory(at: Config.supportFolder, withIntermediateDirectories: true)
        try? FileManager.default.copyItem(at: bundled, to: target)
    }

    private static func installed(_ family: Family) -> Bool {
        if family == .firefox && exists(support.appendingPathComponent("Firefox")) { return true }
        return browsers.contains { id, browser in
            browser.family == family && NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) != nil
        }
    }

    /// The Mac's default browser, from the app that opens web links.
    static var defaultBrowser: String? {
        NSWorkspace.shared.urlForApplication(toOpen: URL(string: "https://example.com")!).flatMap { Bundle(url: $0)?.bundleIdentifier }
    }

    /// The browser setup starts with: the one in front, or the default one.
    private static var setupFront: String?

    /// Walks the user through loading the extension, in the browser in front if it's one that can.
    static func showSetup() {
        // Clicking the menu-bar icon leaves the browser in front. From Settings, Grabbit is.
        // The browser in front if it's one that needs the extension, else the Mac's default browser.
        // Safari needs nothing, so it never counts here.
        setupFront = [NSWorkspace.shared.frontmostApplication?.bundleIdentifier, defaultBrowser]
            .compactMap { $0 }.first { browser($0).map { $0.family != .safari } ?? false }
        let front = browser(setupFront)?.family
        copyExtension()
        installHosts()
        NSApp.activate(ignoringOtherApps: true)
        switch front {
        case .chromium: showChromiumSetup()
        case .firefox: showFirefoxSetup()
        default:
            let chromium = installed(.chromium), firefox = installed(.firefox)
            if firefox && !chromium { return showFirefoxSetup() }
            if chromium && !firefox { return showChromiumSetup() }
            if !chromium && !firefox {
                let alert = NSAlert()
                alert.messageText = "Safari needs no extension"
                alert.informativeText = "Open a post in Safari and press \(Config.shared.shortcut.display). Allow Grabbit to read the page address when asked. In any browser, you can copy a link and choose Save from Clipboard."
                alert.runModal()
                return
            }
            let alert = NSAlert()
            alert.messageText = "Which browser?"
            alert.informativeText = "Choose your browser to set up the extension. Safari works without one."
            alert.addButton(withTitle: "Chrome, Arc, Brave, Edge or Vivaldi")
            alert.addButton(withTitle: "Firefox")
            alert.addButton(withTitle: "Cancel")
            switch alert.runModal() {
            case .alertFirstButtonReturn: showChromiumSetup()
            case .alertSecondButtonReturn: showFirefoxSetup()
            default: break
            }
        }
    }

    /// A small window that stays in front, with the steps and a live "connected" check. See ExtensionGuide.
    private static func showChromiumSetup() {
        guard exists(extensionFolder.appendingPathComponent("manifest.json")), exists(hostExecutable) else {
            let alert = NSAlert()
            alert.messageText = Runtime.reinstall
            alert.runModal()
            return
        }
        let choices = browsers
            .filter { $0.value.family == .chromium && NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0.key) != nil }
            .map { ExtensionGuide.Choice(id: $0.key, name: $0.value.name) }
            .sorted { $0.name < $1.name }
        guard !choices.isEmpty else { return }
        ExtensionGuide.show(choices, preferring: setupFront, folder: extensionFolder)
    }

    private static func showFirefoxSetup() {
        let alert = NSAlert()
        guard exists(firefoxExtensionFolder.appendingPathComponent("manifest.json")), exists(hostExecutable) else {
            alert.messageText = Runtime.reinstall
            alert.runModal()
            return
        }
        alert.messageText = "Add Grabbit to Firefox"
        alert.informativeText = """
            Firefox removes this extension when it quits. Repeat these steps each time, or use Save from Clipboard.

            1. Click Continue to copy the address and show the extension folder in Finder.
            2. Paste the address into Firefox’s address bar and press Return.
            3. Click Load Temporary Add-on. Open the highlighted folder in Finder and drag manifest.json into the file picker. Click Open.
            4. Click Grabbit in Firefox’s Extensions menu. If asked, choose Allow on all sites so Grabbit can see what you point at.

            Point at a post and press \(Config.shared.shortcut.display).
            """
        alert.addButton(withTitle: "Continue")
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString("about:debugging#/runtime/this-firefox", forType: .string)
        NSWorkspace.shared.activateFileViewerSelecting([firefoxExtensionFolder])
    }
}
