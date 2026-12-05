import AppKit

/// A floating, always-on-top screenshot. Drag to move, scroll to zoom, ⌥-scroll for opacity,
/// double-click or Esc to close, right-click for more.
@MainActor
final class PinWindow: NSPanel {
    private static var pins: [PinWindow] = []
    static var count: Int { pins.count }
    static func closeAll() { pins.forEach { $0.close() } }

    static func pin(_ image: CGImage, scale: CGFloat, frame: CGRect) {
        let w = PinWindow(image: image, scale: scale, frame: frame)
        pins.append(w)
        w.alphaValue = 0
        w.orderFrontRegardless()
        w.makeKey()
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.15
            w.animator().alphaValue = 1
        }
    }

    let image: CGImage
    let scale: CGFloat
    private let baseSize: CGSize
    private var zoom: CGFloat = 1

    init(image: CGImage, scale: CGFloat, frame: CGRect) {
        self.image = image
        self.scale = scale
        self.baseSize = frame.size
        super.init(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isFloatingPanel = true
        level = .floating
        hasShadow = true
        isOpaque = false
        backgroundColor = .clear
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        let view = PinView(frame: CGRect(origin: .zero, size: frame.size), image: image)
        view.pin = self
        contentView = view
    }

    override var canBecomeKey: Bool { true }

    override func close() {
        super.close()
        PinWindow.pins.removeAll { $0 === self }
    }

    func zoom(by delta: CGFloat) {
        setZoom(zoom * (1 + delta))
    }

    func setZoom(_ z: CGFloat) {
        zoom = min(max(z, 0.1), 8)
        let size = CGSize(width: (baseSize.width * zoom).rounded(), height: (baseSize.height * zoom).rounded())
        let center = CGPoint(x: frame.midX, y: frame.midY)
        setFrame(CGRect(x: (center.x - size.width / 2).rounded(), y: (center.y - size.height / 2).rounded(),
                        width: size.width, height: size.height), display: true)
    }

    func copyImage() {
        Output.copy(image, scale: scale)
        Toast.show("Copied to clipboard", image: image)
    }
}

@MainActor
final class PinView: NSView {
    weak var pin: PinWindow?

    init(frame: CGRect, image: CGImage) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.contents = image
        layer?.contentsGravity = .resize
        layer?.minificationFilter = .trilinear
        layer?.cornerRadius = 6
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = true
        layer?.borderWidth = 0.5
        layer?.borderColor = NSColor.white.withAlphaComponent(0.25).cgColor
        autoresizingMask = [.width, .height]
    }
    required init?(coder: NSCoder) { fatalError() }

    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2 {
            pin?.close()
        } else {
            window?.performDrag(with: event)
        }
    }

    override func scrollWheel(with event: NSEvent) {
        let d = event.hasPreciseScrollingDeltas ? event.scrollingDeltaY * 0.01 : event.scrollingDeltaY * 0.06
        if event.modifierFlags.contains(.option) {
            if let w = window { w.alphaValue = min(max(w.alphaValue + d, 0.15), 1) }
        } else {
            pin?.zoom(by: d)
        }
    }

    override func keyDown(with event: NSEvent) {
        let cmd = event.modifierFlags.contains(.command)
        switch (event.keyCode, cmd, event.charactersIgnoringModifiers?.lowercased()) {
        case (53, _, _): pin?.close()
        case (_, true, "c"): pin?.copyImage()
        case (_, true, "s"): if let pin { Output.saveAs(pin.image, scale: pin.scale) }
        case (_, true, "0"): pin?.setZoom(1)
        case (_, true, "o"): if let pin { Output.open(pin.image, scale: pin.scale, with: nil) }
        case (_, true, "p"): if let pin { Output.printImage(pin.image, scale: pin.scale) }
        case (_, true, "w"): pin?.close()
        default: super.keyDown(with: event)
        }
    }

    override func rightMouseDown(with event: NSEvent) {
        guard let pin else { return }
        let menu = NSMenu()
        menu.addItem(ActionMenuItem("Copy", key: "c", modifiers: .command) { pin.copyImage() })
        menu.addItem(ActionMenuItem("Save As…", key: "s", modifiers: .command) { Output.saveAs(pin.image, scale: pin.scale) })
        menu.addItem(ActionMenuItem("Open in Default App", key: "o", modifiers: .command) {
            Output.open(pin.image, scale: pin.scale, with: nil)
        })
        menu.addItem(ActionMenuItem("Print…", key: "p", modifiers: .command) { Output.printImage(pin.image, scale: pin.scale) })
        menu.addItem(.separator())
        menu.addItem(ActionMenuItem("Actual Size", key: "0", modifiers: .command) { pin.setZoom(1) })
        menu.addItem(.separator())
        menu.addItem(ActionMenuItem("Close", key: "w", modifiers: .command) { pin.close() })
        if PinWindow.count > 1 {
            menu.addItem(ActionMenuItem("Close All Pins") { PinWindow.closeAll() })
        }
        NSMenu.popUpContextMenu(menu, with: event, for: self)
    }
}

/// NSMenuItem that runs a closure.
final class ActionMenuItem: NSMenuItem {
    private let handler: () -> Void

    init(_ title: String, key: String = "", modifiers: NSEvent.ModifierFlags = [], handler: @escaping () -> Void) {
        self.handler = handler
        super.init(title: title, action: #selector(fire), keyEquivalent: key)
        target = self
        keyEquivalentModifierMask = modifiers
    }
    required init(coder: NSCoder) { fatalError() }

    @objc private func fire() { handler() }
}
