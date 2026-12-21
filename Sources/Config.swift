import Carbon
import Foundation

/// A global keyboard shortcut.
struct Shortcut: Equatable {
    var keyCode: UInt32
    var modifiers: UInt32  // Carbon flags: cmdKey, shiftKey, optionKey, controlKey
    var label: String

    static let standard = Shortcut(keyCode: UInt32(kVK_ANSI_S), modifiers: UInt32(controlKey | optionKey), label: "S")

    var display: String {
        var text = ""
        if modifiers & UInt32(controlKey) != 0 { text += "⌃" }
        if modifiers & UInt32(optionKey) != 0 { text += "⌥" }
        if modifiers & UInt32(shiftKey) != 0 { text += "⇧" }
        if modifiers & UInt32(cmdKey) != 0 { text += "⌘" }
        return text + label
    }
}

/// Settings, stored in ~/Library/Application Support/Grabbit/config.json.
/// save.py reads the same file, so keep the names in step with it.
final class Config {
    static let supportFolder = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/Grabbit")
    static let file = supportFolder.appendingPathComponent("config.json")
    static let defaultFolder = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Documents/Grabbit")
    static let shared = Config()

    /// Setting a folder also puts it first in recentFolders, for the Save To menu.
    var folder: URL? {
        didSet { if let folder { remember(folder) } }
    }
    /// Folders saved to lately, newest first, at most maxRecentFolders. The current one included.
    var recentFolders: [URL] = []
    static let maxRecentFolders = 8
    /// How save.py names files: "date" (2026-12-21_Instagram_C0ffee_01.jpg), "date-account"
    /// (2026-12-21_@natgeo_Instagram_C0ffee_01.jpg) or "account-date" (@natgeo_2026-12-21_…).
    var naming = "date"
    var shortcut = Shortcut.standard
    /// "compatible": H.264 up to 1080p, opens everywhere. "best": whatever the site offers.
    var quality = "compatible"
    var notifications = true
    /// Use the login from this browser's cookies: "" (off), "chrome", "safari", "firefox", "brave",
    /// "edge", "vivaldi", "chromium". Off by default. macOS may ask for Keychain access once.
    var cookiesFrom = ""
    var setupDone = false

    /// The folder to save to. Falls back to ~/Documents/Grabbit until one is chosen.
    var saveFolder: URL { folder ?? Config.defaultFolder }

    private init() {
        guard let data = try? Data(contentsOf: Config.file),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return }
        if let path = json["folder"] as? String, !path.isEmpty {
            folder = URL(fileURLWithPath: (path as NSString).expandingTildeInPath)
        }
        if let s = json["shortcut"] as? [String: Any], let code = s["keyCode"] as? Int,
           let modifiers = s["modifiers"] as? Int, let label = s["label"] as? String {
            shortcut = Shortcut(keyCode: UInt32(code), modifiers: UInt32(modifiers), label: label)
        }
        quality = json["quality"] as? String ?? quality
        notifications = json["notifications"] as? Bool ?? notifications
        cookiesFrom = json["cookiesFrom"] as? String ?? ""
        setupDone = json["setupDone"] as? Bool ?? false
        naming = json["naming"] as? String ?? naming
        recentFolders = (json["recentFolders"] as? [String] ?? []).filter { !$0.isEmpty }
            .map { URL(fileURLWithPath: ($0 as NSString).expandingTildeInPath) }
        if let folder, !recentFolders.contains(folder) { recentFolders.insert(folder, at: 0) }
        recentFolders = Array(recentFolders.prefix(Config.maxRecentFolders))
    }

    private func remember(_ url: URL) {
        recentFolders.removeAll { $0.standardizedFileURL == url.standardizedFileURL }
        recentFolders.insert(url, at: 0)
        recentFolders = Array(recentFolders.prefix(Config.maxRecentFolders))
    }

    /// Forgets every recent folder but the current one.
    func clearRecentFolders() {
        recentFolders = folder.map { [$0] } ?? []
    }

    func save() {
        // Keep keys this version doesn't know about.
        var json = (try? Data(contentsOf: Config.file))
            .flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
        if let folder { json["folder"] = folder.path }
        json["shortcut"] = ["keyCode": Int(shortcut.keyCode), "modifiers": Int(shortcut.modifiers), "label": shortcut.label]
        json["quality"] = quality
        json["notifications"] = notifications
        json["cookiesFrom"] = cookiesFrom
        json["setupDone"] = setupDone
        json["naming"] = naming
        json["recentFolders"] = recentFolders.map(\.path)
        try? FileManager.default.createDirectory(at: Config.supportFolder, withIntermediateDirectories: true)
        if let data = try? JSONSerialization.data(withJSONObject: json, options: [.prettyPrinted, .sortedKeys]) {
            try? data.write(to: Config.file)
        }
    }
}
