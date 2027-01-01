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

public enum ChatScreenWallpaper {
    public static func make(_ mode: TableBackgroundMode, background: PlatformColor, isDark: Bool, pattern: (LoomImage) -> String) -> LoomRecord {
        let opaque: ([LoomColor]) -> [String] = { $0.map { PlatformColor($0).withAlphaComponent(1).loomSRGBHex } }
        func record(_ colors: [String], rotation: Double = 0, pattern: String = "", size: CGSize? = nil, intensity: Double = 50, invert: Bool = isDark) -> LoomRecord {
            ["colors": .list(colors.map(Value.string)), "rotation": .double(rotation), "pattern": .string(pattern), "patternSize": size.map { [.double($0.width), .double($0.height)] } ?? .null,
             "intensity": .double(intensity), "invert": .bool(invert)]
        }
        switch mode {
        case .plain, .tiled: return record([background.loomSRGBHex])
        case let .color(color): return record(opaque([color]))
        case let .gradient(colors, rotation): return record(opaque(colors), rotation: Double(rotation ?? 0))
        case let .background(image, intensity, colors, rotation):
            let colors = opaque(colors ?? [])
            return record(colors, rotation: Double(rotation ?? 0), pattern: pattern(image), size: image.size, intensity: Double(abs(intensity ?? 50)), invert: isDark || colors.count == 1)
        }
    }
}
