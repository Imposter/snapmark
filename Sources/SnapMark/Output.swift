import AppKit
import UniformTypeIdentifiers
@preconcurrency import Vision

@MainActor
enum Output {
    static func perform(_ action: OutputAction, image: CGImage, scale: CGFloat, frame: CGRect) {
        switch action {
        case .copy:
            copy(image, scale: scale)
            Toast.show("Copied to clipboard", image: image)
        case .save:
            save(image, scale: scale)
        case .saveAs:
            saveAs(image, scale: scale)
        case .pin:
            PinWindow.pin(image, scale: scale, frame: frame)
        case .ocr:
            recognizeText(in: image)
        case .print:
            printImage(image, scale: scale)
        case .openWith(let app):
            open(image, scale: scale, with: app)
        case .openWithChooser:
            chooseAppAndOpen(image, scale: scale)
        }
    }

    // MARK: Open With

    /// Apps that can open PNGs: the default app first, then the rest alphabetically.
    static func openWithApps() -> (defaultApp: URL?, others: [URL]) {
        let ws = NSWorkspace.shared
        let defaultApp = ws.urlForApplication(toOpen: .png)
        var seen = Set<String>()
        if let d = defaultApp { seen.insert(appName(d)) }
        let others = ws.urlsForApplications(toOpen: .png)
            .filter { $0.path.hasPrefix("/Applications") || $0.path.hasPrefix("/System/Applications") || $0.path.contains("/Applications/") }
            .filter { seen.insert(appName($0)).inserted }
            .sorted { appName($0).localizedCaseInsensitiveCompare(appName($1)) == .orderedAscending }
        return (defaultApp, Array(others.prefix(20)))
    }

    static func appName(_ url: URL) -> String {
        FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
    }

    private static var tempFolder: URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("SnapMark", isDirectory: true)
    }

    /// Writes a throwaway PNG for handing to other apps (Open With).
    private static func writeTemp(_ image: CGImage, scale: CGFloat) -> URL? {
        do {
            try FileManager.default.createDirectory(at: tempFolder, withIntermediateDirectories: true)
            let url = tempFolder.appendingPathComponent(fileName())
            guard let data = encode(image, scale: scale) else { return nil }
            try data.write(to: url, options: .atomic)
            return url
        } catch {
            return nil
        }
    }

    /// Removes Open With hand-off files older than a day.
    static func cleanTempFiles() {
        let fm = FileManager.default
        guard let files = try? fm.contentsOfDirectory(at: tempFolder, includingPropertiesForKeys: [.contentModificationDateKey]) else { return }
        let cutoff = Date().addingTimeInterval(-86_400)
        for f in files {
            let date = (try? f.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
            if date < cutoff { try? fm.removeItem(at: f) }
        }
    }

    static func open(_ image: CGImage, scale: CGFloat, with app: URL?) {
        guard let file = writeTemp(image, scale: scale) else {
            Toast.show("Couldn't prepare screenshot")
            return
        }
        guard let appURL = app ?? NSWorkspace.shared.urlForApplication(toOpen: file) else {
            Toast.show("No app can open PNG images")
            return
        }
        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        NSWorkspace.shared.open([file], withApplicationAt: appURL, configuration: config) { _, error in
            guard let error else { return }
            DispatchQueue.main.async {
                Toast.show("Couldn't open in \(appName(appURL))", subtitle: error.localizedDescription)
            }
        }
    }

    static func chooseAppAndOpen(_ image: CGImage, scale: CGFloat) {
        NSApp.activate(ignoringOtherApps: true)
        let panel = NSOpenPanel()
        panel.title = "Open Screenshot With"
        panel.prompt = "Open"
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.allowedContentTypes = [.application]
        panel.canChooseDirectories = false
        if panel.runModal() == .OK, let app = panel.url {
            open(image, scale: scale, with: app)
        }
    }

    // MARK: Print

    static func printImage(_ image: CGImage, scale: CGFloat) {
        NSApp.activate(ignoringOtherApps: true)
        let size = CGSize(width: CGFloat(image.width) / scale, height: CGFloat(image.height) / scale)
        let view = NSImageView(frame: CGRect(origin: .zero, size: size))
        view.image = NSImage(cgImage: image, size: size)
        view.imageScaling = .scaleProportionallyDown

        let info = NSPrintInfo.shared.copy() as! NSPrintInfo
        info.horizontalPagination = .fit
        info.verticalPagination = .fit
        info.isHorizontallyCentered = true
        info.isVerticallyCentered = true
        info.orientation = size.width > size.height ? .landscape : .portrait
        info.jobDisposition = .spool

        let op = NSPrintOperation(view: view, printInfo: info)
        op.jobTitle = fileName(ext: "png")
        op.showsPrintPanel = true
        op.showsProgressPanel = true
        op.printPanel.options.formUnion([.showsPreview, .showsOrientation, .showsScaling, .showsCopies, .showsPaperSize])
        op.run()
    }

    // MARK: Save hooks

    /// Shared post-save behaviour: optionally copy the path (Flameshot-style), then confirm.
    private static func didSave(_ url: URL, title: String, image: CGImage) {
        var subtitle = url.lastPathComponent
        if Settings.shared.copyPathAfterSave {
            let pb = NSPasteboard.general
            pb.clearContents()
            pb.setString(url.path, forType: .string)
            subtitle = "Path copied · \(url.lastPathComponent)"
        }
        Toast.show(title, subtitle: subtitle, image: image) {
            NSWorkspace.shared.activateFileViewerSelecting([url])
        }
    }

    static func encode(_ image: CGImage, scale: CGFloat, type: UTType = .png) -> Data? {
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(data, type.identifier as CFString, 1, nil) else { return nil }
        var props: [CFString: Any] = [
            kCGImagePropertyDPIWidth: 72 * scale,
            kCGImagePropertyDPIHeight: 72 * scale,
        ]
        if type == .jpeg { props[kCGImageDestinationLossyCompressionQuality] = 0.9 }
        CGImageDestinationAddImage(dest, image, props as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { return nil }
        return data as Data
    }

    static func copy(_ image: CGImage, scale: CGFloat) {
        let size = CGSize(width: CGFloat(image.width) / scale, height: CGFloat(image.height) / scale)
        let nsImage = NSImage(cgImage: image, size: size)
        let item = NSPasteboardItem()
        if let png = encode(image, scale: scale) { item.setData(png, forType: .png) }
        if let tiff = nsImage.tiffRepresentation { item.setData(tiff, forType: .tiff) }
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.writeObjects([item])
    }

    static func fileName(ext: String = "png") -> String {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd 'at' HH.mm.ss"
        return "SnapMark \(f.string(from: Date())).\(ext)"
    }

    static func save(_ image: CGImage, scale: CGFloat) {
        let folder = Settings.shared.saveFolder
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let url = folder.appendingPathComponent(fileName())
            guard let data = encode(image, scale: scale) else { throw CocoaError(.fileWriteUnknown) }
            try data.write(to: url, options: .atomic)
            didSave(url, title: "Saved to \(FileManager.default.displayName(atPath: folder.path))", image: image)
        } catch {
            Toast.show("Couldn't save screenshot", subtitle: error.localizedDescription)
        }
    }

    static func saveAs(_ image: CGImage, scale: CGFloat) {
        NSApp.activate(ignoringOtherApps: true)
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png, .jpeg]
        panel.nameFieldStringValue = fileName()
        panel.directoryURL = Settings.shared.saveFolder
        panel.canCreateDirectories = true
        panel.isExtensionHidden = false
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            MainActor.assumeIsolated {
                let ext = url.pathExtension.lowercased()
                let type: UTType = (ext == "jpg" || ext == "jpeg") ? .jpeg : .png
                do {
                    guard let data = encode(image, scale: scale, type: type) else { throw CocoaError(.fileWriteUnknown) }
                    try data.write(to: url, options: .atomic)
                    didSave(url, title: "Saved", image: image)
                } catch {
                    Toast.show("Couldn't save screenshot", subtitle: error.localizedDescription)
                }
            }
        }
    }

    static func recognizeText(in image: CGImage) {
        let request = VNRecognizeTextRequest { request, _ in
            let lines = (request.results as? [VNRecognizedTextObservation])?
                .compactMap { $0.topCandidates(1).first?.string } ?? []
            DispatchQueue.main.async {
                if lines.isEmpty {
                    Toast.show("No text found", image: image)
                } else {
                    let pb = NSPasteboard.general
                    pb.clearContents()
                    pb.setString(lines.joined(separator: "\n"), forType: .string)
                    Toast.show("Copied text", subtitle: "\(lines.count) line\(lines.count == 1 ? "" : "s") recognized", image: image)
                }
            }
        }
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        request.automaticallyDetectsLanguage = true
        DispatchQueue.global(qos: .userInitiated).async {
            try? VNImageRequestHandler(cgImage: image).perform([request])
        }
    }
}
