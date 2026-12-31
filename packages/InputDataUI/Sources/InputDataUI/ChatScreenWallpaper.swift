import Foundation
import Colors
import LoomApp; import LoomCore
import LoomUI

public final class ChatScreenWallpaperImages: LoomImageSource {
    public init() {}
    public static let prefix = "chatScreenWallpaper:"
    private var current: (image: LoomImage, name: String, cgImage: LoomPixelImage?)?
    private var revision = 0

    public func name(for image: LoomImage) -> String {
        if let current, current.image == image { return current.name }
        revision += 1
        let name = Self.prefix + String(revision)
        current = (image, name, image.cgImage)
        return name
    }

    public func handles(_ name: String) -> Bool { name.hasPrefix(Self.prefix) }

    public func loadImage(_ name: String, size _: CGSize, scale _: CGFloat, update: @escaping (LoomPixelImage?, Bool) -> Void) -> LoomImageRequest? {
        update(current?.name == name ? current?.cgImage : nil, false)
        return nil
    }
}

public struct ChatScreenWallpaper: Equatable {
    public var colors: [String]
    public var rotation: Double
    public var pattern: String
    public var patternSize: NSSize?
    public var intensity: Double
    public var invert: Bool

    public static func make(_ mode: TableBackgroundMode, background: PlatformColor, isDark: Bool, pattern: (LoomImage) -> String) -> ChatScreenWallpaper {
        let opaque: ([LoomColor]) -> [String] = { $0.map { PlatformColor($0).withAlphaComponent(1).loomSRGBHex } }
        switch mode {
        case .plain, .tiled: return ChatScreenWallpaper(colors: [background.loomSRGBHex], rotation: 0, pattern: "", patternSize: nil, intensity: 50, invert: isDark)
        case let .color(color): return ChatScreenWallpaper(colors: opaque([color]), rotation: 0, pattern: "", patternSize: nil, intensity: 50, invert: isDark)
        case let .gradient(colors, rotation): return ChatScreenWallpaper(colors: opaque(colors), rotation: Double(rotation ?? 0), pattern: "", patternSize: nil, intensity: 50, invert: isDark)
        case let .background(image, intensity, colors, rotation):
            let colors = opaque(colors ?? [])
            return ChatScreenWallpaper(colors: colors, rotation: Double(rotation ?? 0), pattern: pattern(image), patternSize: image.size, intensity: Double(abs(intensity ?? 50)), invert: isDark || colors.count == 1)
        }
    }

    public func value(_ rect: NSRect? = nil) -> Value {
        .record(LoomRecord([
            "x": rect.map { .double($0.minX) } ?? .null, "y": rect.map { .double($0.minY) } ?? .null,
            "w": rect.map { .double(max(0, $0.width)) } ?? .null, "h": rect.map { .double(max(0, $0.height)) } ?? .null,
            "colors": .list(colors.map(Value.string)), "rotation": .double(rotation), "pattern": .string(pattern),
            "patternSize": patternSize.map { .list([.double(Double($0.width)), .double(Double($0.height))]) } ?? .null,
            "intensity": .double(intensity), "invert": .bool(invert),
        ]))
    }
}
