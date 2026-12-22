import AppKit

/// The rabbit in the menu bar. What Grabbit is doing shows on a small badge in the icon's own
/// corner, so the icon never changes width and nothing next to it moves. When something is saved,
/// the rabbit ducks and pops up with a check mark. A timer runs only during that quarter of a second.
final class MenuBarRabbit {
    enum Mark: Equatable {
        case none
        /// Working. The share that is done, from 0 to 1, when known.
        case busy(Double?)
        case saved
        case failed
        /// Something else happened, like → for a new folder.
        case note(String)
    }

    static let size = NSSize(width: 23, height: 22)
    static let duration: TimeInterval = 0.28

    private weak var button: NSStatusBarButton?
    private let rabbit: NSImage
    private(set) var mark = Mark.none
    private var timer: Timer?

    init(button: NSStatusBarButton?, rabbit: NSImage) {
        self.button = button
        self.rabbit = rabbit
        button?.imagePosition = .imageOnly
        draw()
    }

    func show(_ mark: Mark) {
        guard mark != self.mark else { return }
        self.mark = mark
        timer?.invalidate()
        timer = nil
        guard mark == .saved || mark == .failed, !Motion.reduced else { draw(); return }
        let start = CACurrentMediaTime()
        let timer = Timer(timeInterval: 1 / 60, repeats: true) { [weak self] timer in
            let progress = (CACurrentMediaTime() - start) / MenuBarRabbit.duration
            if progress >= 1 { timer.invalidate() }
            self?.draw(min(progress, 1))
        }
        // Also while the menu is open.
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        draw(0)
    }

    private func draw(_ progress: Double = 1) {
        button?.image = MenuBarRabbit.image(rabbit, mark, progress: progress)
    }

    /// One frame. progress runs from 0 to 1 through the movement.
    static func image(_ rabbit: NSImage, _ mark: Mark, progress: Double = 1) -> NSImage {
        let image = NSImage(size: size, flipped: false) { bounds in
            var offset = NSPoint.zero
            var badge: CGFloat = 1
            if progress < 1, mark == .saved {
                let down = 0.36
                if progress < down {
                    offset.y = -13 * CGFloat(progress / down)
                    badge = 0
                } else {
                    let t = CGFloat((progress - down) / (1 - down))
                    // Shoots a little past its place and settles.
                    let back = 1 + 2.7 * pow(t - 1, 3) + 1.7 * pow(t - 1, 2)
                    offset.y = -13 * (1 - back)
                    badge = min(max(0, back), 1)
                }
            } else if progress < 1, mark == .failed {
                offset.x = 1.8 * CGFloat(sin(progress * 3 * 2 * .pi) * (1 - progress))
            }
            let width = 20 * rabbit.size.width / max(rabbit.size.height, 1)
            NSBezierPath(rect: bounds).addClip()
            rabbit.draw(in: NSRect(x: (bounds.width - width) / 2 + offset.x, y: 1 + offset.y, width: width, height: 20))
            if badge > 0 { draw(mark, scale: badge) }
            return true
        }
        image.isTemplate = false
        return image
    }

    private static func draw(_ mark: Mark, scale: CGFloat) {
        guard mark != .none, let context = NSGraphicsContext.current?.cgContext else { return }
        let radius: CGFloat = 5.5
        let centre = NSPoint(x: size.width - radius - 0.5, y: radius + 0.5)
        context.saveGState()
        defer { context.restoreGState() }
        context.translateBy(x: centre.x, y: centre.y)
        context.scaleBy(x: scale, y: scale)
        func disc(_ radius: CGFloat) -> NSBezierPath {
            NSBezierPath(ovalIn: NSRect(x: -radius, y: -radius, width: radius * 2, height: radius * 2))
        }
        // A white rim, as the rabbit has inside its outline, keeps the badge clear on any menu bar.
        NSColor.white.setFill()
        disc(radius + 0.4).fill()
        (mark == .saved ? Look.caught : mark == .failed ? Look.failed : .black).setFill()
        disc(radius - 0.6).fill()
        NSColor.white.setStroke()
        NSColor.white.setFill()
        switch mark {
        case .none: break
        case .saved:
            let tick = NSBezierPath.tick(in: NSRect(x: -2.4, y: -2.1, width: 4.8, height: 4.2))
            tick.lineWidth = 1.5
            tick.stroke()
        case .failed:
            NSBezierPath(roundedRect: NSRect(x: -0.75, y: -0.6, width: 1.5, height: 3.6), xRadius: 0.75, yRadius: 0.75).fill()
            NSBezierPath(ovalIn: NSRect(x: -0.8, y: -3, width: 1.6, height: 1.6)).fill()
        case .busy(let share?):
            let pie = NSBezierPath()
            pie.move(to: .zero)
            pie.appendArc(withCenter: .zero, radius: 3.3, startAngle: 90,
                          endAngle: 90 - 360 * CGFloat(min(max(share, 0.04), 0.9999)), clockwise: true)
            pie.fill()
        case .busy(nil):
            for x in [-2.4, 0, 2.4] { NSBezierPath(ovalIn: NSRect(x: x - 0.75, y: -0.75, width: 1.5, height: 1.5)).fill() }
        case .note(let symbol):
            let text = NSAttributedString(string: symbol, attributes: [
                .font: NSFont.systemFont(ofSize: 8, weight: .bold), .foregroundColor: NSColor.white])
            let box = text.size()
            text.draw(at: NSPoint(x: -box.width / 2, y: -box.height / 2 + 0.2))
        }
    }
}
