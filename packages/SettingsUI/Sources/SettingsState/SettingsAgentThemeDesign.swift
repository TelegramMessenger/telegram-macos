import Foundation
import TelegramRust

public enum SettingsAgentThemeTint: String {
    case neutral
    case soft
    case rich
}

public struct SettingsAgentNewTheme: Equatable {
    public let name: String
    public let base: String?
    public let dark: Bool?
    public let accent: UInt32?
    public let bubbles: [UInt32]
    public let tint: SettingsAgentThemeTint
    public let wallpaper: String
    public let colors: [String: UInt32]

    public init(name: String, base: String?, dark: Bool?, accent: UInt32?, bubbles: [UInt32], tint: SettingsAgentThemeTint, wallpaper: String, colors: [String: UInt32]) {
        self.name = name
        self.base = base
        self.dark = dark
        self.accent = accent
        self.bubbles = bubbles
        self.tint = tint
        self.wallpaper = wallpaper
        self.colors = colors
    }
}

package struct SettingsAgentThemeDesign {
    package let accent: UInt32
    package let bubbles: [UInt32]
    package let usePaletteTint: Bool
    package let wallpaper: [UInt32]
    private let flags: UInt64
    private let baseAccent: UInt32
    private let spec: SettingsAgentNewTheme

    package init(_ spec: SettingsAgentNewTheme, baseAccent: @autoclosure () -> UInt32, dark: Bool, classic: Bool, tinted: Bool) {
        self.spec = spec
        let tintCode: UInt64 = spec.tint == .neutral ? 0 : spec.tint == .soft ? 1 : 2
        let flags: UInt64 = (spec.accent != nil ? 1 : 0) | (dark ? 2 : 0) | (classic ? 4 : 0) | (tinted ? 8 : 0) | (tintCode << 4)
        self.flags = flags
        let fallback = spec.accent == nil ? baseAccent() : 0
        self.baseAccent = fallback
        var input = [UInt32](repeating: 0, count: 2 + spec.bubbles.count)
        input[0] = spec.accent ?? 0
        input[1] = fallback
        for index in 0 ..< spec.bubbles.count { input[2 + index] = spec.bubbles[index] }
        var out = [UInt32](repeating: 0, count: 7 + max(2, spec.bubbles.count))
        if telegram_theme_design_plan(flags, input, input.count * 4, &out, out.count * 4) == TELEGRAM_RUST_DONE {
            accent = out[0]
            usePaletteTint = out[1] != 0
            wallpaper = [out[2], out[3], out[4], out[5]]
            let count = Int(out[6])
            bubbles = count > 0 ? Array(out[7 ..< 7 + count]) : []
        } else {
            accent = spec.accent ?? fallback
            usePaletteTint = tinted && spec.tint == .rich
            wallpaper = [0, 0, 0, 0]
            bubbles = spec.bubbles
        }
    }

    package func text<Color>(_ base: String, colors: @autoclosure () -> [(name: String, color: Color)],
                             sRGB: (Color) -> (red: CGFloat, green: CGFloat, blue: CGFloat, alpha: CGFloat)?) -> String {
        var input = [UInt8]()
        func appendU32(_ value: UInt32) {
            input.append(contentsOf: [UInt8(truncatingIfNeeded: value), UInt8(truncatingIfNeeded: value >> 8), UInt8(truncatingIfNeeded: value >> 16), UInt8(truncatingIfNeeded: value >> 24)])
        }
        func appendF64(_ value: Double) {
            let bits = value.bitPattern
            for shift in stride(from: 0, to: 64, by: 8) { input.append(UInt8(truncatingIfNeeded: bits >> shift)) }
        }
        func appendStr(_ text: String) {
            let utf8 = Array(text.utf8)
            appendU32(UInt32(truncatingIfNeeded: utf8.count))
            input.append(contentsOf: utf8)
        }
        appendU32(spec.accent ?? 0)
        appendU32(baseAccent)
        appendStr(base)
        appendU32(UInt32(truncatingIfNeeded: spec.colors.count))
        for (name, color) in spec.colors {
            appendStr(name)
            appendU32(color)
        }
        if spec.tint != .neutral, !usePaletteTint {
            let list = colors()
            appendU32(UInt32(truncatingIfNeeded: list.count))
            for (property, value) in list {
                appendStr(property)
                if let rgb = sRGB(value) {
                    input.append(1)
                    appendF64(Double(rgb.red))
                    appendF64(Double(rgb.green))
                    appendF64(Double(rgb.blue))
                    appendF64(Double(rgb.alpha))
                } else {
                    input.append(0)
                }
            }
        } else {
            appendU32(0)
        }
        guard let raw = telegram_theme_design_text(flags, input, input.count).bytes else { return base }
        return String(decoding: raw, as: UTF8.self)
    }
}
