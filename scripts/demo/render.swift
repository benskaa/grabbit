// Draws demo.html frame by frame into a folder, without showing a window. render <demo.html> <folder> <frames per second>
import WebKit
let html = URL(fileURLWithPath: CommandLine.arguments[1]), out = URL(fileURLWithPath: CommandLine.arguments[2])
let rate = Double(CommandLine.arguments[3])!
let size = NSRect(x: 0, y: 0, width: 960, height: 560)
final class Renderer: NSObject, WKNavigationDelegate {
    let view = WKWebView(frame: size)
    let window = NSWindow(contentRect: size, styleMask: .borderless, backing: .buffered, defer: false)
    func start() {
        window.contentView = view
        view.navigationDelegate = self
        view.loadFileURL(html, allowingReadAccessTo: html.deletingLastPathComponent())
    }
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        Task { @MainActor in
            for frame in 0..<Int(6 * rate) {
                _ = try await view.evaluateJavaScript("draw(\(Double(frame) / rate)); 0")
                let shot = WKSnapshotConfiguration()
                shot.afterScreenUpdates = true
                let image = try await view.takeSnapshot(configuration: shot)
                let png = NSBitmapImageRep(data: image.tiffRepresentation!)!.representation(using: .png, properties: [:])!
                try png.write(to: out.appendingPathComponent(String(format: "%04d.png", frame)))
            }
            exit(0)
        }
    }
}
NSApplication.shared.setActivationPolicy(.prohibited)
let renderer = Renderer()
renderer.start()
NSApplication.shared.run()
