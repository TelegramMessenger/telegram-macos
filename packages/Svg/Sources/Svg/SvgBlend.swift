enum SvgBlend: String {
    case normal, multiply, screen, overlay, darken, lighten, difference, exclusion, hue, saturation, color, luminosity
    case dodge = "color-dodge", burn = "color-burn", hard = "hard-light", soft = "soft-light"

    init?(_ text: SvgText) { self.init(rawValue: String(decoding: text.prefix(16), as: UTF8.self).lowercased()) }

    func mixed(_ top: SIMD4<Float>, over back: SIMD4<Float>) -> SIMD4<Float> {
        guard self != .normal, top.w > 0, back.w > 0 else { return top + back * (1 - top.w) }
        var both = mixed(top / top.w, back / back.w)
        both.w = 1
        return top * (1 - back.w) + back * (1 - top.w) + both * (top.w * back.w)
    }

    private func mixed(_ s: SIMD4<Float>, _ b: SIMD4<Float>) -> SIMD4<Float> {
        func each(_ change: (_ s: Float, _ b: Float) -> Float) -> SIMD4<Float> { SIMD4(change(s.x, b.x), change(s.y, b.y), change(s.z, b.z), 1) }
        func hard(_ s: Float, _ b: Float) -> Float { s <= 0.5 ? 2 * s * b : 1 - 2 * (1 - s) * (1 - b) }
        switch self {
        case .normal: return s
        case .multiply: return s * b
        case .screen: return s + b - s * b
        case .overlay: return each { hard($1, $0) }
        case .darken: return each { min($0, $1) }
        case .lighten: return each { max($0, $1) }
        case .difference: return each { abs($0 - $1) }
        case .exclusion: return s + b - 2 * s * b
        case .dodge: return each { $1 <= 0 ? 0 : $0 >= 1 ? 1 : min(1, $1 / (1 - $0)) }
        case .burn: return each { $1 >= 1 ? 1 : $0 <= 0 ? 0 : 1 - min(1, (1 - $1) / $0) }
        case .hard: return each(hard)
        case .soft:
            return each { s, b in
                if s <= 0.5 { return b - (1 - 2 * s) * b * (1 - b) }
                return b + (2 * s - 1) * ((b <= 0.25 ? ((16 * b - 12) * b + 4) * b : b.squareRoot()) - b)
            }
        case .hue: return Self.lit(Self.saturated(s, Self.range(b)), Self.light(b))
        case .saturation: return Self.lit(Self.saturated(b, Self.range(s)), Self.light(b))
        case .color: return Self.lit(s, Self.light(b))
        case .luminosity: return Self.lit(b, Self.light(s))
        }
    }

    private static func light(_ color: SIMD4<Float>) -> Float { color.x * 0.11 + color.y * 0.59 + color.z * 0.3 }
    private static func range(_ color: SIMD4<Float>) -> Float { max(color.x, color.y, color.z) - min(color.x, color.y, color.z) }

    private static func saturated(_ color: SIMD4<Float>, _ range: Float) -> SIMD4<Float> {
        let low = min(color.x, color.y, color.z), old = Self.range(color)
        return old > 0 ? (color - low) * (range / old) : .zero
    }

    private static func lit(_ color: SIMD4<Float>, _ light: Float) -> SIMD4<Float> {
        let color = color + (light - Self.light(color)), low = min(color.x, color.y, color.z), high = max(color.x, color.y, color.z)
        var result = color
        if low < 0 { result = light + (result - light) * (light / (light - low)) }
        if high > 1 { result = light + (result - light) * ((1 - light) / (high - light)) }
        return result
    }
}
