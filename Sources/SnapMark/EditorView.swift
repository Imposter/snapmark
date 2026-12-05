import AppKit
import Carbon.HIToolbox
import QuartzCore

enum Handle: CaseIterable {
    case topLeft, top, topRight, right, bottomRight, bottom, bottomLeft, left
    var isCorner: Bool { [.topLeft, .topRight, .bottomRight, .bottomLeft].contains(self) }
}

private enum DragState {
    case none
    case creating(start: CGPoint)
    case movingSelection(origin: CGRect, start: CGPoint)
    case resizing(handle: Handle, origin: CGRect, start: CGPoint)
    case drawing(index: Int)
    case movingAnnotation(index: Int, last: CGPoint, moved: Bool)
}

/// Frozen screenshot + dimming, entirely GPU composited (never redrawn by the CPU).
final class BackdropView: NSView {
    private let dimLayer = CAShapeLayer()

    init(frame: CGRect, image: CGImage) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.contents = image
        layer?.contentsGravity = .resize
        dimLayer.frame = bounds
        dimLayer.fillRule = .evenOdd
        dimLayer.fillColor = NSColor.black.withAlphaComponent(0.42).cgColor
        layer?.addSublayer(dimLayer)
        setHole(nil)
    }
    required init?(coder: NSCoder) { fatalError() }

    override var wantsUpdateLayer: Bool { true }
    override func updateLayer() {}
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func setHole(_ rect: CGRect?) {
        let path = CGMutablePath()
        path.addRect(bounds)
        if let rect { path.addRect(rect) }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        dimLayer.path = path
        CATransaction.commit()
    }
}

/// Transparent layer that draws annotations and selection chrome.
final class CanvasView: NSView {
    var drawHandler: ((CGRect) -> Void)?
    override var isOpaque: Bool { false }
    override func draw(_ dirtyRect: NSRect) { drawHandler?(dirtyRect) }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

@MainActor
final class EditorView: NSView, NSTextViewDelegate {
    let capture: DisplayCapture
    var scale: CGFloat { capture.scale }

    private let windowRects: [CGRect]
    private weak var session: CaptureSession?
    private let renderer: AnnotationRenderer
    private let backdrop: BackdropView
    private let canvas = CanvasView()
    private let toolbar = ToolbarView()

    private(set) var selection: CGRect?
    private var hoverRect: CGRect?
    private var drag: DragState = .none
    private var annotations: [Annotation] = []
    private var undoStack: [[Annotation]] = []
    private var redoStack: [[Annotation]] = []
    private var lastCoalesceKey: String?
    private var selectedID: UUID?
    private var tool: Tool = .select
    private var color: NSColor = Settings.shared.color
    private var strokeWidth: CGFloat = Settings.shared.strokeWidth
    private var filled = false
    private var mouse = CGPoint(x: -10_000, y: -10_000)
    private var mouseInside = false
    private var textView: NSTextView?
    private var textDraft: Annotation?
    private var textDraftIsEdit = false
    private var scrollAccumulator: CGFloat = 0
    private var widthPreviewUntil = Date.distantPast

    init(frame: CGRect, capture: DisplayCapture, windowRects: [CGRect], session: CaptureSession) {
        self.capture = capture
        self.windowRects = windowRects
        self.session = session
        self.renderer = AnnotationRenderer(image: capture.image, scale: capture.scale, canvasSize: frame.size)
        self.backdrop = BackdropView(frame: CGRect(origin: .zero, size: frame.size), image: capture.image)
        super.init(frame: frame)
        wantsLayer = true
        canvas.frame = bounds
        canvas.drawHandler = { [unowned self] dirty in self.drawCanvas(dirty) }
        addSubview(backdrop)
        addSubview(canvas)
        addSubview(toolbar)
        toolbar.isHidden = true
        wireToolbar()
        updateToolbar()
    }
    required init?(coder: NSCoder) { fatalError() }

    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    // MARK: Session hooks

    var selectionInScreen: CGRect? {
        guard let sel = selection, let w = window else { return nil }
        return sel.offsetBy(dx: w.frame.minX, dy: w.frame.minY)
    }

    func primeMouse(atGlobal global: CGPoint) {
        guard let w = window else { return }
        mouse = CGPoint(x: global.x - w.frame.minX, y: global.y - w.frame.minY)
        mouseInside = bounds.contains(mouse)
        if selection == nil {
            hoverRect = windowRects.first { $0.contains(mouse) }
            backdrop.setHole(hoverRect)
        }
        canvas.needsDisplay = true
        NSCursor.crosshair.set()
    }

    func reset() {
        commitText()
        drag = .none
        hoverRect = nil
        mouseInside = false
        setSelection(nil)
        toolbar.isHidden = true
    }

    // MARK: Toolbar wiring

    private func wireToolbar() {
        toolbar.onTool = { [unowned self] t in self.setTool(t) }
        toolbar.onColor = { [unowned self] c in self.setColor(c) }
        toolbar.onWidth = { [unowned self] w in self.setWidth(w) }
        toolbar.onFill = { [unowned self] f in self.setFilled(f) }
        toolbar.onAction = { [unowned self] action in
            switch action {
            case .undo: self.undo(nil)
            case .redo: self.redo(nil)
            case .ocr: self.finish(.ocr)
            case .pin: self.finish(.pin)
            case .save:
                self.finish(NSEvent.modifierFlags.contains(.option) || NSEvent.modifierFlags.contains(.shift) ? .saveAs : .save)
            case .copy: self.finish(.copy)
            case .print: self.finish(.print)
            case .close: self.session?.cancel()
            }
        }
        toolbar.onOpenWith = { [unowned self] action in self.finish(action) }
    }

    private var selectedIndex: Int? {
        guard let id = selectedID else { return nil }
        return annotations.firstIndex { $0.id == id }
    }

    private func updateToolbar() {
        let selected = selectedIndex.map { annotations[$0] }
        let fillEnabled = tool.isShape || (selected?.tool.isShape ?? false)
        toolbar.update(tool: tool,
                       color: selected?.color ?? color,
                       width: selected?.width ?? strokeWidth,
                       filled: selected?.filled ?? filled,
                       fillEnabled: fillEnabled,
                       canUndo: !undoStack.isEmpty,
                       canRedo: !redoStack.isEmpty,
                       styleVisible: tool != .select || selected != nil)
        layoutToolbar()
    }

    private func showToolbar() {
        toolbar.isHidden = selection == nil
        layoutToolbar()
    }

    private func layoutToolbar() {
        guard let sel = selection else { return }
        let size = toolbar.frame.size
        let gap: CGFloat = 10
        var y = sel.minY - gap - size.height
        if y < 8 {
            y = sel.maxY + gap
            if y + size.height > bounds.height - 8 { y = max(sel.minY + gap, 8) }
        }
        var x = sel.midX - size.width / 2
        x = min(max(8, x), bounds.width - size.width - 8)
        toolbar.setFrameOrigin(CGPoint(x: x.rounded(), y: y.rounded()))
    }

    // MARK: Style

    private func setTool(_ t: Tool) {
        commitText()
        tool = t
        if t != .select { selectedID = nil }
        updateToolbar()
        canvas.needsDisplay = true
        updateCursor(mouse)
    }

    private func setColor(_ c: NSColor) {
        color = c
        Settings.shared.color = c
        if let tv = textView {
            tv.textColor = c
            tv.insertionPointColor = c
            textDraft?.color = c
            tv.typingAttributes = textDraft?.textAttributes ?? [:]
        }
        mutateSelected(key: nil) { $0.color = c }
        updateToolbar()
    }

    private func setWidth(_ w: CGFloat, coalesce: Bool = false) {
        let w = min(max(w.rounded(), 1), 40)
        strokeWidth = w
        Settings.shared.strokeWidth = w
        if let tv = textView, var draft = textDraft {
            draft.width = w
            textDraft = draft
            tv.font = draft.font
            tv.typingAttributes = draft.textAttributes
            resizeTextView()
        }
        mutateSelected(key: coalesce ? "width" : nil) { $0.width = w }
        updateToolbar()
    }

    private func setFilled(_ f: Bool) {
        filled = f
        mutateSelected(key: nil) { if $0.tool.isShape { $0.filled = f } }
        updateToolbar()
    }

    private func mutateSelected(key: String?, _ body: (inout Annotation) -> Void) {
        guard let i = selectedIndex else { return }
        let fullKey = key.map { "\($0)-\(annotations[i].id)" }
        if fullKey == nil || fullKey != lastCoalesceKey { snapshot() }
        lastCoalesceKey = fullKey
        let old = annotations[i].bounds
        body(&annotations[i])
        refresh(old.union(annotations[i].bounds))
    }

    // MARK: Undo

    private func snapshot() {
        undoStack.append(annotations)
        if undoStack.count > 300 { undoStack.removeFirst() }
        redoStack.removeAll()
        lastCoalesceKey = nil
    }

    @objc func undo(_ sender: Any?) {
        if let tv = textView { tv.undoManager?.undo(); return }
        guard let prev = undoStack.popLast() else { NSSound.beep(); return }
        redoStack.append(annotations)
        annotations = prev
        afterHistoryChange()
    }

    @objc func redo(_ sender: Any?) {
        if let tv = textView { tv.undoManager?.redo(); return }
        guard let next = redoStack.popLast() else { NSSound.beep(); return }
        undoStack.append(annotations)
        annotations = next
        afterHistoryChange()
    }

    private func afterHistoryChange() {
        lastCoalesceKey = nil
        if selectedIndex == nil { selectedID = nil }
        updateToolbar()
        canvas.needsDisplay = true
    }

    @objc func copy(_ sender: Any?) { finish(.copy) }

    @objc override func selectAll(_ sender: Any?) {
        commitText()
        session?.editorDidBeginSelection(self)
        hoverRect = nil
        setSelection(bounds)
        showToolbar()
    }

    func finish(_ action: OutputAction) {
        commitText()
        guard selection != nil else { return }
        session?.finish(action, from: self)
    }

    // MARK: Selection geometry

    private func setSelection(_ r: CGRect?) {
        if let r {
            let c = r.intersection(bounds)
            selection = (c.isNull || c.width < 1 || c.height < 1) ? nil : pixelAligned(c)
        } else {
            selection = nil
        }
        backdrop.setHole(selection ?? hoverRect)
        canvas.needsDisplay = true
    }

    private func pixelAligned(_ r: CGRect) -> CGRect {
        let s = scale
        let x0 = (r.minX * s).rounded() / s, y0 = (r.minY * s).rounded() / s
        let x1 = (r.maxX * s).rounded() / s, y1 = (r.maxY * s).rounded() / s
        return CGRect(x: x0, y: y0, width: max(1 / s, x1 - x0), height: max(1 / s, y1 - y0))
    }

    private func handlePoint(_ h: Handle, in r: CGRect) -> CGPoint {
        switch h {
        case .topLeft: CGPoint(x: r.minX, y: r.maxY)
        case .top: CGPoint(x: r.midX, y: r.maxY)
        case .topRight: CGPoint(x: r.maxX, y: r.maxY)
        case .right: CGPoint(x: r.maxX, y: r.midY)
        case .bottomRight: CGPoint(x: r.maxX, y: r.minY)
        case .bottom: CGPoint(x: r.midX, y: r.minY)
        case .bottomLeft: CGPoint(x: r.minX, y: r.minY)
        case .left: CGPoint(x: r.minX, y: r.midY)
        }
    }

    private func handle(at p: CGPoint) -> Handle? {
        guard let s = selection else { return nil }
        // Handle dots always win.
        for h in Handle.allCases where hypot(p.x - handlePoint(h, in: s).x, p.y - handlePoint(h, in: s).y) <= 8 {
            if h.isCorner || (s.width > 60 && s.height > 60) { return h }
        }
        // With the select tool, the whole edge is grabbable.
        guard tool == .select else { return nil }
        let t: CGFloat = 6
        guard p.x >= s.minX - t, p.x <= s.maxX + t, p.y >= s.minY - t, p.y <= s.maxY + t else { return nil }
        let l = abs(p.x - s.minX) <= t, r = abs(p.x - s.maxX) <= t
        let b = abs(p.y - s.minY) <= t, top = abs(p.y - s.maxY) <= t
        switch (l, r, b, top) {
        case (true, _, _, true): return .topLeft
        case (_, true, _, true): return .topRight
        case (true, _, true, _): return .bottomLeft
        case (_, true, true, _): return .bottomRight
        case (true, _, _, _): return .left
        case (_, true, _, _): return .right
        case (_, _, true, _): return .bottom
        case (_, _, _, true): return .top
        default: return nil
        }
    }

    private func resized(_ o: CGRect, _ h: Handle, dx: CGFloat, dy: CGFloat) -> CGRect {
        var minX = o.minX, maxX = o.maxX, minY = o.minY, maxY = o.maxY
        switch h {
        case .left, .topLeft, .bottomLeft: minX += dx
        case .right, .topRight, .bottomRight: maxX += dx
        default: break
        }
        switch h {
        case .top, .topLeft, .topRight: maxY += dy
        case .bottom, .bottomLeft, .bottomRight: minY += dy
        default: break
        }
        return CGRect(corner: CGPoint(x: minX, y: minY), corner: CGPoint(x: maxX, y: maxY))
    }

    private func annotationIndex(at p: CGPoint) -> Int? {
        annotations.indices.reversed().first { annotations[$0].contains(p) }
    }

    private func nextCounterNumber() -> Int {
        (annotations.filter { $0.tool == .counter }.map(\.number).max() ?? 0) + 1
    }

    private func beginNewSelection(at p: CGPoint) {
        commitText()
        selectedID = nil
        hoverRect = nil
        drag = .creating(start: p)
        toolbar.isHidden = true
        setSelection(nil)
        session?.editorDidBeginSelection(self)
    }

    // MARK: Mouse

    override func mouseDown(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        mouse = p
        if textView != nil {
            commitText()
            if tool == .text { return }
        }
        window?.makeFirstResponder(self)

        guard let sel = selection else {
            drag = .creating(start: p)
            session?.editorDidBeginSelection(self)
            return
        }

        if let h = handle(at: p) {
            drag = .resizing(handle: h, origin: sel, start: p)
            toolbar.isHidden = true
            return
        }

        guard sel.contains(p) else {
            beginNewSelection(at: p)
            return
        }

        switch tool {
        case .select:
            if let i = annotationIndex(at: p) {
                let a = annotations[i]
                if event.clickCount == 2 && a.tool == .text {
                    editText(at: i)
                    return
                }
                selectedID = a.id
                snapshot()
                drag = .movingAnnotation(index: i, last: p, moved: false)
                updateToolbar()
                canvas.needsDisplay = true
            } else {
                if selectedID != nil {
                    selectedID = nil
                    updateToolbar()
                    canvas.needsDisplay = true
                }
                if event.clickCount == 2 {
                    finish(.copy)
                    return
                }
                drag = .movingSelection(origin: sel, start: p)
                toolbar.isHidden = true
                NSCursor.closedHand.set()
            }

        case .text:
            beginText(at: p, draft: nil)

        case .counter:
            snapshot()
            var a = Annotation(tool: .counter, color: color, width: strokeWidth, points: [p])
            a.number = nextCounterNumber()
            annotations.append(a)
            refresh(a.bounds)
            updateToolbar()

        default:
            snapshot()
            let pts = (tool == .pen || tool == .highlighter) ? [p] : [p, p]
            var a = Annotation(tool: tool, color: color, width: strokeWidth, points: pts)
            a.filled = filled && tool.isShape
            annotations.append(a)
            drag = .drawing(index: annotations.count - 1)
            refresh(a.bounds)
        }
    }

    override func mouseDragged(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        mouse = p
        let shift = event.modifierFlags.contains(.shift)

        switch drag {
        case .none:
            return

        case .creating(let s):
            if selection == nil && hypot(p.x - s.x, p.y - s.y) < 3 { return }
            var end = p
            if shift {
                let m = max(abs(p.x - s.x), abs(p.y - s.y))
                end = CGPoint(x: s.x + copysign(m, p.x - s.x), y: s.y + copysign(m, p.y - s.y))
            }
            setSelection(CGRect(corner: s, corner: end))

        case .movingSelection(let o, let s):
            var r = o.offsetBy(dx: p.x - s.x, dy: p.y - s.y)
            r.origin.x = min(max(0, r.origin.x), bounds.width - r.width)
            r.origin.y = min(max(0, r.origin.y), bounds.height - r.height)
            setSelection(r)

        case .resizing(let h, let o, let s):
            setSelection(resized(o, h, dx: p.x - s.x, dy: p.y - s.y))

        case .drawing(let i):
            let old = annotations[i].bounds
            switch annotations[i].tool {
            case .pen, .highlighter:
                if let last = annotations[i].points.last, hypot(p.x - last.x, p.y - last.y) >= 1 {
                    annotations[i].points.append(p)
                }
            default:
                annotations[i].points[1] = shift ? constrained(from: annotations[i].p1, to: p, tool: annotations[i].tool) : p
            }
            refresh(old.union(annotations[i].bounds))

        case .movingAnnotation(let i, let last, _):
            let old = annotations[i].bounds
            annotations[i].translate(by: CGVector(dx: p.x - last.x, dy: p.y - last.y))
            drag = .movingAnnotation(index: i, last: p, moved: true)
            refresh(old.union(annotations[i].bounds))
        }
    }

    override func mouseUp(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        switch drag {
        case .creating:
            if selection == nil { setSelection(hoverRect ?? bounds) }
            hoverRect = nil
        case .drawing(let i):
            if annotations[i].isDegenerate {
                let b = annotations[i].bounds
                annotations.remove(at: i)
                _ = undoStack.popLast()
                refresh(b)
            }
        case .movingAnnotation(_, _, let moved):
            if !moved { _ = undoStack.popLast() }
        default:
            break
        }
        drag = .none
        showToolbar()
        updateToolbar()
        canvas.needsDisplay = true
        updateCursor(p)
    }

    override func mouseMoved(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        if !bounds.contains(p) {
            if mouseInside {
                mouseInside = false
                canvas.needsDisplay = true
            }
            session?.routeMouse()
            return
        }
        let old = mouse
        mouse = p
        mouseInside = true
        if selection == nil {
            let h = windowRects.first { $0.contains(p) }
            if h != hoverRect {
                hoverRect = h
                backdrop.setHole(h)
                canvas.needsDisplay = true
            } else {
                refresh(loupeDirtyRect(at: old))
                refresh(loupeDirtyRect(at: p))
            }
        }
        if Date() < widthPreviewUntil {
            refresh(widthPreviewRect(at: old))
            refresh(widthPreviewRect(at: p))
        }
        updateCursor(p)
    }

    override func scrollWheel(with event: NSEvent) {
        guard selection != nil else { return }
        let delta = event.hasPreciseScrollingDeltas ? event.scrollingDeltaY / 6 : event.scrollingDeltaY
        scrollAccumulator += delta
        let steps = scrollAccumulator.rounded(.towardZero)
        guard steps != 0 else { return }
        scrollAccumulator -= steps
        setWidth(strokeWidth + steps, coalesce: true)
        widthPreviewUntil = Date().addingTimeInterval(0.8)
        let r = widthPreviewRect(at: mouse)
        refresh(r)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.85) { [weak self] in self?.refresh(r) }
    }

    private func constrained(from s: CGPoint, to p: CGPoint, tool: Tool) -> CGPoint {
        let dx = p.x - s.x, dy = p.y - s.y
        switch tool {
        case .line, .arrow:
            let step = CGFloat.pi / 4
            let angle = (atan2(dy, dx) / step).rounded() * step
            let len = hypot(dx, dy)
            return CGPoint(x: s.x + cos(angle) * len, y: s.y + sin(angle) * len)
        case .rectangle, .ellipse, .pixelate:
            let m = max(abs(dx), abs(dy))
            return CGPoint(x: s.x + copysign(m, dx), y: s.y + copysign(m, dy))
        default:
            return p
        }
    }

    // MARK: Cursor

    private func updateCursor(_ p: CGPoint) {
        let cursor: NSCursor
        if !toolbar.isHidden && toolbar.frame.contains(p) {
            cursor = .arrow
        } else if let sel = selection {
            if let h = handle(at: p) {
                cursor = Self.resizeCursor(for: h)
            } else if sel.contains(p) {
                switch tool {
                case .select: cursor = annotationIndex(at: p) != nil ? .pointingHand : .openHand
                case .text: cursor = .iBeam
                default: cursor = .crosshair
                }
            } else {
                cursor = .crosshair
            }
        } else {
            cursor = .crosshair
        }
        cursor.set()
    }

    private static func resizeCursor(for h: Handle) -> NSCursor {
        #if compiler(>=6.0) // frameResize cursors ship in the macOS 15 SDK
        if #available(macOS 15.0, *) {
            let pos: NSCursor.FrameResizePosition = switch h {
            case .topLeft: .topLeft
            case .top: .top
            case .topRight: .topRight
            case .right: .right
            case .bottomRight: .bottomRight
            case .bottom: .bottom
            case .bottomLeft: .bottomLeft
            case .left: .left
            }
            return NSCursor.frameResize(position: pos, directions: .all)
        }
        #endif
        switch h {
        case .left, .right: return .resizeLeftRight
        case .top, .bottom: return .resizeUpDown
        default: return .crosshair
        }
    }

    // MARK: Keyboard

    override func keyDown(with event: NSEvent) {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let cmd = flags.contains(.command)
        let shift = flags.contains(.shift)
        let chars = event.charactersIgnoringModifiers?.lowercased() ?? ""

        switch Int(event.keyCode) {
        case kVK_Escape:
            if selectedID != nil {
                selectedID = nil
                updateToolbar()
                canvas.needsDisplay = true
            } else {
                session?.cancel()
            }
            return
        case kVK_Return, kVK_ANSI_KeypadEnter:
            finish(.copy)
            return
        case kVK_Delete, kVK_ForwardDelete:
            deleteSelected()
            return
        case kVK_LeftArrow: nudge(dx: -1, dy: 0, shift: shift); return
        case kVK_RightArrow: nudge(dx: 1, dy: 0, shift: shift); return
        case kVK_UpArrow: nudge(dx: 0, dy: 1, shift: shift); return
        case kVK_DownArrow: nudge(dx: 0, dy: -1, shift: shift); return
        default: break
        }

        if cmd {
            switch chars {
            case "c": finish(shift ? .ocr : .copy)
            case "s": finish(shift ? .saveAs : .save)
            case "z": shift ? redo(nil) : undo(nil)
            case "a": selectAll(nil)
            case "p": finish(shift ? .pin : .print)
            case "o": finish(.openWith(nil))
            default: super.keyDown(with: event)
            }
            return
        }

        guard selection != nil else { return }
        if let t = Tool.allCases.first(where: { $0.key == chars }) {
            setTool(t)
            return
        }
        switch chars {
        case "[", "-": setWidth(strokeWidth - 1, coalesce: true)
        case "]", "=", "+": setWidth(strokeWidth + 1, coalesce: true)
        case "f": setFilled(!filled)
        default: break
        }
    }

    private func nudge(dx: CGFloat, dy: CGFloat, shift: Bool) {
        if selectedIndex != nil {
            let k: CGFloat = shift ? 10 : 1
            mutateSelected(key: "nudge") { $0.translate(by: CGVector(dx: dx * k, dy: dy * k)) }
            return
        }
        guard var r = selection else { return }
        if shift {
            // Shift+arrows resize from the top-left corner.
            let newHeight = max(1, r.height - dy)
            r.origin.y += r.height - newHeight
            r.size.height = newHeight
            r.size.width = max(1, r.width + dx)
        } else {
            r = r.offsetBy(dx: dx, dy: dy)
            r.origin.x = min(max(0, r.origin.x), bounds.width - r.width)
            r.origin.y = min(max(0, r.origin.y), bounds.height - r.height)
        }
        setSelection(r)
        layoutToolbar()
    }

    private func deleteSelected() {
        guard let i = selectedIndex else { return }
        snapshot()
        let b = annotations[i].bounds
        annotations.remove(at: i)
        selectedID = nil
        refresh(b)
        updateToolbar()
    }

    // MARK: Text editing

    private func beginText(at p: CGPoint, draft: Annotation?) {
        let a = draft ?? Annotation(tool: .text, color: color, width: strokeWidth, points: [p])
        let tv = NSTextView(frame: CGRect(x: a.p1.x, y: a.p1.y - a.fontSize, width: 10, height: a.fontSize))
        tv.isRichText = false
        tv.importsGraphics = false
        tv.drawsBackground = false
        tv.font = a.font
        tv.textColor = a.color
        tv.insertionPointColor = a.color
        tv.typingAttributes = a.textAttributes
        tv.textContainerInset = .zero
        tv.textContainer?.lineFragmentPadding = 0
        tv.textContainer?.widthTracksTextView = false
        tv.textContainer?.heightTracksTextView = false
        tv.textContainer?.containerSize = CGSize(width: 100_000, height: 100_000)
        tv.isHorizontallyResizable = true
        tv.isVerticallyResizable = true
        tv.maxSize = CGSize(width: 100_000, height: 100_000)
        tv.allowsUndo = true
        tv.isAutomaticQuoteSubstitutionEnabled = false
        tv.isAutomaticDashSubstitutionEnabled = false
        tv.isAutomaticSpellingCorrectionEnabled = false
        tv.isContinuousSpellCheckingEnabled = false
        tv.string = a.text
        tv.delegate = self
        textView = tv
        textDraft = a
        textDraftIsEdit = draft != nil
        addSubview(tv, positioned: .below, relativeTo: toolbar)
        resizeTextView()
        window?.makeFirstResponder(tv)
        tv.setSelectedRange(NSRange(location: (a.text as NSString).length, length: 0))
    }

    private func editText(at i: Int) {
        snapshot()
        let a = annotations.remove(at: i)
        selectedID = nil
        refresh(a.bounds)
        beginText(at: a.p1, draft: a)
    }

    private func resizeTextView() {
        guard let tv = textView, let draft = textDraft,
              let lm = tv.layoutManager, let tc = tv.textContainer else { return }
        lm.ensureLayout(for: tc)
        let used = lm.usedRect(for: tc).size
        let lineHeight = lm.defaultLineHeight(for: draft.font)
        let h = ceil(max(used.height, lineHeight))
        let w = ceil(max(used.width + 2, 6))
        let old = tv.frame
        tv.frame = CGRect(x: draft.p1.x, y: draft.p1.y - h, width: w, height: h)
        refresh(old.union(tv.frame).insetBy(dx: -10, dy: -10))
    }

    func textDidChange(_ notification: Notification) { resizeTextView() }

    func textView(_ textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        if selector == #selector(cancelOperation(_:)) {
            commitText()
            return true
        }
        if selector == #selector(insertNewline(_:)) && !(NSApp.currentEvent?.modifierFlags.contains(.shift) ?? false) {
            commitText()
            return true
        }
        return false
    }

    private func commitText() {
        guard let tv = textView, var a = textDraft else { return }
        a.text = tv.string
        let frame = tv.frame
        textView = nil
        textDraft = nil
        tv.delegate = nil
        tv.removeFromSuperview()
        if !a.isDegenerate {
            if !textDraftIsEdit { snapshot() }
            annotations.append(a)
            refresh(a.bounds)
        }
        refresh(frame.insetBy(dx: -10, dy: -10))
        window?.makeFirstResponder(self)
        updateToolbar()
    }

    // MARK: Export

    func renderFinal() -> CGImage? {
        guard let sel = selection else { return nil }
        let s = scale
        let px = CGRect(x: sel.minX * s, y: (bounds.height - sel.maxY) * s,
                        width: sel.width * s, height: sel.height * s).integral
        let w = Int(px.width), h = Int(px.height)
        guard w > 0, h > 0, let crop = capture.image.cropping(to: px) else { return nil }
        let space = capture.image.colorSpace ?? CGColorSpace(name: CGColorSpace.sRGB)!
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                  bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        else { return nil }
        let aligned = CGRect(x: px.minX / s, y: bounds.height - px.maxY / s, width: px.width / s, height: px.height / s)
        ctx.scaleBy(x: s, y: s)
        ctx.translateBy(x: -aligned.minX, y: -aligned.minY)
        ctx.draw(crop, in: aligned)
        ctx.clip(to: aligned)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
        for a in annotations { renderer.draw(a, in: ctx) }
        NSGraphicsContext.restoreGraphicsState()
        return ctx.makeImage()
    }

    // MARK: Drawing

    private func refresh(_ r: CGRect) {
        guard !r.isNull, !r.isEmpty else { return }
        canvas.setNeedsDisplay(r.integral)
    }

    private var isInteractingWithSelection: Bool {
        switch drag {
        case .creating, .resizing: return true
        default: return false
        }
    }

    private var showsLoupe: Bool {
        mouseInside && (selection == nil || isInteractingWithSelection)
    }

    private func drawCanvas(_ dirty: CGRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }

        if let sel = selection {
            ctx.saveGState()
            ctx.clip(to: sel)
            for a in annotations where a.bounds.intersects(dirty) {
                renderer.draw(a, in: ctx)
            }
            if let i = selectedIndex {
                let f = annotations[i].frame.insetBy(dx: -5, dy: -5)
                ctx.setStrokeColor(NSColor.controlAccentColor.cgColor)
                ctx.setLineWidth(1.5)
                ctx.setLineDash(phase: 0, lengths: [5, 4])
                ctx.stroke(f)
                ctx.setLineDash(phase: 0, lengths: [])
            }
            ctx.restoreGState()
            if let tv = textView {
                ctx.saveGState()
                ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.85).cgColor)
                ctx.setShadow(offset: .zero, blur: 2, color: NSColor.black.withAlphaComponent(0.5).cgColor)
                ctx.setLineWidth(1)
                ctx.setLineDash(phase: 0, lengths: [4, 3])
                ctx.stroke(tv.frame.insetBy(dx: -5, dy: -4))
                ctx.restoreGState()
            }
            drawSelectionChrome(sel, ctx: ctx)
        } else if let h = hoverRect {
            ctx.saveGState()
            ctx.setStrokeColor(NSColor.controlAccentColor.cgColor)
            ctx.setLineWidth(3)
            ctx.stroke(h.insetBy(dx: 1.5, dy: 1.5))
            ctx.restoreGState()
            drawBadge(for: h)
        }

        if selection == nil, case .none = drag { drawHint() }
        if showsLoupe { drawLoupe(at: mouse, ctx: ctx) }
        if Date() < widthPreviewUntil { drawWidthPreview(at: mouse, ctx: ctx) }
    }

    private func drawSelectionChrome(_ sel: CGRect, ctx: CGContext) {
        ctx.saveGState()
        ctx.setShadow(offset: .zero, blur: 3, color: NSColor.black.withAlphaComponent(0.35).cgColor)
        ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.9).cgColor)
        ctx.setLineWidth(1)
        ctx.stroke(sel.insetBy(dx: -0.5, dy: -0.5))
        ctx.restoreGState()

        let showSides = sel.width > 60 && sel.height > 60
        for h in Handle.allCases where showSides || h.isCorner {
            let c = handlePoint(h, in: sel)
            let r = CGRect(x: c.x - 4.5, y: c.y - 4.5, width: 9, height: 9)
            ctx.saveGState()
            ctx.setShadow(offset: CGSize(width: 0, height: -0.5), blur: 2.5, color: NSColor.black.withAlphaComponent(0.45).cgColor)
            ctx.setFillColor(NSColor.white.cgColor)
            ctx.fillEllipse(in: r)
            ctx.restoreGState()
            ctx.setStrokeColor(NSColor.controlAccentColor.cgColor)
            ctx.setLineWidth(1.5)
            ctx.strokeEllipse(in: r.insetBy(dx: 0.75, dy: 0.75))
        }
        drawBadge(for: sel)
    }

    private func drawBadge(for r: CGRect) {
        let text = "\(Int((r.width * scale).rounded())) × \(Int((r.height * scale).rounded()))" as NSString
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .semibold),
            .foregroundColor: NSColor.white,
        ]
        let size = text.size(withAttributes: attrs)
        var box = CGRect(x: r.minX, y: r.maxY + 8, width: ceil(size.width) + 16, height: ceil(size.height) + 6)
        if box.maxY > bounds.maxY - 4 {
            box.origin = CGPoint(x: r.minX + 8, y: r.maxY - box.height - 8)
        }
        box.origin.x = min(max(4, box.minX), bounds.maxX - box.width - 4)
        NSColor.black.withAlphaComponent(0.72).setFill()
        NSBezierPath(roundedRect: box, xRadius: box.height / 2, yRadius: box.height / 2).fill()
        text.draw(at: CGPoint(x: box.minX + 8, y: box.minY + 3), withAttributes: attrs)
    }

    private func drawHint() {
        let text = "Drag to select an area   ·   Click to capture a window   ·   Esc to cancel" as NSString
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 13, weight: .medium),
            .foregroundColor: NSColor.white.withAlphaComponent(0.95),
        ]
        let size = text.size(withAttributes: attrs)
        let box = CGRect(x: ((bounds.width - size.width) / 2 - 18).rounded(), y: bounds.height - 90,
                         width: ceil(size.width) + 36, height: ceil(size.height) + 16)
        NSColor.black.withAlphaComponent(0.6).setFill()
        NSBezierPath(roundedRect: box, xRadius: box.height / 2, yRadius: box.height / 2).fill()
        text.draw(at: CGPoint(x: box.minX + 18, y: box.minY + 8), withAttributes: attrs)
    }

    // MARK: Loupe

    private static let loupeSize: CGFloat = 120
    private static let loupeZoom: CGFloat = 8

    private func loupeRect(at p: CGPoint) -> CGRect {
        let size = Self.loupeSize
        var origin = CGPoint(x: p.x + 24, y: p.y - 24 - size)
        if origin.x + size > bounds.maxX - 8 { origin.x = p.x - 24 - size }
        if origin.y < 30 { origin.y = p.y + 24 }
        return CGRect(origin: origin, size: CGSize(width: size, height: size))
    }

    private func loupeDirtyRect(at p: CGPoint) -> CGRect {
        loupeRect(at: p).insetBy(dx: -12, dy: -12).union(loupeRect(at: p).offsetBy(dx: 0, dy: -28))
    }

    private func drawLoupe(at p: CGPoint, ctx: CGContext) {
        let rect = loupeRect(at: p)
        let zoom = Self.loupeZoom
        let count = (Self.loupeSize / zoom).rounded(.down) // pixels across
        let half = (count / 2).rounded(.down)
        let pxX = (p.x * scale).rounded(.down)
        let pxY = ((bounds.height - p.y) * scale).rounded(.down)
        let src = CGRect(x: pxX - half, y: pxY - half, width: count, height: count)
        let clip = NSBezierPath(roundedRect: rect, xRadius: 14, yRadius: 14)

        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: -2), blur: 10, color: NSColor.black.withAlphaComponent(0.4).cgColor)
        NSColor.black.setFill()
        clip.fill()
        ctx.restoreGState()

        ctx.saveGState()
        clip.addClip()
        let imageBounds = CGRect(x: 0, y: 0, width: capture.image.width, height: capture.image.height)
        let visible = src.intersection(imageBounds)
        if !visible.isNull, let crop = capture.image.cropping(to: visible) {
            let dst = CGRect(x: rect.minX + (visible.minX - src.minX) * zoom,
                             y: rect.maxY - (visible.maxY - src.minY) * zoom,
                             width: visible.width * zoom, height: visible.height * zoom)
            ctx.interpolationQuality = .none
            ctx.draw(crop, in: dst)
        }
        let center = CGRect(x: rect.minX + half * zoom, y: rect.maxY - (half + 1) * zoom, width: zoom, height: zoom)
        ctx.setStrokeColor(NSColor.black.withAlphaComponent(0.6).cgColor)
        ctx.setLineWidth(3)
        ctx.stroke(center.insetBy(dx: -0.5, dy: -0.5))
        ctx.setStrokeColor(NSColor.white.cgColor)
        ctx.setLineWidth(1.5)
        ctx.stroke(center.insetBy(dx: -0.5, dy: -0.5))
        ctx.restoreGState()

        NSColor.white.withAlphaComponent(0.85).setStroke()
        clip.lineWidth = 2
        clip.stroke()

        // Coordinates
        let label = "\(Int(pxX)), \(Int(pxY))" as NSString
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .semibold),
            .foregroundColor: NSColor.white,
        ]
        let size = label.size(withAttributes: attrs)
        let box = CGRect(x: rect.midX - size.width / 2 - 7, y: rect.minY - size.height - 10,
                         width: size.width + 14, height: size.height + 4)
        NSColor.black.withAlphaComponent(0.72).setFill()
        NSBezierPath(roundedRect: box, xRadius: box.height / 2, yRadius: box.height / 2).fill()
        label.draw(at: CGPoint(x: box.minX + 7, y: box.minY + 2), withAttributes: attrs)
    }

    // MARK: Width preview

    private func previewDiameter() -> CGFloat {
        let a = Annotation(tool: tool, color: color, width: strokeWidth, points: [])
        switch tool {
        case .highlighter: return a.lineWidth
        case .text: return a.fontSize
        case .counter: return a.counterRadius * 2
        default: return max(strokeWidth, 2)
        }
    }

    private func widthPreviewRect(at p: CGPoint) -> CGRect {
        CGRect(x: p.x - 110, y: p.y - 130, width: 220, height: 240)
    }

    private func drawWidthPreview(at p: CGPoint, ctx: CGContext) {
        let d = previewDiameter()
        let r = CGRect(x: p.x - d / 2, y: p.y - d / 2, width: d, height: d)
        ctx.saveGState()
        ctx.setShadow(offset: .zero, blur: 3, color: NSColor.black.withAlphaComponent(0.5).cgColor)
        ctx.setFillColor(color.withAlphaComponent(tool == .highlighter ? 0.4 : 0.9).cgColor)
        ctx.fillEllipse(in: r)
        ctx.restoreGState()
        ctx.setStrokeColor(NSColor.white.cgColor)
        ctx.setLineWidth(1)
        ctx.strokeEllipse(in: r)

        let label = "\(Int(strokeWidth))" as NSString
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .bold),
            .foregroundColor: NSColor.white,
        ]
        let size = label.size(withAttributes: attrs)
        let box = CGRect(x: p.x - size.width / 2 - 7, y: r.minY - size.height - 12, width: size.width + 14, height: size.height + 4)
        NSColor.black.withAlphaComponent(0.72).setFill()
        NSBezierPath(roundedRect: box, xRadius: box.height / 2, yRadius: box.height / 2).fill()
        label.draw(at: CGPoint(x: box.minX + 7, y: box.minY + 2), withAttributes: attrs)
    }
}

#if DEBUG
// MARK: - Demo rendering (debug builds only; used to generate README screenshots)

extension EditorView {
    func configureDemo(selection: CGRect?, annotations: [Annotation], tool: Tool, color: NSColor,
                       width: CGFloat, mouse: CGPoint?, hover: CGRect?) {
        self.annotations = annotations
        self.tool = tool
        self.color = color
        self.strokeWidth = width
        if let mouse {
            self.mouse = mouse
            mouseInside = true
        } else {
            mouseInside = false
        }
        hoverRect = hover
        setSelection(selection)
        updateToolbar()
        showToolbar()
    }

    /// The area left undimmed (selection, or the hovered window).
    var demoHole: CGRect? { selection ?? hoverRect }
    var demoToolbar: ToolbarView? { toolbar.isHidden ? nil : toolbar }
    func demoDrawCanvas() { drawCanvas(bounds) }
}
#endif
