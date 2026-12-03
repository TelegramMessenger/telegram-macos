import Cocoa
import ColorPalette

public enum SettingsAgentThemeTint: String {
    case neutral
    case soft
    case rich
}

struct AgentOKLCH: Equatable {
    var l: CGFloat
    var c: CGFloat
    var h: CGFloat

    init(l: CGFloat, c: CGFloat, h: CGFloat) {
        self.l = l
        self.c = c
        self.h = h
    }

    init(rgb: UInt32) {
        func linear(_ value: UInt32) -> CGFloat {
            let c = CGFloat(value & 0xFF) / 255
            return c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
        }
        let r = linear(rgb >> 16), g = linear(rgb >> 8), b = linear(rgb)
        let lms = (cbrt(0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b),
                   cbrt(0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b),
                   cbrt(0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b))
        let lightness = 0.2104542553 * lms.0 + 0.7936177850 * lms.1 - 0.0040720468 * lms.2
        let a = 1.9779984951 * lms.0 - 2.4285922050 * lms.1 + 0.4505937099 * lms.2
        let bb = 0.0259040371 * lms.0 + 0.7827717662 * lms.1 - 0.8086757660 * lms.2
        var hue = atan2(bb, a) * 180 / .pi
        if hue < 0 {
            hue += 360
        }
        self.init(l: lightness, c: sqrt(a * a + bb * bb), h: hue)
    }

    private func linearRGB() -> (CGFloat, CGFloat, CGFloat) {
        let a = c * cos(h * .pi / 180), b = c * sin(h * .pi / 180)
        let l3 = pow(l + 0.3963377774 * a + 0.2158037573 * b, 3)
        let m3 = pow(l - 0.1055613458 * a - 0.0638541728 * b, 3)
        let s3 = pow(l - 0.0894841775 * a - 1.2914855480 * b, 3)
        return (4.0767416621 * l3 - 3.3077115913 * m3 + 0.2309699292 * s3,
                -1.2684380046 * l3 + 2.6097574011 * m3 - 0.3413193965 * s3,
                -0.0041960863 * l3 - 0.7034186147 * m3 + 1.7076147010 * s3)
    }

    private var inGamut: Bool {
        let (r, g, b) = linearRGB()
        let range: ClosedRange<CGFloat> = -0.0005 ... 1.0005
        return range.contains(r) && range.contains(g) && range.contains(b)
    }

    var rgb: UInt32 {
        var value = self
        value.l = min(max(value.l, 0), 1)
        var low: CGFloat = 0, high = value.c
        if !value.inGamut {
            for _ in 0 ..< 24 {
                value.c = (low + high) / 2
                if value.inGamut {
                    low = value.c
                } else {
                    high = value.c
                }
            }
            value.c = low
        }
        let (r, g, b) = value.linearRGB()
        func encode(_ c: CGFloat) -> UInt32 {
            let clamped = min(max(c, 0), 1)
            let gamma = clamped <= 0.0031308 ? 12.92 * clamped : 1.055 * pow(clamped, 1 / 2.4) - 0.055
            return UInt32((gamma * 255).rounded())
        }
        return encode(r) << 16 | encode(g) << 8 | encode(b)
    }

    func rotated(_ degrees: CGFloat) -> AgentOKLCH {
        var hue = (h + degrees).truncatingRemainder(dividingBy: 360)
        if hue < 0 {
            hue += 360
        }
        return AgentOKLCH(l: l, c: c, h: hue)
    }
}

enum SettingsAgentThemeDesign {
    static func readableAccent(_ accent: UInt32, dark: Bool) -> UInt32 {
        var value = AgentOKLCH(rgb: accent)
        let range: ClosedRange<CGFloat> = dark ? 0.66 ... 0.84 : 0.48 ... 0.64
        value.l = min(max(value.l, range.lowerBound), range.upperBound)
        return value.rgb
    }

    static func bubbles(accent: UInt32, dark: Bool) -> [UInt32] {
        let base = AgentOKLCH(rgb: accent)
        let chroma = min(base.c, dark ? 0.13 : 0.16)
        let lightness: (CGFloat, CGFloat) = dark ? (0.47, 0.41) : (0.60, 0.54)
        return [AgentOKLCH(l: lightness.0, c: chroma, h: base.h).rotated(-8).rgb, AgentOKLCH(l: lightness.1, c: chroma, h: base.h).rotated(10).rgb]
    }

    static func readableBubbles(_ colors: [UInt32]) -> [UInt32] {
        return colors.map { color in
            var value = AgentOKLCH(rgb: color)
            if (0.64 ... 0.82).contains(value.l) {
                value.l = 0.6
                return value.rgb
            }
            return color
        }
    }

    static func wallpaper(accent: UInt32, dark: Bool, tint: SettingsAgentThemeTint) -> [UInt32] {
        let base = AgentOKLCH(rgb: accent)
        let scale: CGFloat = tint == .neutral ? 0.45 : tint == .soft ? 0.8 : 1.15
        let stops: [(CGFloat, CGFloat, CGFloat)] = dark
            ? [(-28, 0.30, 0.055), (-9, 0.24, 0.05), (9, 0.28, 0.065), (28, 0.21, 0.045)]
            : [(-28, 0.93, 0.045), (-9, 0.88, 0.06), (9, 0.91, 0.05), (28, 0.86, 0.065)]
        return stops.map { stop in
            AgentOKLCH(l: stop.1, c: min(stop.2 * scale, base.c), h: base.h).rotated(stop.0).rgb
        }
    }

    static func tinted(_ color: UInt32, hue: CGFloat, level: CGFloat) -> UInt32? {
        let value = AgentOKLCH(rgb: color)
        guard value.c < 0.04, value.l > 0.03, value.l < 0.985 else {
            return nil
        }
        let weight = 0.35 + 0.65 * sin(.pi * value.l)
        return AgentOKLCH(l: value.l, c: level * weight, h: hue).rgb
    }

    static func designed(base: ColorPalette, name: String, accent: UInt32?, bubbles: [UInt32], tint: SettingsAgentThemeTint) -> (text: String, accent: UInt32) {
        let dark = base.isDark
        let accentRGB = accent.map { readableAccent($0, dark: dark) } ?? base.accent.rgb
        var messages = readableBubbles(bubbles)
        if messages.isEmpty, accent != nil, base.parent != .dayClassic {
            messages = self.bubbles(accent: accentRGB, dark: dark)
        }
        let color = PaletteAccentColor(NSColor(rgb: accentRGB), messages.isEmpty ? nil : messages.map { NSColor(rgb: $0) })
        let palette = base.withoutAccentColor().withAccentColor(color, disableTint: !(base.tinted && tint == .rich)).withUpdatedName(name)
        var text = palette.toString
        let officialTint = base.tinted && tint == .rich
        guard tint != .neutral, !officialTint else {
            return (text, accentRGB)
        }
        let level: CGFloat = tint == .soft ? (dark ? 0.016 : 0.012) : (dark ? 0.034 : 0.026)
        let hue = AgentOKLCH(rgb: accentRGB).h
        for property in palette.listProperties() {
            guard let value = palette.colorFromStringVariable(property), let rgb = value.usingColorSpace(.sRGB) else {
                continue
            }
            let packed = UInt32((min(max(rgb.redComponent, 0), 1) * 255).rounded()) << 16 | UInt32((min(max(rgb.greenComponent, 0), 1) * 255).rounded()) << 8 | UInt32((min(max(rgb.blueComponent, 0), 1) * 255).rounded())
            guard let shifted = tinted(packed, hue: hue, level: level) else {
                continue
            }
            let alpha = rgb.alphaComponent < 0.999 ? String(format: ":%.3f", rgb.alphaComponent) : ""
            text += "\(property.dropFirst()) = " + String(format: "#%06x", shifted) + alpha + "\n"
        }
        return (text, accentRGB)
    }
}
