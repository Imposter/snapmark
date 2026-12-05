import AppKit

enum OutputAction: Equatable {
    case copy, save, saveAs, pin, ocr, print
    /// Open in an app; `nil` = the default app for PNG images.
    case openWith(URL?)
    /// Ask which app to open in.
    case openWithChooser

    /// Actions that hand focus to another window/app shouldn't bounce focus back to the previous app.
    var keepsFocus: Bool {
        switch self {
        case .saveAs, .print, .openWith, .openWithChooser: true
        default: false
        }
    }
}

final class OverlayWindow: NSWindow {
    init(frame: CGRect) {
        super.init(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
        // Above the menu bar and Dock, but at pop-up menu level so the toolbar's menus can appear on top.
        level = .popUpMenu
        isOpaque = true
        backgroundColor = .black
        hasShadow = false
        acceptsMouseMovedEvents = true
        isReleasedWhenClosed = false
        animationBehavior = .none
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        setFrame(frame, display: false)
    }
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

/// One capture from hotkey to output. Owns one overlay per display.
@MainActor
final class CaptureSession {
    private(set) static var current: CaptureSession?

    private var windows: [OverlayWindow] = []
    private var editors: [EditorView] = []
    private var previousApp: NSRunningApplication?

    static func start(fullScreen: Bool = false) {
        trace("capture requested (fullScreen=\(fullScreen), active=\(current != nil), permission=\(ScreenCapturer.hasPermission))")
        guard current == nil else { return }
        guard ScreenCapturer.hasPermission else {
            PermissionPrompt.show()
            return
        }
        Toast.dismiss()
        let session = CaptureSession()
        current = session
        session.previousApp = NSWorkspace.shared.frontmostApplication
        Task { @MainActor in
            do {
                let captures = try await ScreenCapturer.captureAll()
                trace("captured \(captures.count) display(s)")
                session.present(captures, fullScreen: fullScreen)
            } catch {
                trace("capture failed: \(error)")
                current = nil
                NSApp.activate(ignoringOtherApps: true)
                let alert = NSAlert()
                alert.messageText = "Couldn't capture the screen"
                alert.informativeText = error.localizedDescription
                alert.runModal()
            }
        }
    }

    private func present(_ captures: [DisplayCapture], fullScreen: Bool) {
        let globalWindows = ScreenCapturer.windowFrames()
        for cap in captures {
            let frame = cap.screen.frame
            let localBounds = CGRect(origin: .zero, size: frame.size)
            let local = globalWindows.compactMap { r -> CGRect? in
                let l = r.offsetBy(dx: -frame.minX, dy: -frame.minY).intersection(localBounds)
                return (l.isNull || l.width < 20 || l.height < 20) ? nil : l
            }
            let window = OverlayWindow(frame: frame)
            let editor = EditorView(frame: localBounds, capture: cap, windowRects: local, session: self)
            window.contentView = editor
            windows.append(window)
            editors.append(editor)
        }
        guard !windows.isEmpty else { CaptureSession.current = nil; return }

        let mouse = NSEvent.mouseLocation
        let k = windows.firstIndex { NSMouseInRect(mouse, $0.frame, false) } ?? 0
        NSApp.activate(ignoringOtherApps: true)
        for w in windows { w.orderFrontRegardless() }
        windows[k].makeKey()
        windows[k].makeFirstResponder(editors[k])
        editors[k].primeMouse(atGlobal: mouse)
        if fullScreen { editors[k].selectAll(nil) }
    }

    /// Mouse-moved events go to the key window; hand keyboard focus to whichever display the pointer is on.
    func routeMouse() {
        guard !editors.contains(where: { $0.selection != nil }) else { return }
        let mouse = NSEvent.mouseLocation
        guard let i = windows.firstIndex(where: { NSMouseInRect(mouse, $0.frame, false) }), !windows[i].isKeyWindow else { return }
        windows[i].makeKey()
        windows[i].makeFirstResponder(editors[i])
        editors[i].primeMouse(atGlobal: mouse)
    }

    func editorDidBeginSelection(_ editor: EditorView) {
        for other in editors where other !== editor { other.reset() }
        if let w = editor.window, !w.isKeyWindow { w.makeKey() }
    }

    func finish(_ action: OutputAction, from editor: EditorView) {
        guard let image = editor.renderFinal(), let frame = editor.selectionInScreen else { return }
        let scale = editor.scale
        close(restoreFocus: !action.keepsFocus)
        Output.perform(action, image: image, scale: scale, frame: frame)
    }

    func cancel() { close(restoreFocus: true) }

    private func close(restoreFocus: Bool) {
        if NSColorPanel.sharedColorPanelExists { NSColorPanel.shared.orderOut(nil) }
        for w in windows {
            w.orderOut(nil)
            w.contentView = nil
        }
        windows.removeAll()
        editors.removeAll()
        CaptureSession.current = nil
        if restoreFocus, let app = previousApp, app != NSRunningApplication.current {
            app.activate()
        }
    }
}

@MainActor
enum PermissionPrompt {
    static func show() {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = "SnapMark needs Screen Recording access"
        alert.informativeText = """
        Allow SnapMark in System Settings → Privacy & Security → Screen & System Audio Recording. \
        You may need to quit and reopen SnapMark afterwards.
        """
        alert.addButton(withTitle: "Open System Settings")
        alert.addButton(withTitle: "Later")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        if !ScreenCapturer.requestPermission(),
           let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
            NSWorkspace.shared.open(url)
        }
    }
}
