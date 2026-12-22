import AppKit

/// Grabbit's look: the black ink and the flat backdrop of the logo. Green only for a grab that got
/// everything, red only for one that failed.
enum Look {
    static let caught = NSColor(srgbRed: 0.13, green: 0.64, blue: 0.29, alpha: 1)
    static let failed = NSColor(srgbRed: 0.86, green: 0.16, blue: 0.14, alpha: 1)
    /// Black on light, white on dark.
    static let ink = NSColor(name: nil) { dark($0) ? NSColor(white: 0.96, alpha: 1) : NSColor(white: 0.07, alpha: 1) }
    static let onInk = NSColor(name: nil) { dark($0) ? NSColor(white: 0.07, alpha: 1) : .white }
    /// A quiet panel behind things that belong together.
    static let plate = NSColor(name: nil) { appearance in
        dark(appearance) ? NSColor(white: 1, alpha: 0.07) : NSColor(white: 0, alpha: 0.045)
    }

    static func dark(_ appearance: NSAppearance) -> Bool {
        appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
    }

    static var highContrast: Bool { NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast }
    static var hairline: NSColor { highContrast ? .labelColor : .separatorColor }

    static func rounded(_ size: CGFloat, _ weight: NSFont.Weight = .bold) -> NSFont {
        let font = NSFont.systemFont(ofSize: size, weight: weight)
        return font.fontDescriptor.withDesign(.rounded).flatMap { NSFont(descriptor: $0, size: size) } ?? font
    }
}

/// Short, one-off movement. With Reduce Motion on, things fade or change at once instead.
enum Motion {
    static var reduced: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
    static let quick: TimeInterval = 0.12
    static let normal: TimeInterval = 0.24
    static let easeOut = CAMediaTimingFunction(controlPoints: 0.2, 0.8, 0.2, 1)
    /// Goes a little too far and settles.
    static let pop = CAMediaTimingFunction(controlPoints: 0.3, 1.5, 0.5, 1)

    /// Animates one layer property from a value to where it is now.
    static func from(_ value: Any, _ key: String, on layer: CALayer?, duration: TimeInterval = normal,
                     timing: CAMediaTimingFunction = easeOut) {
        let animation = CABasicAnimation(keyPath: key)
        animation.fromValue = value
        animation.duration = duration
        animation.timingFunction = timing
        layer?.add(animation, forKey: key)
    }

    /// Fades a view in, and slides it the given distance to its place.
    static func enter(_ view: NSView, dx: CGFloat = 0, dy: CGFloat = 0) {
        view.wantsLayer = true
        from(0, "opacity", on: view.layer, duration: 0.2)
        guard !reduced else { return }
        if dx != 0 { from(dx, "transform.translation.x", on: view.layer) }
        if dy != 0 { from(dy, "transform.translation.y", on: view.layer) }
    }
}

/// A window that Escape closes, and that hands the left arrow to `goBack`.
final class QuietWindow: NSWindow {
    var goBack: (() -> Void)?

    override func cancelOperation(_ sender: Any?) { performClose(sender) }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { performClose(nil) }
        else if event.keyCode == 123, let goBack { goBack() }
        else { super.keyDown(with: event) }
    }
}

/// The bandit rabbit, straight from the logo: cropped and scaled, never changed.
enum Rabbit {
    /// Set by the previews, which have no app bundle.
    static var logo: () -> NSImage? = {
        Bundle.main.url(forResource: "AppIcon", withExtension: "icns").flatMap { NSImage(contentsOf: $0) }
    }
    /// The rabbit in the 1024 pixel logo, with some backdrop to the sides.
    private static let crop = CGRect(x: 120, y: 66, width: 780, height: 884)
    static let aspect = crop.width / crop.height

    static func image() -> CGImage? {
        guard let logo = logo(), let largest = logo.representations.max(by: { $0.pixelsWide < $1.pixelsWide }),
              let image = largest.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        let scale = CGFloat(image.width) / 1024
        return image.cropping(to: crop.applying(CGAffineTransform(scaleX: scale, y: scale)))
    }
}

extension Rabbit {
    /// The logo's own backdrop, read from its corner, so the rabbit stands on it without a seam.
    static func backdrop(of image: CGImage?) -> CGColor {
        let light = CGColor(srgbRed: 246 / 255, green: 246 / 255, blue: 246 / 255, alpha: 1)
        guard let corner = image?.cropping(to: CGRect(x: 0, y: 0, width: 1, height: 1)),
              let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return light }
        context.draw(corner, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        guard let bytes = context.data?.assumingMemoryBound(to: UInt8.self) else { return light }
        return CGColor(srgbRed: CGFloat(bytes[0]) / 255, green: CGFloat(bytes[1]) / 255, blue: CGFloat(bytes[2]) / 255, alpha: 1)
    }
}

/// The logo's backdrop with the rabbit behind its lower edge. `peek` is how much of it shows:
/// 0 is hidden, 1 is all of it.
final class PeekView: NSView {
    private let rabbit = CALayer()
    private let cheer = CAShapeLayer()
    private let rabbitHeight: CGFloat
    private(set) var peek: CGFloat

    init(rabbitHeight: CGFloat, peek: CGFloat, cornerRadius: CGFloat = 0) {
        self.rabbitHeight = rabbitHeight
        self.peek = peek
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = cornerRadius
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = true
        let picture = Rabbit.image()
        rabbit.contents = picture
        layer?.backgroundColor = Rabbit.backdrop(of: picture)
        rabbit.contentsGravity = .resizeAspect
        rabbit.minificationFilter = .trilinear
        cheer.strokeColor = Look.caught.cgColor
        cheer.fillColor = nil
        cheer.lineCap = .round
        cheer.lineWidth = 6
        cheer.isHidden = true
        layer?.addSublayer(cheer)
        layer?.addSublayer(rabbit)
        setAccessibilityElement(false)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    private var place: CGRect {
        let width = rabbitHeight * Rabbit.aspect
        return CGRect(x: ((bounds.width - width) / 2).rounded(), y: (-(1 - peek) * rabbitHeight).rounded(),
                      width: width, height: rabbitHeight)
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        rabbit.frame = place
        cheer.frame = bounds
        cheer.path = rays()
        CATransaction.commit()
    }

    /// Moves the rabbit up or down behind the edge.
    func move(to peek: CGFloat, pop: Bool = false) {
        guard peek != self.peek else { return }
        self.peek = peek
        let old = rabbit.position.y
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        rabbit.frame = place
        CATransaction.commit()
        if Motion.reduced { Motion.from(0, "opacity", on: rabbit, duration: 0.2) }
        else { Motion.from(old, "position.y", on: rabbit, duration: pop ? 0.3 : Motion.normal, timing: pop ? Motion.pop : Motion.easeOut) }
    }

    /// Ta-da lines on both sides of the rabbit, like in a comic.
    var cheering = false {
        didSet {
            guard cheering != oldValue else { return }
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            cheer.isHidden = !cheering
            CATransaction.commit()
            guard cheering else { return }
            if Motion.reduced { Motion.from(0, "opacity", on: cheer) } else { Motion.from(0, "strokeEnd", on: cheer, duration: 0.3) }
        }
    }

    private func rays() -> CGPath {
        let path = CGMutablePath()
        let centre = CGPoint(x: bounds.midX, y: bounds.height * 0.42)
        for degrees in [148.0, 166, 184, -4, 14, 32] {
            let angle = degrees * .pi / 180
            let long: CGFloat = degrees == 166 || degrees == 14 ? 34 : 22
            let start: CGFloat = rabbitHeight * 0.62
            path.move(to: CGPoint(x: centre.x + cos(angle) * start, y: centre.y + sin(angle) * start))
            path.addLine(to: CGPoint(x: centre.x + cos(angle) * (start + long), y: centre.y + sin(angle) * (start + long)))
        }
        return path
    }
}

/// The main button of a window: solid ink. Gives a little when pressed.
final class InkButton: NSButton {
    private var hovered = false { didSet { needsDisplay = true } }
    private var hover: NSTrackingArea?

    init(title: String, target: AnyObject?, action: Selector) {
        super.init(frame: .zero)
        self.title = title
        self.target = target
        self.action = action
        isBordered = false
        font = .systemFont(ofSize: 13, weight: .semibold)
        wantsLayer = true
        layer?.cornerCurve = .continuous
        setButtonType(.momentaryChange)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override var intrinsicContentSize: NSSize {
        let text = (title as NSString).size(withAttributes: [.font: font as Any])
        return NSSize(width: max(96, ceil(text.width) + 40), height: 34)
    }

    override var title: String { didSet { invalidateIntrinsicContentSize(); needsDisplay = true } }
    override var wantsUpdateLayer: Bool { false }

    override func draw(_ dirtyRect: NSRect) {
        let shape = NSBezierPath(roundedRect: bounds, xRadius: bounds.height / 2, yRadius: bounds.height / 2)
        Look.ink.withAlphaComponent(isHighlighted ? 0.7 : hovered ? 0.85 : 1).setFill()
        shape.fill()
        let text = NSAttributedString(string: title, attributes: [.font: font as Any, .foregroundColor: Look.onInk])
        let size = text.size()
        text.draw(at: NSPoint(x: (bounds.width - size.width) / 2, y: (bounds.height - size.height) / 2))
    }

    override func drawFocusRingMask() {
        NSBezierPath(roundedRect: bounds, xRadius: bounds.height / 2, yRadius: bounds.height / 2).fill()
    }

    override var focusRingMaskBounds: NSRect { bounds }

    /// Works on the first click also while the browser is in front.
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        guard hover == nil else { return }
        let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self)
        addTrackingArea(area)
        hover = area
    }

    override func mouseEntered(with event: NSEvent) { hovered = true }
    override func mouseExited(with event: NSEvent) { hovered = false }
}

/// A rounded panel. `fill` and hairline follow light, dark and Increase Contrast.
class PlateView: NSView {
    init(cornerRadius: CGFloat = 12) {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = cornerRadius
        layer?.cornerCurve = .continuous
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override var wantsUpdateLayer: Bool { true }

    override func updateLayer() {
        layer?.backgroundColor = Look.plate.cgColor
        layer?.borderWidth = Look.highContrast ? 1 : 0
        layer?.borderColor = NSColor.labelColor.cgColor
    }
}

extension NSStackView {
    convenience init(_ orientation: NSUserInterfaceLayoutOrientation, spacing: CGFloat,
                     alignment: NSLayoutConstraint.Attribute, _ views: [NSView]) {
        self.init(views: views)
        self.orientation = orientation
        self.spacing = spacing
        self.alignment = alignment
    }
}

extension NSTextField {
    static func label(_ text: String, _ font: NSFont, _ color: NSColor = .labelColor) -> NSTextField {
        let label = NSTextField(labelWithString: text)
        label.font = font
        label.textColor = color
        label.lineBreakMode = .byTruncatingTail
        return label
    }

    static func wrapping(_ text: String, _ font: NSFont, _ color: NSColor = .labelColor, width: CGFloat) -> NSTextField {
        let label = NSTextField(wrappingLabelWithString: text)
        label.font = font
        label.textColor = color
        label.isSelectable = false
        label.preferredMaxLayoutWidth = width
        return label
    }
}

extension Array where Element == String {
    /// "Chrome, Arc and Firefox", in English whatever language the Mac is in.
    var listed: String {
        count < 2 ? first ?? "" : dropLast().joined(separator: ", ") + " and " + self[count - 1]
    }
}
