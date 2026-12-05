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

    // Markup stroke: a swoosh with an arrow head, in warm yellow
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -s * 0.006), blur: s * 0.015, color: NSColor.black.withAlphaComponent(0.3).cgColor)
    let yellow = NSColor(srgbRed: 1, green: 0.84, blue: 0.2, alpha: 1).cgColor
    ctx.setStrokeColor(yellow)
    ctx.setLineWidth(s * 0.05)
    let a = CGPoint(x: f.minX + f.width * 0.18, y: f.minY + f.height * 0.28)
    let b = CGPoint(x: f.maxX - f.width * 0.22, y: f.maxY - f.height * 0.25)
    ctx.move(to: a)
    ctx.addQuadCurve(to: b, control: CGPoint(x: f.midX + f.width * 0.15, y: f.minY + f.height * 0.15))
    ctx.strokePath()
    let head = s * 0.11
    let dir = atan2(b.y - (f.minY + f.height * 0.15), b.x - (f.midX + f.width * 0.15))
    ctx.setFillColor(yellow)
    ctx.move(to: CGPoint(x: b.x + cos(dir) * head * 0.45, y: b.y + sin(dir) * head * 0.45))
    ctx.addLine(to: CGPoint(x: b.x + cos(dir + 2.5) * head * 0.6, y: b.y + sin(dir + 2.5) * head * 0.6))
    ctx.addLine(to: CGPoint(x: b.x + cos(dir - 2.5) * head * 0.6, y: b.y + sin(dir - 2.5) * head * 0.6))
    ctx.closePath()
    ctx.fillPath()
    ctx.restoreGState()

    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

for size in [16, 32, 128, 256, 512] {
    try! render(size).write(to: out.appendingPathComponent("icon_\(size)x\(size).png"))
    try! render(size * 2).write(to: out.appendingPathComponent("icon_\(size)x\(size)@2x.png"))
}
