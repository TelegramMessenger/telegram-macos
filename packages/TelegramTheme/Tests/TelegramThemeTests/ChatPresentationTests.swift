import Foundation
import ColorPalette
import TelegramTheme
import ThemeSettings
import FoundationUtils; import Colors
import LoomApp
import XCTest

final class ChatPresentationTests: ThemeInkTestCase {
    #if !os(macOS)
    override class var ink: ThemeInkBackend { ThemeInkBackend(lopsidedPictures: true) }
    #endif

    func testServiceGlyphsKeepSeparateLazyCacheEntries() {
        let presentation = generateTheme(palette: dayClassicPalette, cloudTheme: nil, bubbled: true, fontSize: 13, wallpaper: ThemeWallpaper())
        let chat = presentation.chat
        let share = chat.serviceIcon(.share, theme: presentation)
        let reply = chat.serviceIcon(.replySwipe, theme: presentation)
        let inline = chat.serviceIcon(.actionShare, theme: presentation)
        XCTAssertNotIdentical(share, reply)
        XCTAssertNotEqual(bytes(share), bytes(reply))
        XCTAssertIdentical(chat.serviceIcon(.share, theme: presentation), share)
        XCTAssertIdentical(chat.serviceIcon(.replySwipe, theme: presentation), reply)
        XCTAssertIdentical(chat.serviceIcon(.actionShare, theme: presentation), inline)

        let media = ChatMediaPresentation.make(theme: presentation)
        XCTAssertFalse(media.isIncoming)
        XCTAssertFalse(media.isBubble)
        XCTAssertEqual(media.waveformForeground, presentation.colors.waveformForeground)
        XCTAssertIdentical(media.playThumb, presentation.icons[.chatMusicPlay])
    }

    func testASkinShowsBubbleLinksWithoutALine() {
        defer { MessageBubbleStyle.apply(.standard) }
        let palette = PaletteFile.patched(dayClassicPalette, hexColors: ["linkBubble_outgoing": "#000000", "textBubble_outgoing": "#000000"])
        let chat = TelegramChatColors(palette, true)
        XCTAssertTrue(chat.bubble(true, true).strokeLinks)
        MessageBubbleStyle.apply(MessageBubbleStyle(tokens: ["bubbleLinkUnderline": 0], tail: nil))
        XCTAssertFalse(chat.bubble(true, true).strokeLinks)
        XCTAssertTrue(chat.bubble(false, true).strokeLinks)
    }

    func testASkinGivesCodeInABubbleItsOwnColour() {
        defer { MessageBubbleStyle.apply(.standard) }
        let palette = PaletteFile.patched(dayClassicPalette, hexColors: ["textBubble_incoming": "#000000", "monospacedCodeBubble_incoming": "#4E7391", "monospacedPreBubble_outgoing": "#459866"])
        let chat = TelegramChatColors(palette, true)
        XCTAssertEqual(chat.bubble(true, true).monospacedCode, chat.bubble(true, true).text)
        MessageBubbleStyle.apply(MessageBubbleStyle(tokens: ["bubbleCodeColor": 1], tail: nil))
        XCTAssertEqual(chat.bubble(true, true).monospacedCode, palette.monospacedCodeBubble_incoming)
        XCTAssertEqual(chat.bubble(false, true).monospacedPre, palette.monospacedPreBubble_outgoing)
        XCTAssertEqual(chat.bubble(true, false).monospacedCode, palette.monospacedCode)
    }

    private func bytes(_ image: LoomPixelImage) -> Data? {
        #if canImport(AppKit)
        return image.dataProvider?.data as Data?
        #else
        return Data(image.pixels)
        #endif
    }
}
