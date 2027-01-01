import Foundation
import ColorPalette
import LoomApp
import LoomTelegram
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
