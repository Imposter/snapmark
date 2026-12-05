import AppKit
import Carbon.HIToolbox

enum HotkeyPreset: Int, CaseIterable {
    case shiftCmd2 = 0
    case ctrlShiftCmdS
    case f13

    var keyCode: UInt32 {
        switch self {
        case .shiftCmd2: UInt32(kVK_ANSI_2)
        case .ctrlShiftCmdS: UInt32(kVK_ANSI_S)
        case .f13: UInt32(kVK_F13)
        }
    }

    var carbonModifiers: UInt32 {
        switch self {
        case .shiftCmd2: UInt32(cmdKey | shiftKey)
        case .ctrlShiftCmdS: UInt32(cmdKey | shiftKey | controlKey)
        case .f13: 0
        }
    }

    var title: String {
        switch self {
        case .shiftCmd2: "⇧⌘2"
        case .ctrlShiftCmdS: "⌃⇧⌘S"
        case .f13: "F13 / Print Screen"
        }
    }

    var keyEquivalent: String {
        switch self {
        case .shiftCmd2: "2"
        case .ctrlShiftCmdS: "s"
        case .f13: String(Character(UnicodeScalar(NSF13FunctionKey)!))
        }
    }

    var keyEquivalentModifiers: NSEvent.ModifierFlags {
        switch self {
        case .shiftCmd2: [.command, .shift]
        case .ctrlShiftCmdS: [.command, .shift, .control]
        case .f13: []
        }
    }
}

enum Palette {
    static let colors: [NSColor] = ["FF3B30", "FF9500", "FFCC00", "34C759", "0A84FF", "AF52DE", "1C1C1E", "FFFFFF"]
        .compactMap { NSColor(hex: $0) }
}

@MainActor
final class Settings {
    static let shared = Settings()
    private let defaults = UserDefaults.standard

    var saveFolder: URL {
        get {
            if let path = defaults.string(forKey: "saveFolder") {
                return URL(fileURLWithPath: path, isDirectory: true)
            }
            return FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask)[0]
        }
        set { defaults.set(newValue.path, forKey: "saveFolder") }
    }

    var hotkey: HotkeyPreset {
        get { HotkeyPreset(rawValue: defaults.integer(forKey: "hotkey")) ?? .shiftCmd2 }
        set { defaults.set(newValue.rawValue, forKey: "hotkey") }
    }

    var color: NSColor {
        get { NSColor(hex: defaults.string(forKey: "color") ?? "") ?? Palette.colors[0] }
        set { defaults.set(newValue.hexString, forKey: "color") }
    }

    /// Flameshot's "copy file path after save": put the saved file's path on the clipboard.
    var copyPathAfterSave: Bool {
        get { defaults.bool(forKey: "copyPathAfterSave") }
        set { defaults.set(newValue, forKey: "copyPathAfterSave") }
    }

    var strokeWidth: CGFloat {
        get {
            let v = defaults.double(forKey: "strokeWidth")
            return v > 0 ? CGFloat(v) : 4
        }
        set { defaults.set(Double(newValue), forKey: "strokeWidth") }
    }
}

extension NSColor {
    convenience init?(hex: String) {
        var s = hex.trimmingCharacters(in: .whitespaces)
        if s.hasPrefix("#") { s.removeFirst() }
        guard s.count == 6, let v = UInt32(s, radix: 16) else { return nil }
        self.init(srgbRed: CGFloat((v >> 16) & 0xFF) / 255,
                  green: CGFloat((v >> 8) & 0xFF) / 255,
                  blue: CGFloat(v & 0xFF) / 255,
                  alpha: 1)
    }

    private var srgbComponents: (CGFloat, CGFloat, CGFloat) {
        guard let c = usingColorSpace(.sRGB) else { return (1, 0, 0) }
        let clamp = { (v: CGFloat) in min(max(v, 0), 1) }
        return (clamp(c.redComponent), clamp(c.greenComponent), clamp(c.blueComponent))
    }

    var hexString: String {
        let (r, g, b) = srgbComponents
        return String(format: "%02X%02X%02X", Int((r * 255).rounded()), Int((g * 255).rounded()), Int((b * 255).rounded()))
    }

    var luminance: CGFloat {
        let (r, g, b) = srgbComponents
        return 0.299 * r + 0.587 * g + 0.114 * b
    }
}

extension CGRect {
    init(corner a: CGPoint, corner b: CGPoint) {
        self.init(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(b.x - a.x), height: abs(b.y - a.y))
    }
}

/// Debug trace to stderr (visible with `open --stderr <file>` or when run from a terminal) and the unified log.
func trace(_ message: @autoclosure () -> String) {
    let m = message()
    FileHandle.standardError.write(Data("[SnapMark] \(m)\n".utf8))
    NSLog("%@", m)
}
