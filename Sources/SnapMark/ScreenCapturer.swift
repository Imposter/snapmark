import AppKit
import ScreenCaptureKit

struct DisplayCapture {
    let screen: NSScreen
    let image: CGImage
    let scale: CGFloat
}

enum CaptureError: LocalizedError {
    case noDisplays
    var errorDescription: String? { "No displays could be captured." }
}

@MainActor
enum ScreenCapturer {
    /// SCShareableContent is the slowest part of a capture, so displays are cached and
    /// refreshed only when the screen configuration changes (or a capture fails).
    private static var cachedDisplays: [SCDisplay]?

    static var hasPermission: Bool { CGPreflightScreenCaptureAccess() }

    @discardableResult
    static func requestPermission() -> Bool { CGRequestScreenCaptureAccess() }

    static func invalidateCache() { cachedDisplays = nil }

    static func warmUp() {
        guard hasPermission else { return }
        Task { _ = try? await displays(forceRefresh: true) }
    }

    private static func displays(forceRefresh: Bool) async throws -> [SCDisplay] {
        if !forceRefresh, let cachedDisplays { return cachedDisplays }
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        cachedDisplays = content.displays
        return content.displays
    }

    static func captureAll() async throws -> [DisplayCapture] {
        do {
            return try await capture(using: displays(forceRefresh: false))
        } catch {
            return try await capture(using: displays(forceRefresh: true))
        }
    }

    private static func capture(using displays: [SCDisplay]) async throws -> [DisplayCapture] {
        var screensByID: [CGDirectDisplayID: NSScreen] = [:]
        for screen in NSScreen.screens {
            if let n = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber {
                screensByID[n.uint32Value] = screen
            }
        }
        let jobs: [(display: SCDisplay, screen: NSScreen)] = displays.compactMap { d in
            screensByID[d.displayID].map { (d, $0) }
        }
        guard !jobs.isEmpty else { throw CaptureError.noDisplays }

        let images = try await withThrowingTaskGroup(of: (Int, CGImage).self) { group in
            for (i, job) in jobs.enumerated() {
                let display = job.display
                let scale = job.screen.backingScaleFactor
                let pointSize = job.screen.frame.size
                group.addTask {
                    let filter = SCContentFilter(display: display, excludingWindows: [])
                    let config = SCStreamConfiguration()
                    config.width = Int((pointSize.width * scale).rounded())
                    config.height = Int((pointSize.height * scale).rounded())
                    config.showsCursor = false
                    config.captureResolution = .best
                    let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
                    return (i, image)
                }
            }
            var out: [Int: CGImage] = [:]
            for try await (i, image) in group { out[i] = image }
            return out
        }

        return jobs.enumerated().compactMap { i, job in
            images[i].map { DisplayCapture(screen: job.screen, image: $0, scale: job.screen.backingScaleFactor) }
        }
    }

    /// On-screen normal windows, front-to-back, in global Cocoa coordinates (origin bottom-left).
    static func windowFrames() -> [CGRect] {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
                as? [[String: Any]] else { return [] }
        let pid = Int(ProcessInfo.processInfo.processIdentifier)
        let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
        return list.compactMap { info in
            guard (info[kCGWindowLayer as String] as? Int) == 0,
                  (info[kCGWindowOwnerPID as String] as? Int) != pid,
                  ((info[kCGWindowAlpha as String] as? Double) ?? 1) > 0.01,
                  let dict = info[kCGWindowBounds as String] as? NSDictionary,
                  let r = CGRect(dictionaryRepresentation: dict as CFDictionary),
                  r.width > 40, r.height > 40
            else { return nil }
            return CGRect(x: r.minX, y: primaryHeight - r.maxY, width: r.width, height: r.height)
        }
    }
}
