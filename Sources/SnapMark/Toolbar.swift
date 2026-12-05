import AppKit

enum ToolbarAction { case undo, redo, ocr, pin, save, copy, print, close }

/// Wraps content in Liquid Glass on macOS 26+, or a vibrant material on older systems.
@MainActor
func makeGlassContainer(content: NSView, cornerRadius: CGFloat, behindWindow: Bool = false) -> NSView {
    let frame = CGRect(origin: .zero, size: content.frame.size)
    content.frame = frame
    content.autoresizingMask = [.width, .height]
    #if compiler(>=6.2) // NSGlassEffectView ships in the macOS 26 SDK
    if #available(macOS 26.0, *) {
        let glass = NSGlassEffectView(frame: frame)
        glass.cornerRadius = cornerRadius
        glass.contentView = content
        return glass
    }
    #endif
    let host = NSView(frame: frame)
    host.wantsLayer = true
    host.layer?.shadowColor = NSColor.black.cgColor
    host.layer?.shadowOpacity = 0.28
    host.layer?.shadowRadius = 12
    host.layer?.shadowOffset = CGSize(width: 0, height: -3)
    let fx = NSVisualEffectView(frame: frame)
    fx.material = .popover
    fx.blendingMode = behindWindow ? .behindWindow : .withinWindow
    fx.state = .active
    fx.wantsLayer = true
    fx.layer?.cornerRadius = cornerRadius
    fx.layer?.cornerCurve = .continuous
    fx.layer?.masksToBounds = true
    fx.layer?.borderWidth = 0.5
    fx.layer?.borderColor = NSColor.white.withAlphaComponent(0.18).cgColor
    fx.autoresizingMask = [.width, .height]
    fx.addSubview(content)
    host.addSubview(fx)
    return host
}

// MARK: - Controls

@MainActor
class HoverControl: NSView {
    var onPress: (() -> Void)?
    var isOn = false { didSet { if oldValue != isOn { stateChanged() } } }
    var isEnabled = true { didSet { if oldValue != isEnabled { stateChanged() } } }
    fileprivate var hovering = false { didSet { needsDisplay = true } }
    fileprivate var pressed = false { didSet { needsDisplay = true } }

    init(size: CGSize) {
        super.init(frame: CGRect(origin: .zero, size: size))
        translatesAutoresizingMaskIntoConstraints = false
        widthAnchor.constraint(equalToConstant: size.width).isActive = true
        heightAnchor.constraint(equalToConstant: size.height).isActive = true
    }
    required init?(coder: NSCoder) { fatalError() }

    func stateChanged() { needsDisplay = true }

    override func hitTest(_ point: NSPoint) -> NSView? {
        frame.contains(point) ? self : nil
    }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                       owner: self, userInfo: nil))
    }
    override func mouseEntered(with event: NSEvent) { hovering = true; NSCursor.arrow.set() }
    override func mouseExited(with event: NSEvent) { hovering = false }
    override func mouseDown(with event: NSEvent) { pressed = true }
    override func mouseDragged(with event: NSEvent) {
        pressed = bounds.contains(convert(event.locationInWindow, from: nil))
    }
    override func mouseUp(with event: NSEvent) {
        let inside = bounds.contains(convert(event.locationInWindow, from: nil))
        pressed = false
        if inside && isEnabled { onPress?() }
    }

    func drawBackground() {
        let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 1, dy: 1), xRadius: 8, yRadius: 8)
        if isOn {
            NSColor.controlAccentColor.setFill()
            path.fill()
        } else if isEnabled && (pressed || hovering) {
            NSColor.labelColor.withAlphaComponent(pressed ? 0.16 : 0.09).setFill()
            path.fill()
        }
    }
}

@MainActor
final class IconButton: HoverControl {
    private let imageView = NSImageView()

    init(symbol: String, tooltip: String, size: CGFloat = 30, onPress: (() -> Void)? = nil) {
        super.init(size: CGSize(width: size, height: size))
        self.onPress = onPress
        let config = NSImage.SymbolConfiguration(pointSize: 14, weight: .medium)
        imageView.image = NSImage(systemSymbolName: symbol, accessibilityDescription: tooltip)?.withSymbolConfiguration(config)
        imageView.imageScaling = .scaleNone
        imageView.frame = bounds
        imageView.autoresizingMask = [.width, .height]
        addSubview(imageView)
        toolTip = tooltip
        stateChanged()
    }
    required init?(coder: NSCoder) { fatalError() }

    override func stateChanged() {
        imageView.contentTintColor = isOn ? .white : (isEnabled ? .labelColor : .tertiaryLabelColor)
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) { drawBackground() }
}

@MainActor
final class SwatchButton: HoverControl {
    let color: NSColor?          // nil = custom colour (opens the colour panel)
    var customColor: NSColor? { didSet { needsDisplay = true } }

    init(color: NSColor?, tooltip: String) {
        self.color = color
        super.init(size: CGSize(width: 26, height: 30))
        toolTip = tooltip
    }
    required init?(coder: NSCoder) { fatalError() }

    override func draw(_ dirtyRect: NSRect) {
        let d: CGFloat = 16
        let r = CGRect(x: (bounds.width - d) / 2, y: (bounds.height - d) / 2, width: d, height: d)
        if let fill = color ?? customColor {
            fill.setFill()
            NSBezierPath(ovalIn: r).fill()
        } else {
            // Colour wheel
            let segments = 12
            let center = CGPoint(x: r.midX, y: r.midY)
            for i in 0..<segments {
                let p = NSBezierPath()
                p.move(to: center)
                p.appendArc(withCenter: center, radius: d / 2,
                            startAngle: CGFloat(i) * 360 / CGFloat(segments),
                            endAngle: CGFloat(i + 1) * 360 / CGFloat(segments) + 1)
                p.close()
                NSColor(hue: CGFloat(i) / CGFloat(segments), saturation: 0.85, brightness: 1, alpha: 1).setFill()
                p.fill()
            }
        }
        NSColor.labelColor.withAlphaComponent(0.25).setStroke()
        let edge = NSBezierPath(ovalIn: r.insetBy(dx: 0.25, dy: 0.25))
        edge.lineWidth = 0.5
        edge.stroke()

        if isOn || hovering {
            let ring = NSBezierPath(ovalIn: r.insetBy(dx: -3, dy: -3))
            ring.lineWidth = 2
            (isOn ? NSColor.labelColor : NSColor.labelColor.withAlphaComponent(0.3)).setStroke()
            ring.stroke()
        }
    }
}

@MainActor
final class WidthButton: HoverControl {
    let value: CGFloat

    init(value: CGFloat) {
        self.value = value
        super.init(size: CGSize(width: 28, height: 30))
        toolTip = "Stroke \(Int(value)) — scroll to fine-tune"
    }
    required init?(coder: NSCoder) { fatalError() }

    override func draw(_ dirtyRect: NSRect) {
        drawBackground()
        let d = min(value * 1.1 + 3, 14)
        let r = CGRect(x: (bounds.width - d) / 2, y: (bounds.height - d) / 2, width: d, height: d)
        (isOn ? NSColor.white : NSColor.labelColor).setFill()
        NSBezierPath(ovalIn: r).fill()
    }
}

@MainActor
final class DividerView: NSView {
    init() {
        super.init(frame: CGRect(x: 0, y: 0, width: 9, height: 20))
        translatesAutoresizingMaskIntoConstraints = false
        widthAnchor.constraint(equalToConstant: 9).isActive = true
        heightAnchor.constraint(equalToConstant: 20).isActive = true
    }
    required init?(coder: NSCoder) { fatalError() }
    override func draw(_ dirtyRect: NSRect) {
        NSColor.separatorColor.setFill()
        CGRect(x: 4, y: 0, width: 1, height: bounds.height).fill()
    }
}

// MARK: - Toolbar

@MainActor
final class ToolbarView: NSView {
    var onTool: ((Tool) -> Void)?
    var onAction: ((ToolbarAction) -> Void)?
    var onColor: ((NSColor) -> Void)?
    var onWidth: ((CGFloat) -> Void)?
    var onFill: ((Bool) -> Void)?
    /// An Open With choice from the toolbar's app menu.
    var onOpenWith: ((OutputAction) -> Void)?

    static let widthPresets: [CGFloat] = [2, 4, 8]

    private var toolButtons: [Tool: IconButton] = [:]
    private var undoButton: IconButton!
    private var redoButton: IconButton!
    private var swatches: [SwatchButton] = []
    private var customSwatch: SwatchButton!
    private var widthButtons: [WidthButton] = []
    private var widthLabel: NSTextField!
    private var fillButton: IconButton!
    private var mainBar: NSView!
    private var styleBar: NSView!
    private var styleVisible = false
    private var currentColor: NSColor = .red

    override var isFlipped: Bool { true }

    init() {
        super.init(frame: .zero)

        var main: [NSView] = []
        for tool in Tool.allCases {
            let b = IconButton(symbol: tool.symbol, tooltip: "\(tool.title)   \(tool.key.uppercased())") { [weak self] in
                self?.onTool?(tool)
            }
            toolButtons[tool] = b
            main.append(b)
        }
        main.append(DividerView())
        undoButton = IconButton(symbol: "arrow.uturn.backward", tooltip: "Undo   ⌘Z") { [weak self] in self?.onAction?(.undo) }
        redoButton = IconButton(symbol: "arrow.uturn.forward", tooltip: "Redo   ⇧⌘Z") { [weak self] in self?.onAction?(.redo) }
        main += [undoButton, redoButton, DividerView()]
        main.append(IconButton(symbol: "text.viewfinder", tooltip: "Copy Text (OCR)   ⇧⌘C") { [weak self] in self?.onAction?(.ocr) })
        main.append(IconButton(symbol: "pin", tooltip: "Pin to Screen   ⇧⌘P") { [weak self] in self?.onAction?(.pin) })
        let openWith = IconButton(symbol: "arrow.up.forward.app", tooltip: "Open With…   ⌘O opens in the default app")
        openWith.onPress = { [weak self, unowned openWith] in self?.showOpenWithMenu(from: openWith) }
        main.append(openWith)
        main.append(IconButton(symbol: "printer", tooltip: "Print   ⌘P") { [weak self] in self?.onAction?(.print) })
        main.append(IconButton(symbol: "square.and.arrow.down", tooltip: "Save   ⌘S  ·  Save As   ⇧⌘S") { [weak self] in self?.onAction?(.save) })
        main.append(IconButton(symbol: "doc.on.doc", tooltip: "Copy   ⌘C / ⏎") { [weak self] in self?.onAction?(.copy) })
        main.append(DividerView())
        main.append(IconButton(symbol: "xmark", tooltip: "Cancel   Esc") { [weak self] in self?.onAction?(.close) })

        var style: [NSView] = []
        for color in Palette.colors {
            let s = SwatchButton(color: color, tooltip: "#\(color.hexString)")
            s.onPress = { [weak self] in self?.onColor?(color) }
            swatches.append(s)
            style.append(s)
        }
        customSwatch = SwatchButton(color: nil, tooltip: "Custom Colour…")
        customSwatch.onPress = { [weak self] in self?.openColorPanel() }
        style.append(customSwatch)
        style.append(DividerView())
        for w in Self.widthPresets {
            let b = WidthButton(value: w)
            b.onPress = { [weak self] in self?.onWidth?(w) }
            widthButtons.append(b)
            style.append(b)
        }
        widthLabel = NSTextField(labelWithString: "4")
        widthLabel.font = .monospacedDigitSystemFont(ofSize: 11, weight: .medium)
        widthLabel.textColor = .secondaryLabelColor
        widthLabel.alignment = .center
        widthLabel.translatesAutoresizingMaskIntoConstraints = false
        widthLabel.widthAnchor.constraint(equalToConstant: 22).isActive = true
        style.append(widthLabel)
        style.append(DividerView())
        fillButton = IconButton(symbol: "square.fill", tooltip: "Fill Shape   F") { [weak self] in
            guard let self else { return }
            self.onFill?(!self.fillButton.isOn)
        }
        style.append(fillButton)

        (mainBar, mainContent) = Self.makeBar(main)
        (styleBar, styleContent) = Self.makeBar(style)
        addSubview(mainBar)
        addSubview(styleBar)
        relayout()
    }
    required init?(coder: NSCoder) { fatalError() }

    private var mainContent: NSView!
    private var styleContent: NSView!

    private static func makeBar(_ items: [NSView]) -> (bar: NSView, content: NSView) {
        let stack = NSStackView(views: items)
        stack.orientation = .horizontal
        stack.spacing = 2
        stack.alignment = .centerY
        stack.edgeInsets = NSEdgeInsets(top: 5, left: 7, bottom: 5, right: 7)
        stack.frame = CGRect(origin: .zero, size: stack.fittingSize)
        return (makeGlassContainer(content: stack, cornerRadius: stack.frame.height / 2), stack)
    }

    #if DEBUG
    /// Visible bars (frame in this view's coordinates) and their controls, for offscreen demo rendering.
    var demoBars: [(frame: CGRect, content: NSView)] {
        [(mainBar!, mainContent!), (styleBar!, styleContent!)]
            .filter { !$0.0.isHidden }
            .map { ($0.0.frame, $0.1) }
    }
    #endif

    private func relayout() {
        let m = mainBar.frame.size, s = styleBar.frame.size
        let width = max(m.width, styleVisible ? s.width : 0)
        mainBar.setFrameOrigin(CGPoint(x: ((width - m.width) / 2).rounded(), y: 0))
        styleBar.setFrameOrigin(CGPoint(x: ((width - s.width) / 2).rounded(), y: m.height + 6))
        styleBar.isHidden = !styleVisible
        setFrameSize(CGSize(width: width, height: styleVisible ? m.height + 6 + s.height : m.height))
    }

    func update(tool: Tool, color: NSColor, width: CGFloat, filled: Bool, fillEnabled: Bool,
                canUndo: Bool, canRedo: Bool, styleVisible: Bool) {
        for (t, b) in toolButtons { b.isOn = t == tool }
        undoButton.isEnabled = canUndo
        redoButton.isEnabled = canRedo
        currentColor = color
        let hex = color.hexString
        var matched = false
        for s in swatches {
            s.isOn = s.color?.hexString == hex
            matched = matched || s.isOn
        }
        customSwatch.isOn = !matched
        customSwatch.customColor = matched ? nil : color
        for b in widthButtons { b.isOn = b.value == width }
        widthLabel.stringValue = "\(Int(width))"
        fillButton.isEnabled = fillEnabled
        fillButton.isOn = filled && fillEnabled
        if styleVisible != self.styleVisible {
            self.styleVisible = styleVisible
            relayout()
        }
    }

    // MARK: Open With

    private func showOpenWithMenu(from button: NSView) {
        let menu = NSMenu()
        let (defaultApp, others) = Output.openWithApps()
        func item(_ app: URL, suffix: String = "") -> NSMenuItem {
            let i = ActionMenuItem(Output.appName(app) + suffix) { [weak self] in self?.onOpenWith?(.openWith(app)) }
            let icon = NSWorkspace.shared.icon(forFile: app.path)
            icon.size = CGSize(width: 16, height: 16)
            i.image = icon
            return i
        }
        if let defaultApp {
            let d = item(defaultApp, suffix: " (default)")
            d.keyEquivalent = "o"
            d.keyEquivalentModifierMask = .command
            menu.addItem(d)
            if !others.isEmpty { menu.addItem(.separator()) }
        }
        others.forEach { menu.addItem(item($0)) }
        menu.addItem(.separator())
        menu.addItem(ActionMenuItem("Other…") { [weak self] in self?.onOpenWith?(.openWithChooser) })
        // The button isn't flipped, so a negative y drops the menu just below it.
        menu.popUp(positioning: nil, at: CGPoint(x: 0, y: -4), in: button)
    }

    // MARK: Colour panel

    private func openColorPanel() {
        let panel = NSColorPanel.shared
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.screenSaver.rawValue + 1)
        panel.showsAlpha = false
        panel.color = currentColor
        panel.setTarget(self)
        panel.setAction(#selector(colorPanelChanged(_:)))
        panel.orderFront(nil)
    }

    @objc private func colorPanelChanged(_ sender: NSColorPanel) {
        onColor?(sender.color)
    }

    // Swallow clicks on the bar background so they don't reach the canvas.
    override func mouseDown(with event: NSEvent) {}
    override func mouseDragged(with event: NSEvent) {}
    override func mouseUp(with event: NSEvent) {}
    override func rightMouseDown(with event: NSEvent) {}
}
