public enum PathBlend: String {
    case normal = "Normal", multiply = "Multiply", screen = "Screen", overlay = "Overlay", darken = "Darken", lighten = "Lighten", dodge = "ColorDodge", burn = "ColorBurn", hardLight = "HardLight",
         softLight = "SoftLight", difference = "Difference", exclusion = "Exclusion", hue = "Hue", saturation = "Saturation", color = "Color", luminosity = "Luminosity"

    @inlinable public static func light(_ color: SIMD4<Float>, bgr: Bool = false) -> Float {
        if bgr { return color.x * 0.11 + color.y * 0.59 + color.z * 0.3 }
        return 0.3 * color.x + 0.59 * color.y + 0.11 * color.z
    }

    @inlinable @inline(__always)
    public func mix(_ below: SIMD4<Float>, _ above: SIMD4<Float>, bgr: Bool = false) -> SIMD4<Float> {
        func each(_ change: (Float, Float) -> Float) -> SIMD4<Float> {
            SIMD4(change(below.x, above.x), change(below.y, above.y), change(below.z, above.z), above.w)
        }
        func hard(_ x: Float, _ y: Float) -> Float {
            y <= 0.5 ? 2 * x * y : 1 - 2 * (1 - x) * (1 - y)
        }
        func range(_ c: SIMD4<Float>) -> Float { max(c.x, c.y, c.z) - min(c.x, c.y, c.z) }
        func spread(_ c: SIMD4<Float>, _ width: Float) -> SIMD4<Float> {
            let low = min(c.x, c.y, c.z), size = max(c.x, c.y, c.z) - low
            return size > 0 ? (c - low) * (width / size) : .zero
        }
        func toned(_ color: SIMD4<Float>, like reference: SIMD4<Float>) -> SIMD4<Float> {
            let level = Self.light(reference, bgr: bgr)
            var color = color + (level - Self.light(color, bgr: bgr))
            let low = min(color.x, color.y, color.z), high = max(color.x, color.y, color.z)
            if low < 0 { color = level + (color - level) * (level / (level - low)) }
            if high > 1 { color = level + (color - level) * ((1 - level) / (high - level)) }
            return color
        }
        switch self {
        case .normal: return above
        case .multiply: return below * above
        case .screen: return below + above - below * above
        case .exclusion: return below + above - 2 * below * above
        case .overlay: return each { hard($1, $0) }
        case .hardLight: return each(hard)
        case .darken: return each { min($0, $1) }
        case .lighten: return each { max($0, $1) }
        case .difference: return each { abs($0 - $1) }
        case .dodge: return each { (bgr ? $0 <= 0 : $0 == 0) ? 0 : $1 >= 1 ? 1 : min(1, $0 / (1 - $1)) }
        case .burn: return each { $0 >= 1 ? 1 : $1 <= 0 ? 0 : 1 - min(1, (1 - $0) / $1) }
        case .softLight:
            return each { b, s in
                if s <= 0.5 { return b - (1 - 2 * s) * b * (1 - b) }
                let curve = b <= 0.25 ? ((16 * b - 12) * b + 4) * b : b.squareRoot()
                return b + (2 * s - 1) * (curve - b)
            }
        case .hue: return toned(spread(above, range(below)), like: below)
        case .saturation: return toned(spread(below, range(above)), like: below)
        case .color: return toned(above, like: below)
        case .luminosity: return toned(below, like: above)
        }
    }
}
