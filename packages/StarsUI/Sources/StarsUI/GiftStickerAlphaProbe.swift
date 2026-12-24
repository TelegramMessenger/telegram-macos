import Foundation; import PlatformServices

enum GiftStickerAlphaProbe {
    static func drawsSomething(_ image: PlatformImage) -> Bool {
        guard let pixels = image.pixels(width: 16, height: 16) else { return true }
        return pixels.premultipliedRGBA.enumerated().contains { $0.offset % 4 == 3 && $0.element > 0 }
    }
}
