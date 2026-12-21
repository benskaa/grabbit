import Foundation

/// Where Grabbit's own Python lives. The app from the DMG carries one for each processor type
/// (Contents/Resources/python/arm64 and …/x86_64), so nothing else needs installing. A build from
/// source without it uses the Python from Apple's command-line tools.
enum Runtime {
    static let bundled = Bundle.main.object(forInfoDictionaryKey: "GrabbitBundledTools") as? Bool == true
    static let reinstall = "Part of Grabbit is missing or damaged. Download Grabbit again and replace the app."

    static var bundledPython: String? {
        #if arch(arm64)
        let arch = "arm64"
        #else
        let arch = "x86_64"
        #endif
        guard let resources = Bundle.main.resourcePath else { return nil }
        let path = resources + "/python/\(arch)/bin/python3"
        return FileManager.default.isExecutableFile(atPath: path) ? path : nil
    }

    // On a clean Mac /usr/bin/python3 is a stub that asks to install developer tools.
    static var python: String? { bundled ? bundledPython : "/usr/bin/python3" }
}
