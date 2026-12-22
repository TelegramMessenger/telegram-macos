import XCTest
import Colors
import PlatformServices
@testable import ColorPalette

final class PalettePublicInitTests: XCTestCase {
    func testThePublicInitializerPutsEveryArgumentUnderItsOwnKeyAndNormalizesLikeAnImport() {
        var seed: UInt32 = 0x9e3779b9
        let c: [PlatformColor] = PaletteColor.all.map { _ in
            seed = seed &* 1664525 &+ 1013904223
            return PlatformColor(seed >> 8, seed & 0x80 == 0 ? 1 : 0.4)
        }
        let palette = ColorPalette(
            isNative: false, isDark: true, tinted: false, name: "Public", parent: .nightAccent, wallpaper: .none, copyright: "Test", accentList: [],
            basicAccent: c[0], background: c[1], text: c[2], grayText: c[3], link: c[4], accent: c[5], redUI: c[6], greenUI: c[7],
            blackTransparent: c[8], grayTransparent: c[9], grayUI: c[10], darkGrayText: c[11], accentSelect: c[12], selectText: c[13], border: c[14],
            grayBackground: c[15], grayForeground: c[16], grayIcon: c[17], accentIcon: c[18], badgeMuted: c[19], badge: c[20], indicatorColor: c[21],
            selectMessage: c[22], monospacedPre: c[23], monospacedCode: c[24], monospacedPreBubble_incoming: c[25],
            monospacedPreBubble_outgoing: c[26], monospacedCodeBubble_incoming: c[27], monospacedCodeBubble_outgoing: c[28],
            selectTextBubble_incoming: c[29], selectTextBubble_outgoing: c[30], bubbleBackground_incoming: c[31],
            bubbleBackground_outgoing: [c[0], c[1]], bubbleBorder_incoming: c[32], bubbleBorder_outgoing: c[33], grayTextBubble_incoming: c[34],
            grayTextBubble_outgoing: c[35], grayIconBubble_incoming: c[36], grayIconBubble_outgoing: c[37], accentIconBubble_incoming: c[38],
            accentIconBubble_outgoing: c[39], linkBubble_incoming: c[40], linkBubble_outgoing: c[41], textBubble_incoming: c[42],
            textBubble_outgoing: c[43], selectMessageBubble: c[44], fileActivityBackground: c[45], fileActivityForeground: c[46],
            fileActivityBackgroundBubble_incoming: c[47], fileActivityBackgroundBubble_outgoing: c[48], fileActivityForegroundBubble_incoming: c[49],
            fileActivityForegroundBubble_outgoing: c[50], waveformBackground: c[51], waveformForeground: c[52],
            waveformBackgroundBubble_incoming: c[53], waveformBackgroundBubble_outgoing: c[54], waveformForegroundBubble_incoming: c[55],
            waveformForegroundBubble_outgoing: c[56], webPreviewActivity: c[57], webPreviewActivityBubble_incoming: c[58],
            webPreviewActivityBubble_outgoing: c[59], redBubble_incoming: c[60], redBubble_outgoing: c[61], greenBubble_incoming: c[62],
            greenBubble_outgoing: c[63], chatReplyTitle: c[64], chatReplyTextEnabled: c[65], chatReplyTextDisabled: c[66],
            chatReplyTitleBubble_incoming: c[67], chatReplyTitleBubble_outgoing: c[68], chatReplyTextEnabledBubble_incoming: c[69],
            chatReplyTextEnabledBubble_outgoing: c[70], chatReplyTextDisabledBubble_incoming: c[71], chatReplyTextDisabledBubble_outgoing: c[72],
            groupPeerNameRed: c[73], groupPeerNameOrange: c[74], groupPeerNameViolet: c[75], groupPeerNameGreen: c[76], groupPeerNameCyan: c[77],
            groupPeerNameLightBlue: c[78], groupPeerNameBlue: c[79], peerAvatarRedTop: c[80], peerAvatarRedBottom: c[81], peerAvatarOrangeTop: c[82],
            peerAvatarOrangeBottom: c[83], peerAvatarVioletTop: c[84], peerAvatarVioletBottom: c[85], peerAvatarGreenTop: c[86],
            peerAvatarGreenBottom: c[87], peerAvatarCyanTop: c[88], peerAvatarCyanBottom: c[89], peerAvatarBlueTop: c[90],
            peerAvatarBlueBottom: c[91], peerAvatarPinkTop: c[92], peerAvatarPinkBottom: c[93], bubbleBackgroundHighlight_incoming: c[94],
            bubbleBackgroundHighlight_outgoing: c[95], chatDateActive: c[96], chatDateText: c[97], revealAction_neutral1_background: c[98],
            revealAction_neutral1_foreground: c[99], revealAction_neutral2_background: c[100], revealAction_neutral2_foreground: c[101],
            revealAction_destructive_background: c[102], revealAction_destructive_foreground: c[103], revealAction_constructive_background: c[104],
            revealAction_constructive_foreground: c[105], revealAction_accent_background: c[106], revealAction_accent_foreground: c[107],
            revealAction_warning_background: c[108], revealAction_warning_foreground: c[109], revealAction_inactive_background: c[110],
            revealAction_inactive_foreground: c[111], chatBackground: c[112], listBackground: c[113], listGrayText: c[114], grayHighlight: c[115],
            focusAnimationColor: c[116], premium: c[117], vibrant: c[118]
        )
        let info = PaletteInfo(isNative: false, isDark: true, tinted: false, name: "Public", parent: .nightAccent, wallpaper: .none, copyright: "Test", accentList: [])
        let expected = ColorPalette(normalizing: info, colors: c, outgoing: [c[0], c[1]])
        XCTAssertEqual(Set(c.map(\.argb)).count, c.count)
        for key in PaletteColor.all {
            XCTAssertEqual(palette[key].argb, expected[key].argb, key.stringValue)
        }
        XCTAssertEqual(palette.bubbleBackground_outgoing.map(\.argb), expected.bubbleBackground_outgoing.map(\.argb))
        XCTAssertEqual(palette.colorSignature, expected.colorSignature)
        XCTAssertTrue(palette.isValueEqual(to: expected))
        XCTAssertEqual(palette.badge.alphaComponent, max(0.6, c[PaletteColor.badge.rawValue].alphaComponent), accuracy: 0.0001)
        XCTAssertEqual(palette.text.alphaComponent, 1, accuracy: 0.0001)
    }
}
