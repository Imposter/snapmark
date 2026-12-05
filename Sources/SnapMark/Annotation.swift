import AppKit

enum Tool: String, CaseIterable {
    case select, pen, highlighter, line, arrow, rectangle, ellipse, text, counter, pixelate

    var symbol: String {
        switch self {
        case .select: "cursorarrow"
        case .pen: "pencil.tip"
        case .highlighter: "highlighter"
        case .line: "line.diagonal"
        case .arrow: "arrow.up.right"
        case .rectangle: "rectangle"
        case .ellipse: "circle"
        case .text: "textformat"
        case .counter: "1.circle"
        case .pixelate: "checkerboard.rectangle"
        }
    }

    var title: String {
        switch self {
        case .select: "Select & Move"
        case .pen: "Pen"
        case .highlighter: "Highlighter"
        case .line: "Line"
        case .arrow: "Arrow"
        case .rectangle: "Rectangle"
        case .ellipse: "Ellipse"
        case .text: "Text"
        case .counter: "Counter"
        case .pixelate: "Pixelate"
        }
    }

    var key: String {
        switch self {
        case .select: "v"
        case .pen: "p"
        case .highlighter: "m"
        case .line: "l"
        case .arrow: "a"
        case .rectangle: "r"
        case .ellipse: "o"
        case .text: "t"
        case .counter: "n"
        case .pixelate: "b"
        }
    }

    var isShape: Bool { self == .rectangle || self == .ellipse }
}

struct Annotation {
    var id = UUID()
    var tool: Tool
    var color: NSColor
    var width: CGFloat
    var points: [CGPoint]
    var filled = false
    var text = ""
    var number = 0

    var p1: CGPoint { points.first ?? .zero }
    var p2: CGPoint { points.last ?? .zero }
    var rect: CGRect { CGRect(corner: p1, corner: p2) }

    var lineWidth: CGFloat { tool == .highlighter ? width * 3 + 8 : width }
    var fontSize: CGFloat { max(12, width * 3 + 10) }
    var font: NSFont { .systemFont(ofSize: fontSize, weight: .semibold) }
    var counterRadius: CGFloat { width * 1.6 + 9 }
    var arrowHeadLength: CGFloat { max(10, width * 3 + 8) }

    var textAttributes: [NSAttributedString.Key: Any] { [.font: font, .foregroundColor: color] }

    /// Text is anchored at its top-left corner (p1).
    var textRect: CGRect {
        guard !text.isEmpty else { return CGRect(x: p1.x, y: p1.y - fontSize, width: 1, height: fontSize) }
        let size = (text as NSString).boundingRect(with: CGSize(width: 100_000, height: 100_000),
                                                   options: [.usesLineFragmentOrigin],
                                                   attributes: textAttributes).size
        let h = ceil(size.height)
        return CGRect(x: p1.x, y: p1.y - h, width: ceil(size.width), height: h)
    }

    var isDegenerate: Bool {
        switch tool {
        case .line, .arrow: hypot(p2.x - p1.x, p2.y - p1.y) < 2
        case .rectangle, .ellipse, .pixelate: rect.width < 2 || rect.height < 2
        case .text: text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        default: false
        }
    }

    /// Tight visual frame (used for the selection outline).
    var frame: CGRect {
        switch tool {
        case .text:
            return textRect
        case .counter:
            let r = counterRadius
            return CGRect(x: p1.x - r, y: p1.y - r, width: r * 2, height: r * 2)
        case .pixelate:
            return rect
        case .pen, .highlighter:
            var minX = CGFloat.infinity, minY = CGFloat.infinity, maxX = -CGFloat.infinity, maxY = -CGFloat.infinity
            for p in points {
                minX = min(minX, p.x); minY = min(minY, p.y); maxX = max(maxX, p.x); maxY = max(maxY, p.y)
            }
            let half = lineWidth / 2
            return CGRect(x: minX - half, y: minY - half, width: maxX - minX + lineWidth, height: maxY - minY + lineWidth)
        case .arrow:
            return rect.insetBy(dx: -arrowHeadLength * 0.6, dy: -arrowHeadLength * 0.6)
        default:
            return rect.insetBy(dx: -lineWidth / 2, dy: -lineWidth / 2)
        }
    }

    /// Generous bounds including shadows, used for invalidation and culling.
    var bounds: CGRect { frame.insetBy(dx: -(width + 10), dy: -(width + 10)) }

    mutating func translate(by d: CGVector) {
        points = points.map { CGPoint(x: $0.x + d.dx, y: $0.y + d.dy) }
    }

    // MARK: Geometry

    var path: CGPath {
        switch tool {
        case .pen, .highlighter:
            return Self.smoothPath(points)
        case .line, .arrow:
            let p = CGMutablePath()
            p.move(to: p1)
            p.addLine(to: p2)
            return p
        case .rectangle:
            let r = rect
            let radius = min(2 + width * 0.5, r.width / 2, r.height / 2)
            return CGPath(roundedRect: r, cornerWidth: radius, cornerHeight: radius, transform: nil)
        case .ellipse:
            return CGPath(ellipseIn: rect, transform: nil)
        default:
            return CGPath(rect: rect, transform: nil)
        }
    }

    /// A tapered arrow: thin at the tail, full width at the neck, with a solid head.
    var arrowPath: CGPath {
        let dx = p2.x - p1.x, dy = p2.y - p1.y
        let len = max(hypot(dx, dy), 0.001)
        let ux = dx / len, uy = dy / len
        let nx = -uy, ny = ux
        let head = min(arrowHeadLength, len)
        let headHalf = head * 0.55
        let neckHalf = max(width * 0.55, 0.75)
        let tailHalf = max(width * 0.2, 0.5)
        let base = CGPoint(x: p2.x - ux * head, y: p2.y - uy * head)
        func off(_ p: CGPoint, _ k: CGFloat) -> CGPoint { CGPoint(x: p.x + nx * k, y: p.y + ny * k) }
        let path = CGMutablePath()
        path.move(to: off(p1, tailHalf))
        path.addLine(to: off(base, neckHalf))
        path.addLine(to: off(base, headHalf))
        path.addLine(to: p2)
        path.addLine(to: off(base, -headHalf))
        path.addLine(to: off(base, -neckHalf))
        path.addLine(to: off(p1, -tailHalf))
        path.closeSubpath()
        return path
    }

    func contains(_ p: CGPoint) -> Bool {
        switch tool {
        case .select:
            return false
        case .text:
            return textRect.insetBy(dx: -4, dy: -4).contains(p)
        case .pixelate:
            return rect.contains(p)
        case .counter:
            return hypot(p.x - p1.x, p.y - p1.y) <= counterRadius + 2
        case .arrow:
            if arrowPath.contains(p) { return true }
            fallthrough
        default:
            if tool.isShape && filled { return path.contains(p) }
            let hitWidth = max(lineWidth, 6) + 8
            return path.copy(strokingWithWidth: hitWidth, lineCap: .round, lineJoin: .round, miterLimit: 10).contains(p)
        }
    }

    static func smoothPath(_ pts: [CGPoint]) -> CGPath {
        let path = CGMutablePath()
        guard let first = pts.first else { return path }
        path.move(to: first)
        if pts.count == 1 {
            path.addLine(to: first) // round cap renders a dot
            return path
        }
        if pts.count == 2 {
            path.addLine(to: pts[1])
            return path
        }
        for i in 1..<(pts.count - 1) {
            let mid = CGPoint(x: (pts[i].x + pts[i + 1].x) / 2, y: (pts[i].y + pts[i + 1].y) / 2)
            path.addQuadCurve(to: mid, control: pts[i])
        }
        path.addLine(to: pts[pts.count - 1])
        return path
    }
}

/// Draws annotations into any CGContext — the live canvas and the exported bitmap share this code,
/// so what you see is exactly what you get.
@MainActor
final class AnnotationRenderer {
    private let image: CGImage
    private let scale: CGFloat
    private let canvasSize: CGSize
    private var pixelCache: [UUID: (rect: CGRect, block: CGFloat, image: CGImage)] = [:]

    init(image: CGImage, scale: CGFloat, canvasSize: CGSize) {
        self.image = image
        self.scale = scale
        self.canvasSize = canvasSize
    }

    private static let shadowColor = NSColor.black.withAlphaComponent(0.28).cgColor

    func draw(_ a: Annotation, in ctx: CGContext) {
        ctx.saveGState()
        defer { ctx.restoreGState() }
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)
        let color = a.color.cgColor

        switch a.tool {
        case .select:
            break

        case .pen, .line:
            ctx.setShadow(offset: CGSize(width: 0, height: -1), blur: 3, color: Self.shadowColor)
            ctx.addPath(a.path)
            ctx.setStrokeColor(color)
            ctx.setLineWidth(a.lineWidth)
            ctx.strokePath()

        case .highlighter:
            ctx.addPath(a.path)
            ctx.setStrokeColor(a.color.withAlphaComponent(0.38).cgColor)
            ctx.setLineWidth(a.lineWidth)
            ctx.setLineCap(.square)
            ctx.strokePath()

        case .arrow:
            ctx.setShadow(offset: CGSize(width: 0, height: -1), blur: 3, color: Self.shadowColor)
            ctx.addPath(a.arrowPath)
            ctx.setFillColor(color)
            ctx.setStrokeColor(color)
            ctx.setLineWidth(1)
            ctx.drawPath(using: .fillStroke)

        case .rectangle, .ellipse:
            ctx.setShadow(offset: CGSize(width: 0, height: -1), blur: 3, color: Self.shadowColor)
            ctx.addPath(a.path)
            if a.filled {
                ctx.setFillColor(color)
                ctx.fillPath()
            } else {
                ctx.setStrokeColor(color)
                ctx.setLineWidth(a.lineWidth)
                ctx.strokePath()
            }

        case .text:
            ctx.setShadow(offset: CGSize(width: 0, height: -1), blur: 2.5, color: Self.shadowColor)
            (a.text as NSString).draw(with: a.textRect, options: [.usesLineFragmentOrigin], attributes: a.textAttributes)

        case .counter:
            let r = a.counterRadius
            let circle = CGRect(x: a.p1.x - r, y: a.p1.y - r, width: r * 2, height: r * 2)
            ctx.saveGState()
            ctx.setShadow(offset: CGSize(width: 0, height: -1), blur: 4, color: Self.shadowColor)
            ctx.setFillColor(color)
            ctx.fillEllipse(in: circle)
            ctx.restoreGState()
            ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.9).cgColor)
            ctx.setLineWidth(max(1.5, r * 0.1))
            ctx.strokeEllipse(in: circle.insetBy(dx: 0.75, dy: 0.75))
            var font = NSFont.systemFont(ofSize: r * 1.05, weight: .bold)
            if let d = font.fontDescriptor.withDesign(.rounded), let rounded = NSFont(descriptor: d, size: r * 1.05) {
                font = rounded
            }
            let attrs: [NSAttributedString.Key: Any] = [
                .font: font,
                .foregroundColor: a.color.luminance > 0.7 ? NSColor.black : NSColor.white,
            ]
            let s = "\(a.number)" as NSString
            let size = s.size(withAttributes: attrs)
            s.draw(at: CGPoint(x: a.p1.x - size.width / 2, y: a.p1.y - size.height / 2), withAttributes: attrs)

        case .pixelate:
            if let (img, r) = pixelated(a) {
                ctx.interpolationQuality = .none
                ctx.draw(img, in: r)
            }
        }
    }

    private func pixelated(_ a: Annotation) -> (CGImage, CGRect)? {
        let r = a.rect.intersection(CGRect(origin: .zero, size: canvasSize))
        guard !r.isNull, r.width >= 1, r.height >= 1 else { return nil }
        let block = max(4, a.width * 2)
        if let c = pixelCache[a.id], c.rect == r, c.block == block { return (c.image, r) }

        let crop = CGRect(x: r.minX * scale, y: (canvasSize.height - r.maxY) * scale,
                          width: r.width * scale, height: r.height * scale).integral
        guard let src = image.cropping(to: crop) else { return nil }
        let w = max(1, Int((r.width / block).rounded(.up)))
        let h = max(1, Int((r.height / block).rounded(.up)))
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.interpolationQuality = .high
        ctx.draw(src, in: CGRect(x: 0, y: 0, width: w, height: h))
        guard let small = ctx.makeImage() else { return nil }
        pixelCache[a.id] = (r, block, small)
        return (small, r)
    }
}
