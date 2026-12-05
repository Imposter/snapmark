import AppKit

MainActor.assumeIsolated {
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    app.setActivationPolicy(.accessory)
    #if DEBUG
    if DemoRenderer.runIfRequested() { exit(0) }
    #endif
    withExtendedLifetime(delegate) {
        app.run()
    }
}
