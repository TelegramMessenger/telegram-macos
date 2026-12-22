import LoomCore

public enum LoomMaterialColor: Equatable {
    case solid(SIMD4<Double>)
    case blend(from: SIMD4<Double>, to: SIMD4<Double>, fraction: Double)
}

public enum LoomColorComponents {
    private static let rgbShape = LoomShape.builder(["blue", "green", "red"])
    private static let rgbaShape = LoomShape.builder(["alpha", "blue", "green", "red"])

    public static func rgbRecord(_ rgba: SIMD4<Double>) -> Value {
        rgbShape.make(.double(rgba.z), .double(rgba.y), .double(rgba.x))
    }

    public static func rgbaRecord(_ rgba: SIMD4<Double>) -> Value {
        rgbaShape.make(.double(rgba.w), .double(rgba.z), .double(rgba.y), .double(rgba.x))
    }

    public static func rgbaList(_ rgba: SIMD4<Double>) -> Value {
        .list([.double(rgba.x), .double(rgba.y), .double(rgba.z), .double(rgba.w)])
    }

    public static func material(_ value: Value?) -> LoomMaterialColor? {
        func color(_ value: Value?) -> SIMD4<Double>? {
            guard let list = value?.asList, list.count == 4 else { return nil }
            return SIMD4(list.map { $0.asDouble ?? 0 })
        }
        guard case let .record(blend)? = value else { return color(value).map(LoomMaterialColor.solid) }
        guard let from = color(blend["from"]), let to = color(blend["to"]),
              let fraction = blend["fraction"]?.asDouble, fraction.isFinite else { return nil }
        return .blend(from: from, to: to, fraction: fraction)
    }
}
