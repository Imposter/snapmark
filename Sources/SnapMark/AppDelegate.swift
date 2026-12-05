import AppKit
import ServiceManagement

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var statusItem: NSStatusItem!
    private let menu = NSMenu()
    private static let captureHotKeyID: UInt32 = 1

    func applicationDidFinishLaunching(_ notification: Notification) {
        buildMainMenu()

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = statusItem.button {
            let image = NSImage(systemSymbolName: "viewfinder", accessibilityDescription: "SnapMark")
            image?.isTemplate = true
            button.image = image
        }
        menu.delegate = self
        menu.autoenablesItems = false
        statusItem.menu = menu

        registerHotKey()
        Output.cleanTempFiles()

        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification,
                                               object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { ScreenCapturer.invalidateCache() }
        }

        if ScreenCapturer.hasPermission {
            ScreenCapturer.warmUp()
        } else {
            PermissionPrompt.show()
        }
    }

    /// `open snapmark://capture` · `snapmark://full` · `snapmark://delay`
    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls where url.scheme == "snapmark" {
            switch url.host {
            case "full": CaptureSession.start(fullScreen: true)
            case "delay": delayedCapture()
            default: CaptureSession.start()
            }
        }
    }

    // MARK: Hotkey

    private func registerHotKey() {
        let preset = Settings.shared.hotkey
        let ok = HotKeyCenter.shared.register(id: Self.captureHotKeyID, keyCode: preset.keyCode,
                                              modifiers: preset.carbonModifiers) {
            CaptureSession.start()
        }
        if !ok {
            NSApp.activate(ignoringOtherApps: true)
            let alert = NSAlert()
            alert.messageText = "Shortcut \(preset.title) is unavailable"
            alert.informativeText = "Another app is using it. Choose a different shortcut from the SnapMark menu."
            alert.runModal()
        }
    }

    // MARK: Menus

    private func buildMainMenu() {
        // Invisible for an accessory app, but gives the overlay and text editing standard key equivalents.
        let main = NSMenu()
        let appItem = NSMenuItem()
        main.addItem(appItem)
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "Quit SnapMark", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu

        let editItem = NSMenuItem()
        main.addItem(editItem)
        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        edit.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "z").keyEquivalentModifierMask = [.command, .shift]
        edit.addItem(.separator())
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = edit
        NSApp.mainMenu = main
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let preset = Settings.shared.hotkey

        let capture = ActionMenuItem("Capture Area", key: preset.keyEquivalent, modifiers: preset.keyEquivalentModifiers) {
            Self.afterMenuCloses { CaptureSession.start() }
        }
        capture.image = NSImage(systemSymbolName: "viewfinder", accessibilityDescription: nil)
        menu.addItem(capture)

        let full = ActionMenuItem("Capture Full Screen") { Self.afterMenuCloses { CaptureSession.start(fullScreen: true) } }
        full.image = NSImage(systemSymbolName: "macwindow", accessibilityDescription: nil)
        menu.addItem(full)

        let delayed = ActionMenuItem("Capture in 3 Seconds") { [weak self] in self?.delayedCapture() }
        delayed.image = NSImage(systemSymbolName: "timer", accessibilityDescription: nil)
        menu.addItem(delayed)

        menu.addItem(.separator())

        if PinWindow.count > 0 {
            let pins = ActionMenuItem("Close All Pins (\(PinWindow.count))") { PinWindow.closeAll() }
            pins.image = NSImage(systemSymbolName: "pin.slash", accessibilityDescription: nil)
            menu.addItem(pins)
        }

        let folder = Settings.shared.saveFolder
        let open = ActionMenuItem("Open Screenshots Folder") { NSWorkspace.shared.open(folder) }
        open.image = NSImage(systemSymbolName: "folder", accessibilityDescription: nil)
        menu.addItem(open)

        menu.addItem(.separator())

        // Save location
        let saveItem = NSMenuItem(title: "Save To", action: nil, keyEquivalent: "")
        let saveMenu = NSMenu()
        let current = NSMenuItem(title: FileManager.default.displayName(atPath: folder.path), action: nil, keyEquivalent: "")
        current.state = .on
        current.isEnabled = false
        saveMenu.addItem(current)
        saveMenu.addItem(.separator())
        saveMenu.addItem(ActionMenuItem("Choose Folder…") { [weak self] in self?.chooseSaveFolder() })
        saveMenu.addItem(.separator())
        let copyPath = ActionMenuItem("Copy File Path After Saving") {
            Settings.shared.copyPathAfterSave.toggle()
        }
        copyPath.state = Settings.shared.copyPathAfterSave ? .on : .off
        saveMenu.addItem(copyPath)
        saveItem.submenu = saveMenu
        menu.addItem(saveItem)

        // Shortcut
        let shortcutItem = NSMenuItem(title: "Shortcut", action: nil, keyEquivalent: "")
        let shortcutMenu = NSMenu()
        for p in HotkeyPreset.allCases {
            let item = ActionMenuItem(p.title) { [weak self] in
                Settings.shared.hotkey = p
                self?.registerHotKey()
            }
            item.state = p == preset ? .on : .off
            shortcutMenu.addItem(item)
        }
        shortcutItem.submenu = shortcutMenu
        menu.addItem(shortcutItem)

        let login = ActionMenuItem("Launch at Login") { Self.toggleLaunchAtLogin() }
        login.state = SMAppService.mainApp.status == .enabled ? .on : .off
        menu.addItem(login)

        menu.addItem(.separator())
        menu.addItem(ActionMenuItem("About SnapMark") {
            NSApp.activate(ignoringOtherApps: true)
            NSApp.orderFrontStandardAboutPanel(nil)
        })
        menu.addItem(ActionMenuItem("Quit SnapMark", key: "q", modifiers: .command) { NSApp.terminate(nil) })
    }

    private static func afterMenuCloses(_ body: @escaping @MainActor () -> Void) {
        // Let the menu fade out so it isn't captured.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { MainActor.assumeIsolated { body() } }
    }

    private func delayedCapture() {
        Toast.show("Capturing in 3 seconds…")
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
            MainActor.assumeIsolated {
                Toast.dismiss()
                CaptureSession.start()
            }
        }
    }

    private func chooseSaveFolder() {
        NSApp.activate(ignoringOtherApps: true)
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.directoryURL = Settings.shared.saveFolder
        panel.prompt = "Choose"
        if panel.runModal() == .OK, let url = panel.url {
            Settings.shared.saveFolder = url
        }
    }

    private static func toggleLaunchAtLogin() {
        do {
            if SMAppService.mainApp.status == .enabled {
                try SMAppService.mainApp.unregister()
            } else {
                try SMAppService.mainApp.register()
            }
        } catch {
            NSApp.activate(ignoringOtherApps: true)
            let alert = NSAlert(error: error)
            alert.runModal()
        }
    }
}
