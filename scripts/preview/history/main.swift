// Draws the History window and the Save To and Recent menus offscreen with made-up grabs, so they
// can be looked at without starting Grabbit. Built and run by scripts/render-previews.sh.
//
//   preview <output folder> <sample folder> [video file]
//
// Writes history-light.png, history-dark.png, history-search.png, history-empty.png, settings.png
// and menus.txt.
// Never shows a window, and never reads or writes Grabbit's own settings or history.
import AppKit

let arguments = CommandLine.arguments
guard arguments.count >= 3 else {
    FileHandle.standardError.write("usage: preview <output folder> <sample folder> [video]\n".data(using: .utf8)!)
    exit(2)
}
let out = URL(fileURLWithPath: arguments[1])
let samples = URL(fileURLWithPath: arguments[2])
let video = arguments.count > 3 ? URL(fileURLWithPath: arguments[3]) : nil
let app = NSApplication.shared
app.setActivationPolicy(.prohibited)
try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
try? FileManager.default.createDirectory(at: samples, withIntermediateDirectories: true)

/// A made-up photo: a soft gradient sky, a horizon and a sun, in the given size.
func samplePicture(_ name: String, width: Int, height: Int, hue: CGFloat) -> String {
    let url = samples.appendingPathComponent(name)
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                               bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let bounds = NSRect(x: 0, y: 0, width: width, height: height)
    NSGradient(colors: [NSColor(hue: hue, saturation: 0.55, brightness: 0.95, alpha: 1),
                        NSColor(hue: (hue + 0.12).truncatingRemainder(dividingBy: 1), saturation: 0.7, brightness: 0.45, alpha: 1)])!
        .draw(in: bounds, angle: -90)
    NSColor(hue: (hue + 0.08).truncatingRemainder(dividingBy: 1), saturation: 0.35, brightness: 1, alpha: 0.9).setFill()
    let sun = CGFloat(min(width, height)) * 0.22
    NSBezierPath(ovalIn: NSRect(x: CGFloat(width) * 0.62, y: CGFloat(height) * 0.45, width: sun, height: sun)).fill()
    NSColor(hue: (hue + 0.5).truncatingRemainder(dividingBy: 1), saturation: 0.5, brightness: 0.25, alpha: 1).setFill()
    let ground = NSBezierPath()
    ground.move(to: .zero)
    ground.line(to: NSPoint(x: 0, y: CGFloat(height) * 0.32))
    ground.curve(to: NSPoint(x: CGFloat(width), y: CGFloat(height) * 0.26),
                 controlPoint1: NSPoint(x: CGFloat(width) * 0.3, y: CGFloat(height) * 0.48),
                 controlPoint2: NSPoint(x: CGFloat(width) * 0.6, y: CGFloat(height) * 0.12))
    ground.line(to: NSPoint(x: CGFloat(width), y: 0))
    ground.fill()
    NSGraphicsContext.restoreGraphicsState()
    try? rep.representation(using: .jpeg, properties: [.compressionFactor: 0.85])!.write(to: url)
    return url.path
}

let now = Date()
func ago(_ hours: Double) -> Date { now.addingTimeInterval(-hours * 3600) }
var grabs: [Grab] = []
func add(_ files: [String], _ page: String, _ site: String, _ account: String?, _ date: Date) {
    grabs.append(Grab(id: UUID().uuidString, date: date, files: files, page: page, site: site, account: account))
}
add([samplePicture("2026-12-21_@natgeo_Instagram_C0ffee_01.jpg", width: 1080, height: 1350, hue: 0.58),
     samplePicture("2026-12-21_@natgeo_Instagram_C0ffee_02.jpg", width: 1080, height: 1350, hue: 0.62),
     samplePicture("2026-12-21_@natgeo_Instagram_C0ffee_03.jpg", width: 1080, height: 1350, hue: 0.66)],
    "https://www.instagram.com/p/C0ffee/", "Instagram", "natgeo", ago(0.2))
if let video {
    let copy = samples.appendingPathComponent("2026-12-21_YouTube_dQw4w9WgXcQ_01.mp4")
    try? FileManager.default.removeItem(at: copy)
    try? FileManager.default.copyItem(at: video, to: copy)
    add([copy.path], "https://www.youtube.com/watch?v=dQw4w9WgXcQ", "YouTube", "@RickAstleyYT", ago(1.5))
}
add([samplePicture("2026-12-21_X_1871_01.jpg", width: 1600, height: 900, hue: 0.08)],
    "https://x.com/jack/status/1871", "X (Twitter)", "jack", ago(3))
add([samplePicture("2026-12-20_Pinterest_9876_01.jpg", width: 736, height: 1104, hue: 0.92)],
    "https://www.pinterest.com/pin/9876/", "Pinterest", "pinfan", ago(26))
add([samplePicture("2026-12-20_Reddit_abc123_01.jpg", width: 1200, height: 1200, hue: 0.33)],
    "https://www.reddit.com/comments/abc123/", "Reddit", "spez", ago(30))
add([samplePicture("2026-12-19_Web_8f2a_01.jpg", width: 2048, height: 1365, hue: 0.12)],
    "https://unsplash.com/photos/mountain", "unsplash.com", nil, ago(50))
add([samplePicture("2026-12-18_Behance_999_01.jpg", width: 1400, height: 1050, hue: 0.75),
     samplePicture("2026-12-18_Behance_999_02.jpg", width: 1400, height: 1050, hue: 0.8)],
    "https://www.behance.net/gallery/999", "Behance", "studio_nord", ago(75))
add([samplePicture("2026-12-17_Vimeo_7697_01.jpg", width: 1920, height: 800, hue: 0.5)],
    "https://vimeo.com/7697", "Vimeo", "Lumen Films", ago(98))

// One on a drive that isn't connected, and one whose file was deleted.
add(["/Volumes/GrabbitPreviewDrive/2026-12-16_Instagram_B0b_01.jpg"],
    "https://www.instagram.com/p/B0b/", "Instagram", "magnumphotos", ago(120))
add([samples.appendingPathComponent("deleted.jpg").path], "https://example.com/", "example.com", nil, ago(130))

let history = History(file: samples.appendingPathComponent("history.json"), grabs: grabs)
let before = history.grabs.count
var scanned = false
history.prune { scanned = true }
while !scanned { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
let pruned = "Pruning kept \(history.grabs.count) of \(before) grabs (the deleted file's grab goes, the missing drive's stays)."
let controller = HistoryWindow(history: history)
controller.build()
let window = controller.window!
window.setFrameAutosaveName("")
window.setContentSize(NSSize(width: 880, height: 600))

/// Lets thumbnails, durations and layout arrive.
func settle(_ seconds: TimeInterval) {
    let until = Date().addingTimeInterval(seconds)
    while Date() < until { RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.05)) }
    window.contentView?.layoutSubtreeIfNeeded()
    controller.collection.layoutSubtreeIfNeeded()
}

func render(_ name: String, dark: Bool) {
    window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
    settle(0.6)
    // The frame view holds the title bar and toolbar too.
    guard let view = window.contentView?.superview ?? window.contentView,
          let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
    view.cacheDisplay(in: view.bounds, to: rep)
    let file = out.appendingPathComponent(name)
    try? rep.representation(using: .png, properties: [:])?.write(to: file)
    print(file.path)
}

controller.reload()
settle(3)  // Quick Look thumbnails are made in the background.
controller.collection.selectItems(at: [IndexPath(item: 1, section: 0)], scrollPosition: [])
render("history-light.png", dark: false)
render("history-dark.png", dark: true)
controller.collection.deselectAll(nil)
controller.search("insta")
render("history-search.png", dark: false)

// Dragging the Instagram post puts all three files on the pasteboard, as file URLs.
let drag = NSPasteboard(name: NSPasteboard.Name("GrabbitPreviewDrag"))
controller.search("")
_ = controller.collectionView(controller.collection, writeItemsAt: [IndexPath(item: 0, section: 0)], to: drag)
let dragged = (drag.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]) ?? []
drag.releaseGlobally()

let empty = HistoryWindow(history: History(file: samples.appendingPathComponent("empty.json"), grabs: []))
empty.build()
empty.window!.setFrameAutosaveName("")
empty.window!.setContentSize(NSSize(width: 640, height: 400))
empty.reload()
do {
    let window = empty.window!
    window.appearance = NSAppearance(named: .aqua)
    window.contentView?.layoutSubtreeIfNeeded()
    if let view = window.contentView?.superview, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
        view.cacheDisplay(in: view.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: out.appendingPathComponent("history-empty.png"))
        print(out.appendingPathComponent("history-empty.png").path)
    }
}

// The settings window, with this Mac's settings (read, never saved).
do {
    let settings = SettingsWindow.shared
    settings.build()
    settings.refresh(askBrowsers: false)
    if let window = settings.window {
        window.appearance = NSAppearance(named: .aqua)
        window.contentView?.layoutSubtreeIfNeeded()
        window.setContentSize(window.contentView?.fittingSize ?? window.frame.size)
        window.contentView?.layoutSubtreeIfNeeded()
        if let view = window.contentView?.superview, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
            view.cacheDisplay(in: view.bounds, to: rep)
            try? rep.representation(using: .png, properties: [:])?.write(to: out.appendingPathComponent("settings.png"))
            print(out.appendingPathComponent("settings.png").path)
        }
    }
}

// The menus, as text.
final class Target: NSObject {
    @objc func pick(_ sender: Any?) {}
    @objc func choose(_ sender: Any?) {}
    @objc func clear(_ sender: Any?) {}
    @objc func reveal(_ sender: Any?) {}
    @objc func all(_ sender: Any?) {}
}
let target = Target()
let home = FileManager.default.homeDirectoryForCurrentUser
let folders = ["Documents/Grabbit", "Desktop", "Documents/Grabbit Refs 2", "Pictures"].map { home.appendingPathComponent($0) }
    + [samples, samples.deletingLastPathComponent().appendingPathComponent("Grabbit")]
let saveTo = NSMenu()
Menus.fillSaveTo(saveTo, folders: folders, current: samples, target: target,
                 pick: #selector(Target.pick), choose: #selector(Target.choose), clear: #selector(Target.clear))
let recent = NSMenu()
Menus.fillRecent(recent, grabs: Array(history.grabs.prefix(5)), target: target,
                 reveal: #selector(Target.reveal), showAll: #selector(Target.all))
func describe(_ menu: NSMenu) -> String {
    menu.items.map { item in
        if item.isSeparatorItem { return "  ----" }
        let mark = item.state == .on ? "✓" : " "
        let off = item.isEnabled ? "" : "   (disabled)"
        return "  \(mark) \(item.title)\(off)"
    }.joined(separator: "\n")
}
let text = """
Save To
\(describe(saveTo))

Recent
\(describe(recent))

\(pruned)

Dragging the first grab puts \(dragged.count) file URLs on the pasteboard:
\(dragged.map { "  " + $0.lastPathComponent }.joined(separator: "\n"))

Copy Credit for each grab:
\(history.grabs.map { "  " + $0.credit }.joined(separator: "\n"))
"""
try? text.write(to: out.appendingPathComponent("menus.txt"), atomically: true, encoding: .utf8)
print(out.appendingPathComponent("menus.txt").path)
