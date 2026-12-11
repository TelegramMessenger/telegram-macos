import Cocoa
import XCTest
import TGUIKit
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
        _ = NSApplication.shared
        let image = NSImage(size: NSMakeSize(16, 16), flipped: false, drawingHandler: { _ in true })
        TelegramThemeHooks.install(TelegramThemeHooks(image: { _ in image }, icons: { generateIcons(from: $0, bubbled: $1) }, chatGroupToggleSelected: { generateChatGroupToggleSelected(foregroundColor: $0, backgroundColor: $1) }, chatGroupToggleUnselected: { generateChatGroupToggleUnselected(foregroundColor: $0, backgroundColor: $1) }, setDefaultTheme: { _ in }, liteMode: { .standart }, darkAppearance: { theme }, liveStreamBadgeColor: { .systemRed }))
        let presentation = generateTheme(palette: dayClassicPalette, cloudTheme: nil, bubbled: false, fontSize: 13, wallpaper: .init(), liquidGlass: false)
        telegramUpdateTheme(presentation, window: nil, animated: false)
    }

    private func videoFile(id: Int64, mimeType: String = "video/mp4") -> TelegramMediaFile {
        TelegramMediaFile(fileId: MediaId(namespace: 0, id: id), partialReference: nil, resource: LocalFileMediaResource(fileId: id), previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: mimeType, size: nil, attributes: [.ImageSize(size: PixelDimensions(width: 640, height: 360))], alternativeRepresentations: [])
    }

    private func build(blocks: [InstantPageBlock], files: [TelegramMediaFile]) -> InstantPageBuiltDocument {
        var media: [MediaId: EngineMedia] = [:]
        for file in files {
            media[file.fileId] = .file(file)
        }
        let page = InstantPage(blocks: blocks, media: media, isComplete: true, rtl: false, url: "", views: nil)
        let content = TelegramMediaWebpageLoadedContent(url: "", displayUrl: "", hash: 0, type: nil, websiteName: nil, title: nil, text: nil, embedUrl: nil, embedType: nil, embedSize: nil, duration: nil, author: nil, isMediaLargeByDefault: nil, imageIsVideoCover: false, image: nil, file: nil, story: nil, attributes: [], instantPage: page)
        let webpage = TelegramMediaWebpage(webpageId: MediaId(namespace: 0, id: 0), content: .Loaded(content))
        return InstantPageDocumentBuilder(
            webPage: webpage,
            pageTheme: instantPageThemeForType(.light, settings: InstantViewAppearance.defaultSettings),
            appTheme: theme,
            boundingWidth: 320,
            webEmbedHeights: [:],
            storedDetails: [:],
            initialAnchor: "",
            savedScrollBlockId: "",
            savedScrollOffset: 0,
            highlightVersion: 0,
            audioIconRevision: 0
        ).build()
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
        XCTAssertTrue(document.hostedEmbeds.isEmpty)
        XCTAssertEqual(document.drawnMedia.count, 2)
        let drawn = document.drawnMedia.values.sorted { $0.autoplay && !$1.autoplay }
        XCTAssertEqual(drawn.map(\.role), [.video, .video])
        XCTAssertTrue(drawn[0].autoplay)
        XCTAssertTrue(drawn[0].playsInline)
        XCTAssertFalse(drawn[0].showsPlay)
        XCTAssertFalse(drawn[1].autoplay)
        XCTAssertFalse(drawn[1].playsInline)
        XCTAssertTrue(drawn[1].showsPlay)
        XCTAssertTrue(drawn.allSatisfy { $0.observesStatus && $0.fetches })
        XCTAssertEqual(document.drawnMediaIds.count, 2)
        XCTAssertEqual(Set(document.drawnMediaIds.values), Set(document.drawnMedia.keys.map { "media_\($0)" }))
    }

    func testOnlyAutoplayVideoNamesAnInlineGifLayer() {
        let still = videoFile(id: 1)
        let gif = videoFile(id: 2)
        let document = build(blocks: [
            .video(id: still.fileId, caption: empty(), autoplay: false, loop: false, spoiler: false),
            .video(id: gif.fileId, caption: empty(), autoplay: true, loop: true, spoiler: false)
        ], files: [still, gif])
        let names = document.drawnMedia.compactMap { $0.value.gifName(key: $0.key) }
        XCTAssertEqual(names.count, 1)
        XCTAssertTrue(names[0].hasPrefix(InstantPageDrawnMedia.gifPrefix))
        XCTAssertTrue(names[0].hasSuffix("_2"))
        var tileGifs: [String] = []
        if case let .record(fields) = document.record, case let .list(blocks)? = fields["blocks"] {
            for block in blocks {
                if case let .record(dict) = block, case let .record(tile)? = dict["tile"] {
                    XCTAssertEqual(tile["kind"]?.asString, "video")
                    XCTAssertEqual(tile["native"]?.isTruthy, false)
                    XCTAssertEqual(tile["tappable"]?.isTruthy, true)
                    if let gif = tile["gif"]?.asString, !gif.isEmpty {
                        tileGifs.append(gif)
                    }
                }
            }
        }
        XCTAssertEqual(tileGifs, names)
    }

    func testCollageVideoTilesAreDrawnAndGalleryIndexed() {
        let file = videoFile(id: 3)
        let document = build(blocks: [
            .collage(items: [.video(id: file.fileId, caption: empty(), autoplay: true, loop: true, spoiler: false)], caption: empty())
        ], files: [file])
        XCTAssertTrue(document.hostedEmbeds.isEmpty)
        XCTAssertEqual(document.drawnMedia.count, 1)
        XCTAssertEqual(document.interactiveMedias.count, 1)
        XCTAssertEqual(document.drawnMediaIds[0], "media_\(document.drawnMedia.keys.first ?? "")")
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
