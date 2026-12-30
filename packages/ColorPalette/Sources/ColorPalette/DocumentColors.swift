import Colors
import PlatformServices

public extension ColorPalette {
    static let premiumGradient = [PlatformColor(rgb: 0x6B93FF), PlatformColor(rgb: 0x976FFF), PlatformColor(rgb: 0xE46ACE)]

    var documentColors: [String: PlatformColor] {
        let colors = self
        func system(_ color: PlatformSystemColor) -> PlatformColor { Platform.current.application.systemColor(color, appearance: appearance) }
        return [
            "text": colors.text, "secondary": colors.grayText, "listGray": colors.listGrayText, "muted": colors.listGrayText, "darkGrayText": colors.darkGrayText, "accent": colors.accent,
            "linkBubble_incoming": colors.linkBubble_incoming, "linkBubble_outgoing": colors.linkBubble_outgoing, "selectMessageBubble": colors.selectMessageBubble,
            "accentText": colors.underSelectedColor, "greenText": colors.greenUI.readableInk, "redText": colors.redUI.readableInk, "premiumAccent": Self.premiumGradient[1], "background": colors.listBackground, "groupedBackground": colors.listBackground, "card": colors.background,
            "premium": colors.premium,
            "elevatedBackground": colors.elevatedBackground,
            "chatBadge": colors.badge, "chatBadgeMuted": colors.badgeMuted,
            "chatListBannerPress": colors.grayForeground.withAlphaComponent(0.1), "pickerSearch": colors.vibrant.blended(withFraction: 0.1, of: PlatformColor(0x000000)),
            "surface": colors.grayBackground, "grayBackground": colors.grayBackground, "separator": colors.border, "track": colors.grayForeground, "progressTrack": colors.grayUI,
            "disabledTrack": colors.grayTransparent, "highlight": colors.grayHighlight, "red": colors.redUI, "redUI": colors.redUI, "green": colors.greenUI, "link": colors.link, "selection": colors.selectText, "focus": colors.focusAnimationColor,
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
            "premiumViolet": Self.premiumGradient[1], "darkenedGreen": colors.greenUI.darker(), "surfaceDarker": colors.grayBackground.darker(), "cardLighter": colors.background.lighter(),
            "accentHighlight": colors.accent.highlighted, "avatarOrange": colors.peerAvatarOrangeBottom, "avatarViolet": colors.peerAvatarVioletBottom,
            "premiumGradientStart": Self.premiumGradient[0], "premiumGradientEnd": Self.premiumGradient[2],
            "white": .white, "black": .black, "clear": .clear, "gray": colors.grayText, "blue": colors.accent,
            "orange": PlatformColor(0xff9500), "purple": PlatformColor(0xaf52de), "pink": PlatformColor(0xff2d55),
            "indigo": PlatformColor(0x5856d6), "teal": PlatformColor(0x30b0c7), "yellow": PlatformColor(0xffcc00),
            "chartLightBlue": PlatformColor(0x5ac8fa), "chartBlue": PlatformColor(0x3478f6), "chartGreen": PlatformColor(0x34c759),
            "systemBlue": system(.blue), "systemTeal": system(.teal), "systemOrange": system(.orange),
            "systemYellow": system(.yellow),
            "storyUnreadStart": colors.parent.isMonochrome ? colors.accent : PlatformColor(0x34c76f), "storyUnreadEnd": colors.parent.isMonochrome ? colors.darkGrayText : PlatformColor(0x3da1fd),
            "storyCloseStart": colors.parent.isMonochrome ? colors.darkGrayText : PlatformColor(0x7cd636), "storyCloseEnd": colors.parent.isMonochrome ? colors.accent : PlatformColor(0x26b470),
            "storyLiveStart": colors.parent.isMonochrome ? colors.accent : PlatformColor(0xff3777), "storyLiveEnd": colors.parent.isMonochrome ? colors.accent : PlatformColor(0xff2d55),
            "storyRead": colors.isDark ? colors.grayText.withAlphaComponent(0.5) : PlatformColor(0xd8d8e1),
        ]
    }
}
