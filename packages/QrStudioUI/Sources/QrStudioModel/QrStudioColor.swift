import Foundation

package struct QrStudioColor: Equatable {
    package var r, g, b: CGFloat

    package init(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat) {
        self.r = r; self.g = g; self.b = b
    }

    package init(rgb: UInt32) {
        self.init(CGFloat((rgb >> 16) & 0xff) / 255, CGFloat((rgb >> 8) & 0xff) / 255, CGFloat(rgb & 0xff) / 255)
    }

    package init(h: CGFloat, s: CGFloat, l: CGFloat) {
        guard s > 0 else { self.init(l, l, l); return }
        let q = l < 0.5 ? l * (1 + s) : l + s - l * s
        let p = 2 * l - q
        func channel(_ t0: CGFloat) -> CGFloat {
            let t = t0 < 0 ? t0 + 1 : (t0 > 1 ? t0 - 1 : t0)
            if t < 1 / 6 { return p + (q - p) * 6 * t }
            if t < 1 / 2 { return q }
            if t < 2 / 3 { return p + (q - p) * (2 / 3 - t) * 6 }
            return p
        }
        self.init(channel(h + 1 / 3), channel(h), channel(h - 1 / 3))
    }

    package static func mix(_ x: QrStudioColor, _ y: QrStudioColor, _ t: CGFloat) -> QrStudioColor {
        QrStudioColor(x.r + (y.r - x.r) * t, x.g + (y.g - x.g) * t, x.b + (y.b - x.b) * t)
    }

    private static func linear(_ c: CGFloat) -> CGFloat {
        c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
    }

    package var hsl: (h: CGFloat, s: CGFloat, l: CGFloat) {
        let mx = max(r, g, b), mn = min(r, g, b), l = (mx + mn) / 2
        guard mx > mn else { return (0, 0, l) }
        let d = mx - mn
        let s = l > 0.5 ? d / (2 - mx - mn) : d / (mx + mn)
        let h: CGFloat = mx == r ? (g - b) / d + (g < b ? 6 : 0) : (mx == g ? (b - r) / d + 2 : (r - g) / d + 4)
        return (h / 6, s, l)
    }

    package var luminance: CGFloat {
        0.2126 * Self.linear(r) + 0.7152 * Self.linear(g) + 0.0722 * Self.linear(b)
    }

    package var ink: QrStudioColor {
        let (L0, a0, b0) = oklab
        let chroma = (a0 * a0 + b0 * b0).squareRoot()
        let hue = atan2(b0, a0)
        let relative = min(1, chroma / max(Self.maxChroma(L0, hue), 1e-6))
        let target = min(0.2, max(0.06, luminance))
        func at(_ L: CGFloat) -> QrStudioColor { QrStudioColor(lightness: L, chroma: relative * Self.maxChroma(L, hue), hue: hue) }
        var lo: CGFloat = 0.15, hi: CGFloat = max(L0, 0.3)
        for _ in 0 ..< 26 {
            let mid = (lo + hi) / 2
            if at(mid).luminance > target { hi = mid } else { lo = mid }
        }
        return at((lo + hi) / 2)
    }

    package var oklab: (CGFloat, CGFloat, CGFloat) {
        let lr = Self.linear(r), lg = Self.linear(g), lb = Self.linear(b)
        let l = cbrt(0.4122214708 * lr + 0.5363325363 * lg + 0.0514459929 * lb)
        let m = cbrt(0.2119034982 * lr + 0.6806995451 * lg + 0.1073969566 * lb)
        let s = cbrt(0.0883024619 * lr + 0.2817188376 * lg + 0.6299787005 * lb)
        return (0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * s,
                1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s,
                0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s)
    }

    private static func linearRGB(_ L: CGFloat, _ a: CGFloat, _ b: CGFloat) -> (CGFloat, CGFloat, CGFloat) {
        let l = pow(L + 0.3963377774 * a + 0.2158037573 * b, 3)
        let m = pow(L - 0.1055613458 * a - 0.0638541728 * b, 3)
        let s = pow(L - 0.0894841775 * a - 1.2914855480 * b, 3)
        return (4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s,
                -1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s,
                -0.0041960863 * l - 0.7034186147 * m + 1.7076147010 * s)
    }

    package init(oklab L: CGFloat, _ a: CGFloat, _ b: CGFloat) {
        func gamma(_ c: CGFloat) -> CGFloat {
            let x = min(max(c, 0), 1)
            return x <= 0.0031308 ? 12.92 * x : 1.055 * pow(x, 1 / 2.4) - 0.055
        }
        let (lr, lg, lb) = Self.linearRGB(L, a, b)
        self.init(gamma(lr), gamma(lg), gamma(lb))
    }

    package init(lightness L: CGFloat, chroma: CGFloat, hue: CGFloat) {
        self.init(oklab: L, chroma * cos(hue), chroma * sin(hue))
    }

    package static func maxChroma(_ L: CGFloat, _ hue: CGFloat) -> CGFloat {
        var lo: CGFloat = 0, hi: CGFloat = 0.45
        let e: CGFloat = 1e-4
        for _ in 0 ..< 20 {
            let mid = (lo + hi) / 2
            let (r, g, b) = linearRGB(L, mid * cos(hue), mid * sin(hue))
            if r >= -e, r <= 1 + e, g >= -e, g <= 1 + e, b >= -e, b <= 1 + e { lo = mid } else { hi = mid }
        }
        return lo
    }

    package static func mixLab(_ x: QrStudioColor, _ y: QrStudioColor, _ t: CGFloat) -> QrStudioColor {
        let p = x.oklab, q = y.oklab
        return QrStudioColor(oklab: p.0 + (q.0 - p.0) * t, p.1 + (q.1 - p.1) * t, p.2 + (q.2 - p.2) * t)
    }

    package static func ink(center: QrStudioColor, edge: QrStudioColor) -> QrStudioColor {
        mixLab(center, edge, 0.72).ink
    }

    package var pastel: QrStudioColor {
        let (h, s, _) = hsl
        return QrStudioColor(h: h, s: min(s, 0.8), l: 0.8)
    }

    package var rgb: UInt32 {
        func channel(_ v: CGFloat) -> UInt32 { UInt32((min(max(v, 0), 1) * 255).rounded()) }
        return (channel(r) << 16) | (channel(g) << 8) | channel(b)
    }

    package var hex: String { String(format: "#%06x", self.rgb) }
}

package enum QrStudioPaletteId: Hashable {
    case color(Int32)
    case backdrop(Int32)

    package init?(key: String) {
        guard let value = Int32(key.dropFirst(2)) else { return nil }
        switch key.prefix(2) {
        case "b:": self = .backdrop(value)
        case "c:": self = .color(value)
        default: return nil
        }
    }
}

package struct QrStudioPalette: Equatable {
    package let id: QrStudioPaletteId?
    package let name: String
    package let colors: [QrStudioColor]
    package let ink: QrStudioColor

    private static func build(id: QrStudioPaletteId, name: String, center: QrStudioColor, edge: QrStudioColor, pattern: QrStudioColor, text: QrStudioColor, ink: QrStudioColor) -> QrStudioPalette {
        let mix = QrStudioColor.mix
        let corner = mix(center, edge, 0.85)
        let low = mix(edge, pattern, 0.12)
        return QrStudioPalette(id: id, name: name, colors: [
            corner, mix(center, edge, 0.35), corner,
            mix(center, edge, 0.5), mix(center, text, 0.1), mix(center, edge, 0.5),
            low, mix(center, edge, 0.62), low,
        ], ink: ink)
    }

    package static func profile(id: Int32, center: UInt32, edge: UInt32) -> QrStudioPalette {
        let c = QrStudioColor(rgb: center), e = QrStudioColor(rgb: edge)
        return build(id: .color(id), name: "profile-\(id)-\(c.rgb)-\(e.rgb)", center: c, edge: e, pattern: QrStudioColor.mix(e, QrStudioColor(0, 0, 0), 0.45), text: QrStudioColor(1, 1, 1), ink: QrStudioColor.ink(center: c, edge: e))
    }

    package static func backdrop(id: Int32, center: UInt32, edge: UInt32, pattern: UInt32, text: UInt32) -> QrStudioPalette {
        let c = QrStudioColor(rgb: center), e = QrStudioColor(rgb: edge)
        let ink = id == blackBackdropId ? QrStudioColor(0.02, 0.02, 0.025) : QrStudioColor.ink(center: c, edge: e)
        return build(id: .backdrop(id), name: "backdrop-\(id)-\(c.rgb)-\(e.rgb)", center: c, edge: e, pattern: QrStudioColor(rgb: pattern), text: QrStudioColor(rgb: text), ink: ink)
    }

    package static let blackBackdropId: Int32 = 0
    package static let fallback = QrStudioPalette.backdrop(id: blackBackdropId, center: 0x363738, edge: 0x0e0f0f, pattern: 0x6c6868, text: 0x8c8f91)
}

package func qrStudioMeshPixels(colors: [QrStudioColor], width: Int, height: Int, circularMask: Bool) -> [UInt8] {
    guard colors.count == 9, width > 1, height > 1 else { return [] }
    var pixels = [UInt8](repeating: circularMask ? 0 : 255, count: width * height * 4)
    let radius = CGFloat(width) / 2.0
    for y in 0 ..< height {
        let v = CGFloat(y) / CGFloat(height - 1) * 2.0
        let r0 = min(Int(v), 1)
        let tv = v - CGFloat(r0)
        let fv = tv * tv * (3.0 - 2.0 * tv)
        for x in 0 ..< width {
            let alpha: CGFloat
            if circularMask {
                let dx = CGFloat(x) + 0.5 - radius
                let dy = CGFloat(y) + 0.5 - radius
                alpha = min(max(radius - (dx * dx + dy * dy).squareRoot(), 0.0), 1.0)
                if alpha <= 0.0 { continue }
            } else {
                alpha = 1.0
            }
            let u = CGFloat(x) / CGFloat(width - 1) * 2.0
            let c0 = min(Int(u), 1)
            let tu = u - CGFloat(c0)
            let fu = tu * tu * (3.0 - 2.0 * tu)
            let p00 = colors[r0 * 3 + c0], p10 = colors[r0 * 3 + c0 + 1]
            let p01 = colors[(r0 + 1) * 3 + c0], p11 = colors[(r0 + 1) * 3 + c0 + 1]
            func mix(_ a: CGFloat, _ b: CGFloat, _ c: CGFloat, _ d: CGFloat) -> UInt8 {
                let top = a + (b - a) * fu
                let bottom = c + (d - c) * fu
                return UInt8(min(max((top + (bottom - top) * fv) * alpha * 255.0, 0.0), 255.0))
            }
            let i = (y * width + x) * 4
            pixels[i] = mix(p00.r, p10.r, p01.r, p11.r)
            pixels[i + 1] = mix(p00.g, p10.g, p01.g, p11.g)
            pixels[i + 2] = mix(p00.b, p10.b, p01.b, p11.b)
            if circularMask { pixels[i + 3] = UInt8(alpha * 255.0) }
        }
    }
    return pixels
}

package func qrStudioSwatchPixels(colors: [QrStudioColor], side: Int) -> [UInt8] {
    qrStudioMeshPixels(colors: colors, width: side, height: side, circularMask: true)
}
