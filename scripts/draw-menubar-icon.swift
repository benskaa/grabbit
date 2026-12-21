// The menu-bar icon: the rabbit's head with the bandit mask from the app icon, as line art.
// macOS shows it as a template, so only the shape counts, not the colour.
import AppKit

// 36 x 36 design units, y down. Template icon: only alpha matters.
func ellipse(_ cx: CGFloat, _ cy: CGFloat, _ w: CGFloat, _ h: CGFloat, _ deg: CGFloat = 0) -> CGPath {
    var t = CGAffineTransform(translationX: cx, y: cy).rotated(by: deg * .pi / 180)
    return CGPath(ellipseIn: CGRect(x: -w/2, y: -h/2, width: w, height: h), transform: &t)
}

func draw(_ ctx: CGContext, variant: String) {
    ctx.setFillColor(.black); ctx.setStrokeColor(.black)
    let head = ellipse(18, 23.5, 22, 19)
    let earL = ellipse(13.2, 9.5, 6.4, 15, -12)
    let earR = ellipse(23.5, 10, 6.4, 15, 28)
    let body = CGMutablePath(); body.addPath(earL); body.addPath(earR); body.addPath(head)
    // Mask band across the eyes, running out to the knot on the left.
    let band = CGPath(roundedRect: CGRect(x: 5.0, y: 18.2, width: 25.4, height: 6.6), cornerWidth: 3, cornerHeight: 3, transform: nil)
    let tail1 = ellipse(4.6, 18.4, 6.0, 3.2, -30)
    let tail2 = ellipse(4.4, 24.4, 6.0, 3.2, 30)
    let eyeL = ellipse(14.2, 21.5, 4.6, 3.8), eyeR = ellipse(22.4, 21.3, 4.6, 3.8)
    if variant == "line" {
        ctx.setLineWidth(2.3)
        ctx.addPath(earL); ctx.addPath(earR); ctx.strokePath()
        // Hide the ear strokes inside the head, then stroke the head.
        ctx.setBlendMode(.clear); ctx.addPath(head); ctx.fillPath(); ctx.setBlendMode(.normal)
        ctx.addPath(head); ctx.strokePath()
        ctx.addPath(band); ctx.addPath(tail1); ctx.addPath(tail2); ctx.addPath(ellipse(6.2, 21.4, 4.2, 4.2)); ctx.fillPath()
        ctx.setBlendMode(.clear); ctx.addPath(eyeL); ctx.addPath(eyeR); ctx.fillPath(); ctx.setBlendMode(.normal)
        ctx.addPath(ellipse(15.3, 21.6, 1.8, 1.8)); ctx.addPath(ellipse(23.5, 21.4, 1.8, 1.8)); ctx.fillPath()
        // Grin.
        ctx.setLineWidth(1.8); ctx.setLineCap(.round)
        ctx.move(to: CGPoint(x: 13.5, y: 27.6)); ctx.addQuadCurve(to: CGPoint(x: 22.5, y: 27.6), control: CGPoint(x: 18, y: 31.5)); ctx.strokePath()
    } else {
        ctx.addPath(body); ctx.fillPath()
        // Gaps around the band so it reads as a separate mask.
        ctx.setBlendMode(.clear); ctx.setLineWidth(1.6)
        ctx.addPath(band); ctx.strokePath()
        ctx.addPath(tail1); ctx.addPath(tail2); ctx.strokePath()
        ctx.setBlendMode(.normal)
        ctx.addPath(tail1); ctx.addPath(tail2); ctx.fillPath()
        ctx.setBlendMode(.clear)
        ctx.addPath(eyeL); ctx.addPath(eyeR); ctx.fillPath()
        ctx.setLineWidth(1.8); ctx.setLineCap(.round)
        ctx.move(to: CGPoint(x: 13.5, y: 27.6)); ctx.addQuadCurve(to: CGPoint(x: 22.5, y: 27.6), control: CGPoint(x: 18, y: 31.5)); ctx.strokePath()
        ctx.setBlendMode(.normal)
        ctx.addPath(ellipse(15.3, 21.6, 1.8, 1.8)); ctx.addPath(ellipse(23.5, 21.4, 1.8, 1.8)); ctx.fillPath()
    }
}

func render(_ px: Int, _ variant: String) -> NSBitmapImageRep {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4,
                               hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    let ctx = NSGraphicsContext(bitmapImageRep: rep)!.cgContext
    ctx.translateBy(x: 0, y: CGFloat(px)); ctx.scaleBy(x: CGFloat(px) / 36, y: -CGFloat(px) / 36)
    draw(ctx, variant: variant)
    return rep
}

// Writes assets/menubar.png and menubar@2x.png. Run from the repo: swift scripts/draw-menubar-icon.swift
for (px, name) in [(18, "menubar.png"), (36, "menubar@2x.png")] {
    try! render(px, "line").representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "assets/\(name)"))
}
