import Foundation
import ColorPalette
import TelegramTheme
import ThemeSettings
import LoomUI; import FoundationUtils; import Colors
import LoomCore
import XCTest

final class ChatPresentationTests: XCTestCase {
    #if !os(macOS)
    override func setUp() {
        LoomPictureBackends.current = ThemeInkBackend(lopsidedPictures: true)
    }

    override func tearDown() {
        LoomPictureBackends.current = nil
    }
    #endif

    func testServiceGlyphsKeepSeparateLazyCacheEntries() {
        #if canImport(AppKit)
        let shape = LoomRaster.image(in: CGSize(width: 9, height: 9).bounds, scale: System.backingScale, flipped: false, space: deviceColorSpace, draw: { [size = CGSize(width: 9, height: 9)] context in
            context.clear(size.bounds)
            context.setFillColor(gray: 1, alpha: 1)
            context.fill(CGRect(x: 2, y: 3, width: 3, height: 4))
        })!
        #else
        var drawing = LoomPictureDrawing(size: CGSize(width: 9, height: 9), space: deviceColorSpace)
        drawing.fill(CGRect(x: 2, y: 3, width: 3, height: 4), PlatformColor.white.cgColor)
        let shape = drawing.image()!
        #endif
        let asset = LoomImage(shape, size: shape.backingSize)
        var requests: [TelegramThemeImage] = []
        TelegramThemeHooks.install(TelegramThemeHooks(image: {
            requests.append($0)
            return asset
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
        XCTAssertNotEqual(bytes(share), bytes(reply))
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
    private func bytes(_ image: LoomPixelImage) -> Data? {
        #if canImport(AppKit)
        return image.dataProvider?.data as Data?
        #else
        return Data(image.pixels)
        #endif
    }
}
