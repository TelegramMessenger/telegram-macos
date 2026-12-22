import Foundation
import ColorPalette
import LoomCore
import LoomTelegram
import LoomUI
import TelegramTheme
import Colors

public func themeThumbnailPalette(_ palette: ColorPalette) -> Value {
    func ink(_ color: PlatformColor) -> Value { .string(LoomColorHex.clampedSRGB(color)) }
    return .record([
        "chatBackground": ink(palette.chatBackground), "accent": ink(palette.accent), "gray": ink(palette.grayText),
        "incoming": ink(palette.bubbleBackground_incoming), "outgoing": .list(palette.bubbleBackground_outgoing.map(ink)),
        "green": ink(palette.peerAvatarGreenTop), "violet": ink(palette.peerAvatarVioletTop)
    ])
}

public final class LoomClosureImageSource: LoomImageSource {
    private let prefix: String
    private let resolve: (String) -> LoomPixelImage?
    public init(prefix: String, _ resolve: @escaping (String) -> LoomPixelImage?) { self.prefix = prefix; self.resolve = resolve }
    public func handles(_ name: String) -> Bool { name.hasPrefix(prefix) }
    public func loadImage(_ name: String, size _: CGSize, scale _: CGFloat, update: @escaping (LoomPixelImage?, Bool) -> Void) -> LoomImageRequest? {
        update(resolve(name), false)
        return nil
    }
}

public enum LoomImageButton {
    public static func makeContext(for presentation: PresentationTheme?) -> LoomUIContext {
        if let telegram = presentation as? TelegramPresentationTheme, let base = InputDataUIHooks.shared.loomEnvironment(telegram)?.context {
            return base
        }
        return LoomUIContext(theme: presentation?.colors.isDark == true ? .dark : .light, localize: { $0 })
    }
}
