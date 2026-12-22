import AppKit
import ColorPalette
import TelegramTheme
import ThemeSettings
import LoomAppKit; import FoundationUtils; import Colors
import XCTest

final class ChatPresentationTests: XCTestCase {
    func testServiceGlyphsKeepSeparateLazyCacheEntries() {
        let shape = LoomRaster.image(in: CGSize(width: 9, height: 9).bounds, scale: System.backingScale, flipped: false, space: deviceColorSpace, draw: { [size = CGSize(width: 9, height: 9)] context in
            context.clear(size.bounds)
            context.setFillColor(CGColor(gray: 1, alpha: 1))
            context.fill(CGRect(x: 2, y: 3, width: 3, height: 4))
        })!
        let asset = NSImage(cgImage: shape, size: shape.backingSize)
        var requests: [TelegramThemeImage] = []
        TelegramThemeHooks.install(TelegramThemeHooks(image: {
            requests.append($0)
            return LoomImage(asset)
        },
            icons: generateIcons(from:bubbled:),
            setDefaultTheme: { _ in }, liteMode: { .standart }, darkAppearance: { theme }))
        let presentation = generateTheme(palette: dayClassicPalette, cloudTheme: nil, bubbled: true, fontSize: 13, wallpaper: ThemeWallpaper())
        let chat = presentation.chat
        let requestsBeforeDrawing = requests.count
        let share = chat.serviceIcon(.share, theme: presentation)
        let reply = chat.serviceIcon(.replySwipe, theme: presentation)
        let inline = chat.serviceIcon(.actionShare, theme: presentation)
        XCTAssertNotIdentical(share, reply)
        XCTAssertNotEqual(share.dataProvider?.data as Data?, reply.dataProvider?.data as Data?)
        XCTAssertIdentical(chat.serviceIcon(.share, theme: presentation), share)
        XCTAssertIdentical(chat.serviceIcon(.replySwipe, theme: presentation), reply)
        XCTAssertIdentical(chat.serviceIcon(.actionShare, theme: presentation), inline)
        XCTAssertEqual(Array(requests.dropFirst(requestsBeforeDrawing)), [TelegramThemeImage.iconChannelShare, .iconChannelShare, .iconInlineBotShare].filter { TelegramVectorIcons.image(named: $0.rawValue) == nil })

        let media = ChatMediaPresentation.make(theme: presentation)
        XCTAssertFalse(media.isIncoming)
        XCTAssertFalse(media.isBubble)
        XCTAssertEqual(media.waveformForeground, presentation.colors.waveformForeground)
        XCTAssertIdentical(media.playThumb, presentation.icons[.chatMusicPlay])
    }
}
