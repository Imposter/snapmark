// Renders the SnapMark app icon into an .iconset folder. Usage: swift make-icon.swift <out.iconset>
import AppKit

let out = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "AppIcon.iconset")
try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)

func render(_ px: Int) -> Data {
    let s = CGFloat(px)
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let ctx = NSGraphicsContext.current!.cgContext

    // macOS icon grid: 824/1024 body with ~22.5% corner radius
    let inset = s * 100 / 1024
    let body = CGRect(x: inset, y: inset, width: s - inset * 2, height: s - inset * 2)
    let radius = body.width * 0.225
    let shape = CGPath(roundedRect: body, cornerWidth: radius, cornerHeight: radius, transform: nil)

    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -s * 0.01), blur: s * 0.03, color: NSColor.black.withAlphaComponent(0.35).cgColor)
    ctx.addPath(shape)
    ctx.setFillColor(NSColor.black.cgColor)
    ctx.fillPath()
    ctx.restoreGState()

    ctx.saveGState()
    ctx.addPath(shape)
    ctx.clip()
    let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: [
        NSColor(srgbRed: 0.36, green: 0.30, blue: 0.98, alpha: 1).cgColor,
        NSColor(srgbRed: 0.62, green: 0.25, blue: 0.86, alpha: 1).cgColor,
        NSColor(srgbRed: 0.98, green: 0.36, blue: 0.48, alpha: 1).cgColor,
    ] as CFArray, locations: [0, 0.55, 1])!
    ctx.drawLinearGradient(gradient, start: CGPoint(x: body.minX, y: body.maxY), end: CGPoint(x: body.maxX, y: body.minY), options: [])
    // soft top sheen
    let sheen = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: [
        NSColor.white.withAlphaComponent(0.22).cgColor, NSColor.white.withAlphaComponent(0).cgColor,
    ] as CFArray, locations: [0, 1])!
    ctx.drawLinearGradient(sheen, start: CGPoint(x: 0, y: body.maxY), end: CGPoint(x: 0, y: body.midY), options: [])
    ctx.restoreGState()

    // Viewfinder brackets
    let f = body.insetBy(dx: body.width * 0.2, dy: body.width * 0.2)
    let arm = f.width * 0.26
    let lw = s * 0.045
    ctx.setStrokeColor(NSColor.white.cgColor)
    ctx.setLineWidth(lw)
    ctx.setLineCap(.round)
    ctx.setLineJoin(.round)
    let corners: [(CGPoint, CGFloat, CGFloat)] = [
        (CGPoint(x: f.minX, y: f.maxY), 1, -1), (CGPoint(x: f.maxX, y: f.maxY), -1, -1),
        (CGPoint(x: f.minX, y: f.minY), 1, 1), (CGPoint(x: f.maxX, y: f.minY), -1, 1),
    ]
    for (c, sx, sy) in corners {
        ctx.move(to: CGPoint(x: c.x + sx * arm, y: c.y))
        ctx.addLine(to: c)
        ctx.addLine(to: CGPoint(x: c.x, y: c.y + sy * arm))
    }
    ctx.strokePath()

    // Markup arrow: a straight, tapered shaft and a broad, sharp head (like the editor's arrow tool),
    // in warm yellow. Drawn as one filled polygon so the head reads clearly at every size.
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -s * 0.006), blur: s * 0.015, color: NSColor.black.withAlphaComponent(0.3).cgColor)
    let tail = CGPoint(x: f.minX + f.width * 0.2, y: f.minY + f.height * 0.2)
    let tip = CGPoint(x: f.maxX - f.width * 0.17, y: f.maxY - f.height * 0.17)
    let len = hypot(tip.x - tail.x, tip.y - tail.y)
    let u = CGPoint(x: (tip.x - tail.x) / len, y: (tip.y - tail.y) / len)   // along the arrow
    let n = CGPoint(x: -u.y, y: u.x)                                        // perpendicular
    func pt(_ along: CGFloat, _ side: CGFloat) -> CGPoint {
        CGPoint(x: tail.x + u.x * along * len + n.x * side * len, y: tail.y + u.y * along * len + n.y * side * len)
    }
    let headBase: CGFloat = 0.6    // where the head starts, as a fraction of the length
    let headHalf: CGFloat = 0.2    // half the head's width
    let shaftEnd: CGFloat = 0.065  // half the shaft's width where it meets the head
    let shaftTail: CGFloat = 0.03  // half the shaft's width at the tail
    let arrow = CGMutablePath()
    arrow.move(to: pt(1, 0))
    arrow.addLine(to: pt(headBase - 0.04, headHalf))
    arrow.addLine(to: pt(headBase, shaftEnd))
    arrow.addLine(to: pt(0, shaftTail))
    arrow.addArc(center: tail, radius: shaftTail * len, startAngle: atan2(n.y, n.x), endAngle: atan2(-n.y, -n.x), clockwise: false)
    arrow.addLine(to: pt(headBase, -shaftEnd))
    arrow.addLine(to: pt(headBase - 0.04, -headHalf))
    arrow.closeSubpath()
    ctx.addPath(arrow)
    ctx.setFillColor(NSColor(srgbRed: 1, green: 0.84, blue: 0.2, alpha: 1).cgColor)
    ctx.fillPath()
    ctx.restoreGState()

    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

for size in [16, 32, 128, 256, 512] {
    try! render(size).write(to: out.appendingPathComponent("icon_\(size)x\(size).png"))
    try! render(size * 2).write(to: out.appendingPathComponent("icon_\(size)x\(size)@2x.png"))
}
