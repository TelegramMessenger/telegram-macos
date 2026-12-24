import ColorPalette
import Colors
import Foundation
import LoomCore
import PlatformServices

enum ClientAppearanceColors {
    private static let premiumGradient: [PlatformColor] = [PlatformColor(0x6b93ff), PlatformColor(0x976fff), PlatformColor(0xe46ace)]

    static func hex(_ color: PlatformColor) -> String {
        let argb = color.argb
        return String(format: "#%06x%02x", argb & 0xffffff, argb >> 24)
    }

    static func colors(_ palette: ColorPalette) -> [String: String] {
        var result = tokens(palette).mapValues(hex)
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

    private static func tokens(_ colors: ColorPalette) -> [String: PlatformColor] {
        func system(_ color: PlatformSystemColor) -> PlatformColor { Platform.current.application.systemColor(color, appearance: colors.appearance) }
        return [
            "text": colors.text, "secondary": colors.grayText, "listGray": colors.listGrayText, "muted": colors.listGrayText, "darkGrayText": colors.darkGrayText, "accent": colors.accent,
            "linkBubble_incoming": colors.linkBubble_incoming, "linkBubble_outgoing": colors.linkBubble_outgoing, "selectMessageBubble": colors.selectMessageBubble,
            "accentText": colors.underSelectedColor, "premiumAccent": premiumGradient[1], "background": colors.listBackground, "groupedBackground": colors.listBackground, "card": colors.background,
            "elevatedBackground": colors.elevatedBackground,
            "modalDim": PlatformColor(0x000000).withAlphaComponent(0.6), "modalContainer": colors.background, "modalBorder": colors.grayText.withAlphaComponent(0.1),
            "chatBadge": colors.badge, "chatBadgeMuted": colors.badgeMuted, "badgeOnAccent": colors.accent.sRGB.lightness > 0.8 ? .black : .white,
            "chatListBannerPress": colors.grayForeground.withAlphaComponent(0.1), "pickerSearch": colors.vibrant.blended(withFraction: 0.1, of: PlatformColor(0x000000)),
            "surface": colors.grayBackground, "separator": colors.border, "track": colors.grayForeground, "progressTrack": colors.grayUI,
            "disabledTrack": colors.grayTransparent, "highlight": colors.grayHighlight, "red": colors.redUI, "green": colors.greenUI, "link": colors.link, "selection": colors.selectText, "focus": colors.focusAnimationColor,
            "grayIcon": colors.grayIcon, "accentIcon": colors.accentIcon, "indicator": colors.indicatorColor, "accentSelect": colors.accentSelect,
            "listSelection": colors.listSelectionBackground, "listSelectionText": colors.listSelectionText, "listSelectionGray": colors.listSelectionGrayText,
            "chatBadgeSelected": colors.hasSubtleListSelection ? colors.badge : colors.underSelectedColor, "chatBadgeSelectedText": colors.hasSubtleListSelection ? colors.background : colors.accentSelect, "chatBadgeMutedIcon": colors.parent.isMonochrome ? colors.text : colors.background,
            "chatHolderSelected": colors.hasSubtleListSelection ? colors.grayText.withAlphaComponent(0.15) : colors.underSelectedColor, "chatHolderSelectedText": colors.hasSubtleListSelection ? colors.grayText : colors.accentSelect,
            "chatTagSelected": colors.hasSubtleListSelection ? colors.grayForeground : colors.underSelectedColor, "chatTagSelectedText": colors.hasSubtleListSelection ? colors.text : colors.accentSelect,
            "chatPillSelected": colors.hasSubtleListSelection ? colors.accent : colors.underSelectedColor, "chatPillSelectedText": colors.hasSubtleListSelection ? colors.underSelectedColor : colors.accentSelect,
            "listSelectionBadge": colors.hasSubtleListSelection ? colors.accent : colors.underSelectedColor, "listSelectionBadgeText": colors.hasSubtleListSelection ? colors.underSelectedColor : colors.accent,
            "peerAvatarBlueTop": colors.peerAvatarBlueTop, "peerAvatarBlueBottom": colors.peerAvatarBlueBottom,
            "peerAvatarRedTop": colors.peerAvatarRedTop, "peerAvatarRedBottom": colors.peerAvatarRedBottom, "peerAvatarOrangeTop": colors.peerAvatarOrangeTop, "peerAvatarOrangeBottom": colors.peerAvatarOrangeBottom,
            "peerAvatarVioletTop": colors.peerAvatarVioletTop, "peerAvatarVioletBottom": colors.peerAvatarVioletBottom, "peerAvatarGreenTop": colors.peerAvatarGreenTop, "peerAvatarGreenBottom": colors.peerAvatarGreenBottom,
            "peerAvatarCyanTop": colors.peerAvatarCyanTop, "peerAvatarCyanBottom": colors.peerAvatarCyanBottom, "peerAvatarPinkTop": colors.peerAvatarPinkTop, "peerAvatarPinkBottom": colors.peerAvatarPinkBottom,
            "peerNameRed": colors.groupPeerNameRed, "peerNameOrange": colors.groupPeerNameOrange, "peerNameViolet": colors.groupPeerNameViolet, "peerNameGreen": colors.groupPeerNameGreen,
            "peerNameCyan": colors.groupPeerNameCyan, "peerNameLightBlue": colors.groupPeerNameLightBlue, "peerNameBlue": colors.groupPeerNameBlue,
            "premiumViolet": premiumGradient[1], "darkenedGreen": colors.greenUI.darker(), "surfaceDarker": colors.grayBackground.darker(), "cardLighter": colors.background.lighter(),
            "accentHighlight": colors.accent.highlighted, "avatarOrange": colors.peerAvatarOrangeBottom, "avatarViolet": colors.peerAvatarVioletBottom,
            "premiumGradientStart": premiumGradient[0], "premiumGradientEnd": premiumGradient[2],
            "white": .white, "black": .black, "clear": .clear, "gray": colors.grayText, "blue": colors.accent,
            "orange": PlatformColor(0xff9500), "purple": PlatformColor(0xaf52de), "pink": PlatformColor(0xff2d55),
            "indigo": PlatformColor(0x5856d6), "teal": PlatformColor(0x30b0c7), "yellow": PlatformColor(0xffcc00),
            "chartLightBlue": PlatformColor(0x5ac8fa), "chartBlue": PlatformColor(0x3478f6), "chartGreen": PlatformColor(0x34c759),
            "systemBlue": system(.blue), "systemTeal": system(.teal), "systemOrange": system(.orange),
            "systemYellow": system(.yellow),
        ]
    }
}
