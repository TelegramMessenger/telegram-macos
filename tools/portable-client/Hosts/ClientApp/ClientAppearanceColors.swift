import ColorPalette
import Colors
import Foundation
import LoomCore
import PlatformServices

enum ClientAppearanceColors {
    static func hex(_ color: PlatformColor) -> String {
        let argb = color.argb
        return String(format: "#%06x%02x", argb & 0xffffff, argb >> 24)
    }

    static func colors(_ palette: ColorPalette) -> [String: String] {
        var result = palette.documentColors.mapValues(hex)
        for (name, color) in ["modalDim": PlatformColor(0x000000).withAlphaComponent(0.6), "modalContainer": palette.background, "modalBorder": palette.grayText.withAlphaComponent(0.1)] { result[name] = hex(color) }
        let extra = [("bubbleBackground_outgoing", palette.bubbleBackground_outgoing.first ?? palette.accent), ("listSelectionText", palette.listSelectionText), ("listSelectionGrayText", palette.listSelectionGrayText)]
        for (name, color) in palette.namedColors + extra {
            result["palette." + name] = hex(color)
            if result[name] == nil { result[name] = hex(color) }
        }
        return result
    }

    static func thumbnail(_ palette: ColorPalette) -> Value {
        func ink(_ color: PlatformColor) -> Value { .string(hex(color)) }
        return ["chatBackground": ink(palette.chatBackground), "accent": ink(palette.accent), "gray": ink(palette.grayText), "incoming": ink(palette.bubbleBackground_incoming),
                "outgoing": .list(palette.bubbleBackground_outgoing.map(ink)), "green": ink(palette.peerAvatarGreenTop), "violet": ink(palette.peerAvatarVioletTop)]
    }
}
