import PathRaster

enum SvgBlend: String {
    case normal, multiply, screen, overlay, darken, lighten
    case dodge = "color-dodge", burn = "color-burn", hard = "hard-light", soft = "soft-light"
    case difference, exclusion, hue, saturation, color, luminosity

    init?(_ text: SvgText) { self.init(rawValue: String(decoding: text.prefix(16), as: UTF8.self).lowercased()) }

    func mixed(_ top: SIMD4<Float>, over back: SIMD4<Float>) -> SIMD4<Float> {
        guard self != .normal, top.w > 0, back.w > 0 else { return top + back * (1 - top.w) }
        var both = mode.mix(back / back.w, top / top.w, bgr: true)
        both.w = 1
        return top * (1 - back.w) + back * (1 - top.w) + both * (top.w * back.w)
    }

    private var mode: PathBlend {
        switch self {
        case .normal: return .normal
        case .multiply: return .multiply
        case .screen: return .screen
        case .overlay: return .overlay
        case .darken: return .darken
        case .lighten: return .lighten
        case .dodge: return .dodge
        case .burn: return .burn
        case .hard: return .hardLight
        case .soft: return .softLight
        case .difference: return .difference
        case .exclusion: return .exclusion
        case .hue: return .hue
        case .saturation: return .saturation
        case .color: return .color
        case .luminosity: return .luminosity
        }
    }
}
