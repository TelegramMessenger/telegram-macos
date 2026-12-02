import Cocoa
import TGUIKit
import LoomCore
import LoomUI

final class ChatScreenWallpaperImages: LoomImageSource {
    static let prefix = "chatScreenWallpaper:"
    private var current: (image: NSImage, name: String, cgImage: CGImage?)?
    private var revision = 0

    func name(for image: NSImage) -> String {
        if let current, current.image === image {
            return current.name
        }
        revision += 1
        let name = ChatScreenWallpaperImages.prefix + String(revision)
        current = (image, name, image.cgImage(forProposedRect: nil, context: nil, hints: nil))
        return name
    }

    func handles(_ name: String) -> Bool {
        name.hasPrefix(ChatScreenWallpaperImages.prefix)
    }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        update(current?.name == name ? current?.cgImage : nil, false)
        return nil
    }
}

struct ChatScreenWallpaper: Equatable {
    var colors: [String]
    var rotation: Double
    var pattern: String
    var patternSize: NSSize?
    var intensity: Double
    var invert: Bool

    static func make(_ mode: TableBackgroundMode, background: NSColor, isDark: Bool, pattern: (NSImage) -> String) -> ChatScreenWallpaper {
        let opaque: ([NSColor]) -> [String] = { colors in
            colors.map { $0.withAlphaComponent(1).loomSRGBHex }
        }
        switch mode {
        case .plain, .tiled:
            return ChatScreenWallpaper(colors: [background.loomSRGBHex], rotation: 0, pattern: "", patternSize: nil, intensity: 50, invert: isDark)
        case let .color(color):
            return ChatScreenWallpaper(colors: opaque([color]), rotation: 0, pattern: "", patternSize: nil, intensity: 50, invert: isDark)
        case let .gradient(colors, rotation):
            return ChatScreenWallpaper(colors: opaque(colors), rotation: Double(rotation ?? 0), pattern: "", patternSize: nil, intensity: 50, invert: isDark)
        case let .background(image, intensity, colors, rotation, _):
            let colors = opaque(colors ?? [])
            return ChatScreenWallpaper(colors: colors, rotation: Double(rotation ?? 0), pattern: pattern(image), patternSize: image.size, intensity: Double(abs(intensity ?? 50)), invert: isDark || colors.count == 1)
        }
    }

    func value(_ rect: NSRect) -> Value {
        .record(LoomRecord([
            "x": .double(Double(rect.minX)),
            "y": .double(Double(rect.minY)),
            "w": .double(Double(max(0, rect.width))),
            "h": .double(Double(max(0, rect.height))),
            "colors": .list(colors.map { .string($0) }),
            "rotation": .double(rotation),
            "pattern": .string(pattern),
            "patternSize": patternSize.map { Value.list([.double(Double($0.width)), .double(Double($0.height))]) } ?? Value.null,
            "intensity": .double(intensity),
            "invert": .bool(invert),
        ]))
    }
}
