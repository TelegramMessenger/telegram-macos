import Foundation
import Colors
import LoomCore; import PlatformServices

public enum LoomColorComponents {
    private static let rgbShape = LoomShape.builder(["blue", "green", "red"])
    private static let rgbaShape = LoomShape.builder(["alpha", "blue", "green", "red"])

    public static func rgbRecord(_ rgb: PlatformColor) -> Value {
        rgbShape.make(.double(Double(rgb.blueComponent)), .double(Double(rgb.greenComponent)), .double(Double(rgb.redComponent)))
    }

    public static func rgbaRecord(_ rgb: PlatformColor) -> Value {
        rgbaShape.make(.double(Double(rgb.alphaComponent)), .double(Double(rgb.blueComponent)), .double(Double(rgb.greenComponent)), .double(Double(rgb.redComponent)))
    }

    #if os(macOS)
    public static func srgbaRecord(_ color: LoomColor) -> Value {
        rgbaRecord(PlatformColor(color).sRGB)
    }
    #endif

    public static func rgbaList(_ rgb: PlatformColor) -> Value {
        .list([.double(Double(rgb.redComponent)), .double(Double(rgb.greenComponent)), .double(Double(rgb.blueComponent)), .double(Double(rgb.alphaComponent))])
    }

    public static func materialColor(_ value: Value?) -> PlatformColor? {
        func color(_ value: Value?) -> PlatformColor? {
            guard let list = value?.asList, list.count == 4 else { return nil }
            let c = list.map { CGFloat($0.asDouble ?? 0) }
            return PlatformColor(red: c[0], green: c[1], blue: c[2], alpha: c[3])
        }
        guard case let .record(blend)? = value else { return color(value) }
        guard let from = color(blend["from"]), let to = color(blend["to"]),
              let fraction = blend["fraction"]?.asDouble, fraction.isFinite else { return nil }
        return from.blended(withFraction: CGFloat(fraction), of: to)
    }
}
