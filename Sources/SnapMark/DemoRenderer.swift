#if DEBUG
import AppKit
import CoreImage

/// Renders the README screenshots offscreen from SnapMark's real views over a made-up desktop,
/// so no personal screen content ever ends up in the docs. Debug builds only:
///
///     SNAPMARK_RENDER_DEMO=docs swift run
///
/// The one approximation: the toolbar's system glass blur can't be captured offscreen,
/// so it is imitated by blurring and tinting the pixels behind it.
@MainActor
enum DemoRenderer {
    private static let size = CGSize(width: 1440, height: 900)
    private static let scale: CGFloat = 2
    private static let layout = DemoLayout()

    enum Scene: String, CaseIterable { case annotate, snap }

    static func runIfRequested() -> Bool {
        guard let path = ProcessInfo.processInfo.environment["SNAPMARK_RENDER_DEMO"] else { return false }
        let dir = URL(fileURLWithPath: path, isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        for scene in Scene.allCases {
            for dark in [false, true] {
                let url = dir.appendingPathComponent("screenshot-\(scene.rawValue)-\(dark ? "dark" : "light").png")
                if let image = render(scene, dark: dark), let data = Output.encode(image, scale: scale) {
                    try? data.write(to: url)
                    print("wrote \(url.path)")
                }
            }
        }
        return true
    }

    // MARK: Scene composition

    private static func render(_ scene: Scene, dark: Bool) -> CGImage? {
        let appearance = NSAppearance(named: dark ? .darkAqua : .aqua)!
        NSApp.appearance = appearance
        guard let desktop = makeDesktop(dark: dark) else { return nil }
        let frame = CGRect(origin: .zero, size: size)
        let capture = DisplayCapture(screen: NSScreen.main ?? NSScreen.screens[0], image: desktop, scale: scale)
        let editor = EditorView(frame: frame, capture: capture, windowRects: [layout.main, layout.notes],
                                session: CaptureSession())
        let window = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.appearance = appearance
        window.contentView = editor

        switch scene {
        case .annotate:
            editor.configureDemo(selection: layout.main.insetBy(dx: -28, dy: -28), annotations: demoAnnotations(),
                                 tool: .arrow, color: red, width: 4, mouse: nil, hover: nil)
        case .snap:
            editor.configureDemo(selection: nil, annotations: [], tool: .select, color: red, width: 4,
                                 mouse: CGPoint(x: layout.notes.minX + 27, y: layout.notes.maxY - 106),
                                 hover: layout.notes)
        }
        editor.layoutSubtreeIfNeeded()

        let w = Int(size.width * scale), h = Int(size.height * scale)
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        else { return nil }
        ctx.scaleBy(x: scale, y: scale)

        // 1. Frozen screen  2. dimming  3. canvas (annotations, chrome, loupe)
        ctx.draw(desktop, in: frame)
        let dim = CGMutablePath()
        dim.addRect(frame)
        if let hole = editor.demoHole { dim.addRect(hole) }
        ctx.addPath(dim)
        ctx.setFillColor(NSColor.black.withAlphaComponent(0.42).cgColor)
        ctx.fillPath(using: .evenOdd)

        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
        appearance.performAsCurrentDrawingAppearance { editor.demoDrawCanvas() }
        NSGraphicsContext.restoreGraphicsState()

        // 4. Toolbar: imitated glass, then the real controls on top.
        if let toolbar = editor.demoToolbar, let backdrop = ctx.makeImage() {
            for bar in toolbar.demoBars {
                let r = toolbar.convert(bar.frame, to: editor)
                drawGlass(in: r, backdrop: backdrop, ctx: ctx, dark: dark)
                if let controls = snapshot(bar.content, appearance: appearance) {
                    ctx.draw(controls, in: r)
                }
            }
        }
        return ctx.makeImage()
    }

    private static func snapshot(_ view: NSView, appearance: NSAppearance) -> CGImage? {
        let s = view.bounds.size
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(s.width * scale), pixelsHigh: Int(s.height * scale),
                                         bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                         colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return nil }
        rep.size = s
        appearance.performAsCurrentDrawingAppearance { view.cacheDisplay(in: view.bounds, to: rep) }
        return rep.cgImage
    }

    private static func drawGlass(in r: CGRect, backdrop: CGImage, ctx: CGContext, dark: Bool) {
        let radius = r.height / 2
        let path = CGPath(roundedRect: r, cornerWidth: radius, cornerHeight: radius, transform: nil)

        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: -5), blur: 22, color: NSColor.black.withAlphaComponent(0.32).cgColor)
        ctx.addPath(path)
        ctx.setFillColor(NSColor.black.withAlphaComponent(0.2).cgColor)
        ctx.fillPath()
        ctx.restoreGState()

        let px = CGRect(x: r.minX * scale, y: r.minY * scale, width: r.width * scale, height: r.height * scale)
        let blurred = CIImage(cgImage: backdrop)
            .clampedToExtent()
            .applyingGaussianBlur(sigma: 16 * scale)
            .applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: 1.5])
            .cropped(to: px)
        let ci = CIContext(options: [.workingColorSpace: CGColorSpace(name: CGColorSpace.sRGB)!])

        ctx.saveGState()
        ctx.addPath(path)
        ctx.clip()
        if let img = ci.createCGImage(blurred, from: px) { ctx.draw(img, in: r) }
        ctx.setFillColor(dark ? NSColor(white: 0.12, alpha: 0.6).cgColor : NSColor(white: 1, alpha: 0.62).cgColor)
        ctx.fill(r)
        let sheen = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB)!, colors: [
            NSColor.white.withAlphaComponent(dark ? 0.1 : 0.4).cgColor, NSColor.white.withAlphaComponent(0).cgColor,
        ] as CFArray, locations: [0, 1])!
        ctx.drawLinearGradient(sheen, start: CGPoint(x: 0, y: r.maxY), end: CGPoint(x: 0, y: r.midY), options: [])
        ctx.restoreGState()

        ctx.addPath(CGPath(roundedRect: r.insetBy(dx: 0.5, dy: 0.5), cornerWidth: radius - 0.5, cornerHeight: radius - 0.5, transform: nil))
        ctx.setStrokeColor(NSColor.white.withAlphaComponent(dark ? 0.16 : 0.7).cgColor)
        ctx.setLineWidth(1)
        ctx.strokePath()
    }

    // MARK: Annotations

    private static let red = NSColor(hex: "FF3B30")!

    private static func demoAnnotations() -> [Annotation] {
        let l = layout
        var list: [Annotation] = []

        // Squiggle under the heading
        let underlineY = l.headingTop - 40
        let wave = stride(from: CGFloat(0), through: 230, by: 6).map {
            CGPoint(x: l.contentX + $0, y: underlineY + sin($0 / 14) * 3)
        }
        list.append(Annotation(tool: .pen, color: NSColor(hex: "AF52DE")!, width: 3, points: wave))

        // Box the chart
        list.append(Annotation(tool: .rectangle, color: red, width: 4,
                               points: [CGPoint(x: l.chart.minX - 8, y: l.chart.minY - 8),
                                        CGPoint(x: l.chart.maxX + 8, y: l.chart.maxY + 8)]))

        // Redact the email address
        let email = l.emailRect
        list.append(Annotation(tool: .pixelate, color: red, width: 2,
                               points: [CGPoint(x: email.minX - 3, y: email.minY - 3), CGPoint(x: email.maxX + 3, y: email.maxY + 3)]))

        // Highlight a task
        let row = l.rows[1]
        list.append(Annotation(tool: .highlighter, color: NSColor(hex: "FFCC00")!, width: 4,
                               points: stride(from: CGFloat(0), through: 190, by: 10).map {
                                   CGPoint(x: row.minX + 28 + $0, y: row.midY - 1)
                               }))

        // Number the steps
        for (i, r) in l.rows.prefix(3).enumerated() {
            var c = Annotation(tool: .counter, color: NSColor(hex: "0A84FF")!, width: 3,
                               points: [CGPoint(x: r.maxX - 18, y: r.midY)])
            c.number = i + 1
            list.append(c)
        }

        // Callout + arrow to the button
        var text = Annotation(tool: .text, color: red, width: 4, points: [CGPoint(x: l.contentX + 30, y: l.deploy.maxY + 10)])
        text.text = "Ready to ship!"
        list.append(text)
        let tail = CGPoint(x: text.textRect.maxX + 14, y: text.textRect.midY)
        list.append(Annotation(tool: .arrow, color: red, width: 4,
                               points: [tail, CGPoint(x: l.deploy.minX - 8, y: l.deploy.midY + 2)]))
        return list
    }

    // MARK: Made-up desktop

    private static func makeDesktop(dark: Bool) -> CGImage? {
        let w = Int(size.width * scale), h = Int(size.height * scale)
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        else { return nil }
        ctx.scaleBy(x: scale, y: scale)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
        NSAppearance(named: dark ? .darkAqua : .aqua)!.performAsCurrentDrawingAppearance {
            drawWallpaper(ctx, dark: dark)
            drawMenuBar(dark: dark)
            drawNotesWindow(ctx, dark: dark)
            drawMainWindow(ctx, dark: dark)
        }
        NSGraphicsContext.restoreGraphicsState()
        return ctx.makeImage()
    }

    private static func color(_ hex: String, _ alpha: CGFloat = 1) -> NSColor { NSColor(hex: hex)!.withAlphaComponent(alpha) }

    private static func drawWallpaper(_ ctx: CGContext, dark: Bool) {
        let colors = dark ? ["0F1230", "2A1550", "5A1E3E"] : ["3A3FD8", "8B3FD9", "F0648A"]
        let g = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB)!,
                           colors: colors.map { color($0).cgColor } as CFArray, locations: [0, 0.55, 1])!
        ctx.drawLinearGradient(g, start: CGPoint(x: 0, y: size.height), end: CGPoint(x: size.width, y: 0), options: [])
        for (c, r, a) in [(CGPoint(x: 1180, y: 760), CGFloat(420), CGFloat(0.18)), (CGPoint(x: 160, y: 120), 360, 0.14)] {
            let blob = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  colors: [NSColor.white.withAlphaComponent(a).cgColor, NSColor.white.withAlphaComponent(0).cgColor] as CFArray,
                                  locations: [0, 1])!
            ctx.drawRadialGradient(blob, startCenter: c, startRadius: 0, endCenter: c, endRadius: r, options: [])
        }
    }

    private static func drawMenuBar(dark: Bool) {
        let bar = CGRect(x: 0, y: size.height - 26, width: size.width, height: 26)
        (dark ? NSColor(white: 0, alpha: 0.35) : NSColor(white: 1, alpha: 0.3)).setFill()
        bar.fill()
        let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 13, weight: .medium), .foregroundColor: NSColor.white]
        var x: CGFloat = 18
        for (i, item) in ["Launch Plan", "File", "Edit", "View", "Window", "Help"].enumerated() {
            let a = i == 0 ? attrs.merging([.font: NSFont.systemFont(ofSize: 13, weight: .bold)]) { $1 } : attrs
            (item as NSString).draw(at: CGPoint(x: x, y: bar.minY + 5), withAttributes: a)
            x += (item as NSString).size(withAttributes: a).width + 20
        }
        let clock = "Fri 9:41" as NSString
        clock.draw(at: CGPoint(x: size.width - 18 - clock.size(withAttributes: attrs).width, y: bar.minY + 5), withAttributes: attrs)
    }

    private static func windowChrome(_ ctx: CGContext, _ r: CGRect, title: String, dark: Bool, titlebar: CGFloat) {
        let path = CGPath(roundedRect: r, cornerWidth: 12, cornerHeight: 12, transform: nil)
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: -14), blur: 40, color: NSColor.black.withAlphaComponent(0.4).cgColor)
        ctx.addPath(path)
        ctx.setFillColor((dark ? color("1E1E21") : NSColor.white).cgColor)
        ctx.fillPath()
        ctx.restoreGState()

        ctx.saveGState()
        ctx.addPath(path)
        ctx.clip()
        ctx.setFillColor((dark ? color("2A2A2E") : color("F4F4F7")).cgColor)
        ctx.fill(CGRect(x: r.minX, y: r.maxY - titlebar, width: r.width, height: titlebar))
        ctx.restoreGState()

        for (i, hex) in ["FF5F57", "FEBC2E", "28C840"].enumerated() {
            ctx.setFillColor(color(hex).cgColor)
            ctx.fillEllipse(in: CGRect(x: r.minX + 18 + CGFloat(i) * 20, y: r.maxY - titlebar / 2 - 6, width: 12, height: 12))
        }
        let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 13, weight: .semibold),
                                                    .foregroundColor: NSColor.secondaryLabelColor]
        let t = title as NSString
        let ts = t.size(withAttributes: attrs)
        t.draw(at: CGPoint(x: r.midX - ts.width / 2, y: r.maxY - titlebar / 2 - ts.height / 2), withAttributes: attrs)

        ctx.addPath(CGPath(roundedRect: r.insetBy(dx: 0.5, dy: 0.5), cornerWidth: 11.5, cornerHeight: 11.5, transform: nil))
        ctx.setStrokeColor((dark ? NSColor(white: 1, alpha: 0.12) : NSColor(white: 0, alpha: 0.12)).cgColor)
        ctx.setLineWidth(1)
        ctx.strokePath()
    }

    private static func drawMainWindow(_ ctx: CGContext, dark: Bool) {
        let l = layout
        windowChrome(ctx, l.main, title: "Launch Plan", dark: dark, titlebar: l.titlebar)

        // Sidebar
        ctx.saveGState()
        ctx.addPath(CGPath(roundedRect: l.main, cornerWidth: 12, cornerHeight: 12, transform: nil))
        ctx.clip()
        ctx.setFillColor((dark ? color("232326") : color("F2F2F5")).cgColor)
        ctx.fill(l.sidebar)
        ctx.restoreGState()
        let items = [("square.grid.2x2", "Overview"), ("map", "Roadmap"), ("chart.bar", "Metrics"),
                     ("person.2", "Team"), ("gearshape", "Settings")]
        for (i, item) in items.enumerated() {
            let row = CGRect(x: l.sidebar.minX + 10, y: l.sidebar.maxY - 44 - CGFloat(i) * 34, width: l.sidebar.width - 20, height: 28)
            let selected = i == 0
            if selected {
                NSColor.controlAccentColor.withAlphaComponent(dark ? 0.35 : 0.16).setFill()
                NSBezierPath(roundedRect: row, xRadius: 7, yRadius: 7).fill()
            }
            let tint = selected ? NSColor.controlAccentColor : NSColor.secondaryLabelColor
            if let icon = NSImage(systemSymbolName: item.0, accessibilityDescription: nil)?
                .withSymbolConfiguration(.init(pointSize: 13, weight: .medium).applying(.init(hierarchicalColor: tint))) {
                icon.draw(in: CGRect(x: row.minX + 10, y: row.midY - 8, width: 16, height: 16))
            }
            (item.1 as NSString).draw(at: CGPoint(x: row.minX + 34, y: row.minY + 6), withAttributes: [
                .font: NSFont.systemFont(ofSize: 13, weight: selected ? .semibold : .regular),
                .foregroundColor: selected ? NSColor.labelColor : NSColor.secondaryLabelColor,
            ])
        }

        // Heading + subtitle
        ("Q4 Launch Plan" as NSString).draw(at: CGPoint(x: l.contentX, y: l.headingTop - 34), withAttributes: [
            .font: NSFont.systemFont(ofSize: 28, weight: .bold), .foregroundColor: NSColor.labelColor,
        ])
        let sub: [NSAttributedString.Key: Any] = [.font: l.subtitleFont, .foregroundColor: NSColor.secondaryLabelColor]
        ("Owner: " as NSString).draw(at: CGPoint(x: l.contentX, y: l.subtitleY), withAttributes: sub)
        (l.email as NSString).draw(at: CGPoint(x: l.emailRect.minX, y: l.subtitleY), withAttributes: sub)
        ("·  Updated today" as NSString).draw(at: CGPoint(x: l.emailRect.maxX + 8, y: l.subtitleY), withAttributes: sub)

        // Chart card
        let card = l.chart
        (dark ? color("29292D") : color("F7F8FA")).setFill()
        NSBezierPath(roundedRect: card, xRadius: 12, yRadius: 12).fill()
        ("Weekly active users" as NSString).draw(at: CGPoint(x: card.minX + 18, y: card.maxY - 30), withAttributes: [
            .font: NSFont.systemFont(ofSize: 13, weight: .semibold), .foregroundColor: NSColor.secondaryLabelColor,
        ])
        ("48.2k" as NSString).draw(at: CGPoint(x: card.minX + 18, y: card.maxY - 62), withAttributes: [
            .font: NSFont.systemFont(ofSize: 24, weight: .bold), .foregroundColor: NSColor.labelColor,
        ])
        ("▲ 18%" as NSString).draw(at: CGPoint(x: card.minX + 98, y: card.maxY - 56), withAttributes: [
            .font: NSFont.systemFont(ofSize: 13, weight: .semibold), .foregroundColor: color("34C759"),
        ])
        let values: [CGFloat] = [0.38, 0.5, 0.46, 0.64, 0.78, 0.96]
        let months = ["Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]
        let plot = CGRect(x: card.minX + 210, y: card.minY + 30, width: card.width - 230, height: card.height - 50)
        let slot = plot.width / CGFloat(values.count)
        for (i, v) in values.enumerated() {
            let bar = CGRect(x: plot.minX + CGFloat(i) * slot + slot * 0.22, y: plot.minY, width: slot * 0.56, height: plot.height * v)
            (i == values.count - 1 ? color("0A84FF") : color("0A84FF", 0.45)).setFill()
            NSBezierPath(roundedRect: bar, xRadius: 5, yRadius: 5).fill()
            let label = months[i] as NSString
            let la: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 11), .foregroundColor: NSColor.tertiaryLabelColor]
            label.draw(at: CGPoint(x: bar.midX - label.size(withAttributes: la).width / 2, y: plot.minY - 18), withAttributes: la)
        }

        // Tasks
        let tasks = [("Finalize onboarding copy", true), ("QA on macOS 14, 15 and 26", true),
                     ("Prepare the press kit", false), ("Publish the release notes", false)]
        for (i, task) in tasks.enumerated() {
            let r = l.rows[i]
            let box = CGRect(x: r.minX, y: r.midY - 9, width: 18, height: 18)
            if task.1 {
                color("34C759").setFill()
                NSBezierPath(ovalIn: box).fill()
                let check = NSBezierPath()
                check.move(to: CGPoint(x: box.minX + 5, y: box.midY))
                check.line(to: CGPoint(x: box.minX + 8, y: box.minY + 5.5))
                check.line(to: CGPoint(x: box.maxX - 4.5, y: box.maxY - 5))
                check.lineWidth = 2
                check.lineCapStyle = .round
                check.lineJoinStyle = .round
                NSColor.white.setStroke()
                check.stroke()
            } else {
                NSColor.tertiaryLabelColor.setStroke()
                let ring = NSBezierPath(ovalIn: box.insetBy(dx: 0.75, dy: 0.75))
                ring.lineWidth = 1.5
                ring.stroke()
            }
            (task.0 as NSString).draw(at: CGPoint(x: r.minX + 28, y: r.midY - 9), withAttributes: [
                .font: NSFont.systemFont(ofSize: 14), .foregroundColor: NSColor.labelColor,
            ])
            if i < tasks.count - 1 {
                NSColor.separatorColor.setFill()
                CGRect(x: r.minX + 28, y: r.minY - 4, width: r.width - 28, height: 1).fill()
            }
        }

        // Button
        NSColor.controlAccentColor.setFill()
        NSBezierPath(roundedRect: l.deploy, xRadius: 9, yRadius: 9).fill()
        let b = "Deploy" as NSString
        let ba: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 14, weight: .semibold), .foregroundColor: NSColor.white]
        let bs = b.size(withAttributes: ba)
        b.draw(at: CGPoint(x: l.deploy.midX - bs.width / 2, y: l.deploy.midY - bs.height / 2), withAttributes: ba)
    }

    private static func drawNotesWindow(_ ctx: CGContext, dark: Bool) {
        let r = layout.notes
        windowChrome(ctx, r, title: "Notes", dark: dark, titlebar: 40)
        ("Release checklist" as NSString).draw(at: CGPoint(x: r.minX + 22, y: r.maxY - 78), withAttributes: [
            .font: NSFont.systemFont(ofSize: 17, weight: .bold), .foregroundColor: NSColor.labelColor,
        ])
        let widths: [CGFloat] = [0.82, 0.64, 0.74, 0.5, 0.7, 0.58, 0.78, 0.45]
        for (i, wv) in widths.enumerated() {
            let y = r.maxY - 112 - CGFloat(i) * 28
            NSColor.tertiaryLabelColor.setFill()
            NSBezierPath(ovalIn: CGRect(x: r.minX + 24, y: y + 3, width: 6, height: 6)).fill()
            NSColor.quaternaryLabelColor.setFill()
            NSBezierPath(roundedRect: CGRect(x: r.minX + 40, y: y, width: (r.width - 64) * wv, height: 11), xRadius: 5.5, yRadius: 5.5).fill()
        }
    }
}

/// Geometry of the made-up desktop, in points (origin bottom-left).
private struct DemoLayout {
    let main = CGRect(x: 200, y: 198, width: 840, height: 604)
    let notes = CGRect(x: 1090, y: 300, width: 290, height: 380)
    let titlebar: CGFloat = 52
    let email = "jane@example.com"
    let subtitleFont = NSFont.systemFont(ofSize: 13)

    var sidebar: CGRect { CGRect(x: main.minX, y: main.minY, width: 180, height: main.height - titlebar) }
    var contentX: CGFloat { main.minX + 204 }
    var contentWidth: CGFloat { main.maxX - 24 - contentX }
    var headingTop: CGFloat { main.maxY - titlebar - 22 }
    var subtitleY: CGFloat { headingTop - 66 }
    var emailRect: CGRect {
        let attrs: [NSAttributedString.Key: Any] = [.font: subtitleFont]
        let x = contentX + ("Owner: " as NSString).size(withAttributes: attrs).width
        let s = (email as NSString).size(withAttributes: attrs)
        return CGRect(x: x, y: subtitleY, width: ceil(s.width), height: ceil(s.height))
    }
    var chart: CGRect { CGRect(x: contentX, y: 432, width: contentWidth, height: 182) }
    var rows: [CGRect] { (0..<4).map { CGRect(x: contentX, y: 378 - CGFloat($0) * 38, width: contentWidth, height: 30) } }
    var deploy: CGRect { CGRect(x: main.maxX - 24 - 116, y: main.minY + 22, width: 116, height: 38) }
}
#endif
