import Foundation

/// Where Grabbit's own Python lives. The app from the DMG carries one for each processor type
/// (Contents/Resources/python/arm64 and …/x86_64), so nothing else needs installing. A build from
/// source without it uses the Python from Apple's command-line tools.
enum Runtime {
    static let systemPython = "/usr/bin/python3"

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

    static var python: String { bundledPython ?? systemPython }

    /// True if some Python can run save.py.
    static var hasPython: Bool { bundledPython != nil || FileManager.default.isExecutableFile(atPath: systemPython) }
}
