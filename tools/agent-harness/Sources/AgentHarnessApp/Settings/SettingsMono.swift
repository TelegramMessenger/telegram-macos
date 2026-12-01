import AppKit
import ColorPalette
import TGUIKit

enum SettingsMono {
    static let darkName = "Dictator Mono Dark"
    static let lightName = "Dictator Mono Light"
    static let dark = nightAccentPalette.monochrome()
    static let light = dayClassicPalette.monochrome()
}

private extension ColorPalette {
    func monochrome() -> ColorPalette {
        let isDark = self.isDark
        let ink = isDark ? NSColor(0xffffff) : NSColor(0x000000)
        let accentHue = self.accent.hsv.0
        func mono(_ color: NSColor) -> NSColor {
            let (hue, saturation, brightness) = color.hsv
            let alpha = color.alpha
            if saturation < 0.1 {
                return color
            }
            if saturation > 0.35, brightness > 0.4, abs(hue - accentHue) < 0.09 {
                return ink.withAlphaComponent(alpha)
            }
            if saturation > 0.45, brightness > 0.45, hue < 0.05 || hue > 0.93 || (hue > 0.25 && hue < 0.47) {
                return color
            }
            var level = brightness * (1 - saturation * 0.45)
            if isDark, level < 0.3 {
                level *= 0.55
            }
            return NSColor(white: level, alpha: alpha).usingColorSpace(.deviceRGB) ?? color
        }
        return ColorPalette(
            isNative: self.isNative,
            isDark: isDark,
            tinted: false,
            name: isDark ? SettingsMono.darkName : SettingsMono.lightName,
            parent: self.parent,
            wallpaper: self.wallpaper,
            copyright: self.copyright,
            accentList: self.accentList,
            basicAccent: self.basicAccent,
            background: isDark ? NSColor(0x121212) : NSColor(0xffffff),
            text: ink,
            grayText: isDark ? NSColor(0x8a8a8a) : NSColor(0x7a7a7a),
            link: ink,
            accent: ink,
            redUI: self.redUI,
            greenUI: self.greenUI,
            blackTransparent: mono(self.blackTransparent),
            grayTransparent: mono(self.grayTransparent),
            grayUI: mono(self.grayUI),
            darkGrayText: mono(self.darkGrayText),
            accentSelect: ink,
            selectText: mono(self.selectText),
            border: isDark ? NSColor(0x262626) : NSColor(0xe3e3e3),
            grayBackground: isDark ? NSColor(0x1f1f1f) : NSColor(0xefefef),
            grayForeground: isDark ? NSColor(0x3a3a3a) : NSColor(0xc8c8c8),
            grayIcon: isDark ? NSColor(0x8a8a8a) : NSColor(0x7a7a7a),
            accentIcon: ink,
            badgeMuted: mono(self.badgeMuted),
            badge: mono(self.badge),
            indicatorColor: mono(self.indicatorColor),
            selectMessage: mono(self.selectMessage),
            monospacedPre: mono(self.monospacedPre),
            monospacedCode: mono(self.monospacedCode),
            monospacedPreBubble_incoming: mono(self.monospacedPreBubble_incoming),
            monospacedPreBubble_outgoing: mono(self.monospacedPreBubble_outgoing),
            monospacedCodeBubble_incoming: mono(self.monospacedCodeBubble_incoming),
            monospacedCodeBubble_outgoing: mono(self.monospacedCodeBubble_outgoing),
            selectTextBubble_incoming: mono(self.selectTextBubble_incoming),
            selectTextBubble_outgoing: mono(self.selectTextBubble_outgoing),
            bubbleBackground_incoming: mono(self.bubbleBackground_incoming),
            bubbleBackground_outgoing: self.bubbleBackground_outgoing.map(mono),
            bubbleBorder_incoming: mono(self.bubbleBorder_incoming),
            bubbleBorder_outgoing: mono(self.bubbleBorder_outgoing),
            grayTextBubble_incoming: mono(self.grayTextBubble_incoming),
            grayTextBubble_outgoing: mono(self.grayTextBubble_outgoing),
            grayIconBubble_incoming: mono(self.grayIconBubble_incoming),
            grayIconBubble_outgoing: mono(self.grayIconBubble_outgoing),
            accentIconBubble_incoming: mono(self.accentIconBubble_incoming),
            accentIconBubble_outgoing: mono(self.accentIconBubble_outgoing),
            linkBubble_incoming: mono(self.linkBubble_incoming),
            linkBubble_outgoing: mono(self.linkBubble_outgoing),
            textBubble_incoming: mono(self.textBubble_incoming),
            textBubble_outgoing: mono(self.textBubble_outgoing),
            selectMessageBubble: mono(self.selectMessageBubble),
            fileActivityBackground: mono(self.fileActivityBackground),
            fileActivityForeground: mono(self.fileActivityForeground),
            fileActivityBackgroundBubble_incoming: mono(self.fileActivityBackgroundBubble_incoming),
            fileActivityBackgroundBubble_outgoing: mono(self.fileActivityBackgroundBubble_outgoing),
            fileActivityForegroundBubble_incoming: mono(self.fileActivityForegroundBubble_incoming),
            fileActivityForegroundBubble_outgoing: mono(self.fileActivityForegroundBubble_outgoing),
            waveformBackground: mono(self.waveformBackground),
            waveformForeground: mono(self.waveformForeground),
            waveformBackgroundBubble_incoming: mono(self.waveformBackgroundBubble_incoming),
            waveformBackgroundBubble_outgoing: mono(self.waveformBackgroundBubble_outgoing),
            waveformForegroundBubble_incoming: mono(self.waveformForegroundBubble_incoming),
            waveformForegroundBubble_outgoing: mono(self.waveformForegroundBubble_outgoing),
            webPreviewActivity: mono(self.webPreviewActivity),
            webPreviewActivityBubble_incoming: mono(self.webPreviewActivityBubble_incoming),
            webPreviewActivityBubble_outgoing: mono(self.webPreviewActivityBubble_outgoing),
            redBubble_incoming: mono(self.redBubble_incoming),
            redBubble_outgoing: mono(self.redBubble_outgoing),
            greenBubble_incoming: mono(self.greenBubble_incoming),
            greenBubble_outgoing: mono(self.greenBubble_outgoing),
            chatReplyTitle: mono(self.chatReplyTitle),
            chatReplyTextEnabled: mono(self.chatReplyTextEnabled),
            chatReplyTextDisabled: mono(self.chatReplyTextDisabled),
            chatReplyTitleBubble_incoming: mono(self.chatReplyTitleBubble_incoming),
            chatReplyTitleBubble_outgoing: mono(self.chatReplyTitleBubble_outgoing),
            chatReplyTextEnabledBubble_incoming: mono(self.chatReplyTextEnabledBubble_incoming),
            chatReplyTextEnabledBubble_outgoing: mono(self.chatReplyTextEnabledBubble_outgoing),
            chatReplyTextDisabledBubble_incoming: mono(self.chatReplyTextDisabledBubble_incoming),
            chatReplyTextDisabledBubble_outgoing: mono(self.chatReplyTextDisabledBubble_outgoing),
            groupPeerNameRed: mono(self.groupPeerNameRed),
            groupPeerNameOrange: mono(self.groupPeerNameOrange),
            groupPeerNameViolet: mono(self.groupPeerNameViolet),
            groupPeerNameGreen: mono(self.groupPeerNameGreen),
            groupPeerNameCyan: mono(self.groupPeerNameCyan),
            groupPeerNameLightBlue: mono(self.groupPeerNameLightBlue),
            groupPeerNameBlue: mono(self.groupPeerNameBlue),
            peerAvatarRedTop: mono(self.peerAvatarRedTop),
            peerAvatarRedBottom: mono(self.peerAvatarRedBottom),
            peerAvatarOrangeTop: mono(self.peerAvatarOrangeTop),
            peerAvatarOrangeBottom: mono(self.peerAvatarOrangeBottom),
            peerAvatarVioletTop: mono(self.peerAvatarVioletTop),
            peerAvatarVioletBottom: mono(self.peerAvatarVioletBottom),
            peerAvatarGreenTop: mono(self.peerAvatarGreenTop),
            peerAvatarGreenBottom: mono(self.peerAvatarGreenBottom),
            peerAvatarCyanTop: mono(self.peerAvatarCyanTop),
            peerAvatarCyanBottom: mono(self.peerAvatarCyanBottom),
            peerAvatarBlueTop: mono(self.peerAvatarBlueTop),
            peerAvatarBlueBottom: mono(self.peerAvatarBlueBottom),
            peerAvatarPinkTop: mono(self.peerAvatarPinkTop),
            peerAvatarPinkBottom: mono(self.peerAvatarPinkBottom),
            bubbleBackgroundHighlight_incoming: mono(self.bubbleBackgroundHighlight_incoming),
            bubbleBackgroundHighlight_outgoing: mono(self.bubbleBackgroundHighlight_outgoing),
            chatDateActive: mono(self.chatDateActive),
            chatDateText: mono(self.chatDateText),
            revealAction_neutral1_background: mono(self.revealAction_neutral1_background),
            revealAction_neutral1_foreground: mono(self.revealAction_neutral1_foreground),
            revealAction_neutral2_background: mono(self.revealAction_neutral2_background),
            revealAction_neutral2_foreground: mono(self.revealAction_neutral2_foreground),
            revealAction_destructive_background: mono(self.revealAction_destructive_background),
            revealAction_destructive_foreground: mono(self.revealAction_destructive_foreground),
            revealAction_constructive_background: mono(self.revealAction_constructive_background),
            revealAction_constructive_foreground: mono(self.revealAction_constructive_foreground),
            revealAction_accent_background: mono(self.revealAction_accent_background),
            revealAction_accent_foreground: mono(self.revealAction_accent_foreground),
            revealAction_warning_background: mono(self.revealAction_warning_background),
            revealAction_warning_foreground: mono(self.revealAction_warning_foreground),
            revealAction_inactive_background: mono(self.revealAction_inactive_background),
            revealAction_inactive_foreground: mono(self.revealAction_inactive_foreground),
            chatBackground: mono(self.chatBackground),
            listBackground: isDark ? NSColor(0x000000) : NSColor(0xf3f3f3),
            listGrayText: mono(self.listGrayText),
            grayHighlight: mono(self.grayHighlight),
            focusAnimationColor: mono(self.focusAnimationColor),
            premium: mono(self.premium),
            vibrant: mono(self.vibrant)
        )
    }
}
