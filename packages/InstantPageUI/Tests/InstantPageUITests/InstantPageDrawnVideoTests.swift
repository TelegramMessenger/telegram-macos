import Cocoa
import XCTest
import Foundation; import LoomUI; import PlatformServices; import FoundationUtils; import Colors
import ColorPalette
import InAppSettings
import LoomCore
import Postbox
import TelegramCore
import TelegramTheme
import InstantPageRendering
@testable import InstantPageUI

final class InstantPageDrawnVideoTests: XCTestCase {
    override func setUp() {
        super.setUp()
        Self.installTheme()
    }

    static func installTheme() {
        _ = NSApplication.shared
        let image = NSImage(size: NSMakeSize(16, 16), flipped: false, drawingHandler: { _ in true })
        TelegramThemeHooks.install(TelegramThemeHooks(image: { _ in LoomImage(image) }, icons: { generateIcons(from: $0, bubbled: $1) }, setDefaultTheme: { _ in }, liteMode: { .standart }, darkAppearance: { theme }))
        let presentation = generateTheme(palette: dayClassicPalette, cloudTheme: nil, bubbled: false, fontSize: 13, wallpaper: .init(), liquidGlass: false)
        telegramUpdateTheme(presentation, window: nil, animated: false)
    }

    private func videoFile(id: Int64, mimeType: String = "video/mp4") -> TelegramMediaFile {
        TelegramMediaFile(fileId: MediaId(namespace: 0, id: id), partialReference: nil, resource: LocalFileMediaResource(fileId: id), previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: mimeType, size: nil, attributes: [.ImageSize(size: PixelDimensions(width: 640, height: 360))], alternativeRepresentations: [])
    }

    private func build(blocks: [InstantPageBlock], files: [TelegramMediaFile]) -> InstantPageSource {
        let page = InstantPage(blocks: blocks, media: Dictionary(uniqueKeysWithValues: files.map { ($0.fileId, .file($0)) }), isComplete: true, rtl: false, url: "", views: nil)
        return InstantPageSource(page: page, webPage: TelegramMediaWebpage(webpageId: MediaId(namespace: 0, id: 0), content: .Pending(0, nil)))
    }

    private func empty() -> InstantPageCaption {
        InstantPageCaption(text: .empty, credit: .empty)
    }

    func testVideoBlocksAreDrawnTilesWithNoHostedView() {
        let still = videoFile(id: 1)
        let gif = videoFile(id: 2)
        let document = build(blocks: [
            .video(id: still.fileId, caption: empty(), autoplay: false, loop: false, spoiler: false),
            .video(id: gif.fileId, caption: empty(), autoplay: true, loop: true, spoiler: false)
        ], files: [still, gif])
        XCTAssertTrue(document.embeds.isEmpty)
        XCTAssertEqual(document.drawn.count, 2)
        let drawn = document.drawn.values.sorted { $0.autoplay && !$1.autoplay }
        XCTAssertEqual(drawn.map(\.role), [.video, .video])
        XCTAssertTrue(drawn[0].autoplay)
        XCTAssertTrue(drawn[0].playsInline)
        XCTAssertFalse(drawn[0].showsPlay)
        XCTAssertFalse(drawn[1].autoplay)
        XCTAssertFalse(drawn[1].playsInline)
        XCTAssertTrue(drawn[1].showsPlay)
        XCTAssertTrue(drawn.allSatisfy { $0.observesStatus && $0.fetches })
        XCTAssertEqual(document.gallery.map(\.index), [0, 1])
    }

    func testOnlyAutoplayVideoNamesAnInlineGifLayer() {
        let still = videoFile(id: 1)
        let gif = videoFile(id: 2)
        let document = build(blocks: [
            .video(id: still.fileId, caption: empty(), autoplay: false, loop: false, spoiler: false),
            .video(id: gif.fileId, caption: empty(), autoplay: true, loop: true, spoiler: false)
        ], files: [still, gif])
        let names = document.drawn.compactMap { $0.value.gifName(key: $0.key) }
        XCTAssertEqual(names.count, 1)
        XCTAssertTrue(names[0].hasPrefix(InstantPageDrawnMedia.gifPrefix))
        XCTAssertTrue(names[0].hasSuffix("_2"))
        let tiles = document.blocks.compactMap { $0.asRecord?["tile"]?.asRecord }
        XCTAssertEqual(tiles.map { $0["kind"]?.asString }, ["video", "video"])
        let tileGifs = tiles.compactMap { $0["gif"]?.asString }
        XCTAssertEqual(tileGifs, names)
    }

    func testCollageVideoTilesAreDrawnAndGalleryIndexed() {
        let file = videoFile(id: 3)
        let document = build(blocks: [
            .collage(items: [.video(id: file.fileId, caption: empty(), autoplay: true, loop: true, spoiler: false)], caption: empty())
        ], files: [file])
        XCTAssertTrue(document.embeds.isEmpty)
        XCTAssertEqual(document.drawn.count, 1)
        XCTAssertEqual(document.gallery.count, 1)
        guard case let .list(tiles)? = document.blocks.first?.asRecord?["tiles"] else { return XCTFail() }
        XCTAssertEqual(tiles.first?.asRecord?["index"], 0)
    }

    func testDrawnVideoComparesByRoleAutoplayAndMedia() {
        let image = videoFile(id: 4, mimeType: "image/png")
        let webpage = TelegramMediaWebpage(webpageId: MediaId(namespace: 0, id: 0), content: .Pending(0, nil))
        let first = InstantPageDrawnMedia(file: image, autoplay: false, webpage: webpage)
        let second = InstantPageDrawnMedia(file: image, autoplay: false, webpage: webpage)
        let other = InstantPageDrawnMedia(file: image, autoplay: true, webpage: webpage)
        XCTAssertTrue(first.isSame(as: second))
        XCTAssertFalse(first.isSame(as: other))
        XCTAssertNotNil(first.statusResource)
        XCTAssertNil(first.gifName(key: "video_0"))
    }
}
