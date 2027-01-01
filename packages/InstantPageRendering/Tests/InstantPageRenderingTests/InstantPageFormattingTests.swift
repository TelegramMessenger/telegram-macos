import Colors
import Foundation
import Strings
import LoomCore
import TelegramCore
import XCTest
@testable import InstantPageRendering

final class InstantPageFormattingTests: XCTestCase {
    func testRawMediaAndCreditsHaveDifferentSpacing() {
        let plain = InstantPageCaption(text: .empty, credit: .empty)
        let credit = InstantPageCaption(text: .empty, credit: .plain("Credit"))
        let raw = InstantPageBlock.slideshow(items: [], caption: plain)
        let credited = InstantPageBlock.slideshow(items: [], caption: credit)
        let map = InstantPageBlock.map(latitude: 0, longitude: 0, zoom: 1, dimensions: PixelDimensions(width: 10, height: 10), caption: credit)
        XCTAssertEqual(instantPageV2Spacing(upper: raw, lower: raw), 1)
        XCTAssertEqual(instantPageV2Spacing(upper: raw, lower: .paragraph(.empty)), 9)
        XCTAssertEqual(instantPageV2Spacing(upper: credited, lower: .paragraph(.empty)), 18)
        XCTAssertEqual(instantPageV2Spacing(upper: credited, lower: nil), 6)
        XCTAssertEqual(instantPageV2Spacing(upper: map, lower: nil), 4)
        XCTAssertEqual(instantPageV2Spacing(upper: nil, lower: .thinking(.empty)), 6)
        XCTAssertEqual(instantPageV2Spacing(upper: credited, lower: .unsupported), 4)
    }

    func testBlocksInsideAListItemKeepTheirOwnSpacing() {
        let text = InstantPageBlock.paragraph(.plain("text"))
        let nested = InstantPageBlock.list(items: [.blocks([text], nil, nil)], ordered: false)
        let lines = instantPageTestLayout([.list(items: [.blocks([text, text, nested, text], nil, nil)], ordered: false)]).items.compactMap { if case let .text(item) = $0 { item.frame } else { nil } }
        XCTAssertEqual(zip(lines, lines.dropFirst()).map { ($1.minY - $0.maxY).rounded() }, [8, 8, 8])
    }

    func testHighlightAppliesOnlyColorAndRequiresMatchingSource() {
        let font = LoomFont.systemFont(ofSize: 13)
        let text = InstantPageText(InstantPageSpan(face: .init("let ok", font: font)))
        let color = [(range: NSRange(0..<3), color: PlatformColor(0xff0000))]
        XCTAssertNil(text.highlighting(("var ok", color)))
        let result = text.highlighting(("let ok", color))
        XCTAssertEqual(result?.span(at: 0)?.color, PlatformColor(0xff0000))
        XCTAssertEqual(result?.span(at: 0)?.font, font)
        XCTAssertNil(result?.span(at: 3)?.color)
        XCTAssertEqual(result?.string, "let ok")
    }

    func testInlineFileImageHeightIsAvailableToTableLayout() {
        let id = EngineMedia.Id(namespace: Namespaces.Media.CloudFile, id: 1)
        let file = TelegramMediaFile(fileId: id, partialReference: nil, resource: LocalFileMediaResource(fileId: 1),
                                     previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil,
                                     mimeType: "image/png", size: 25, attributes: [], alternativeRepresentations: [])
        let webpage = TelegramMediaWebpage(webpageId: id, content: .Pending(0, nil))
        let text = instantPageText(.image(id: id, dimensions: PixelDimensions(width: 40, height: 90)), styleStack: InstantPageTextStyleStack())
        let (_, imageHeights, _) = layoutTextItemWithString(text, boundingWidth: 200, offset: .zero, media: [id: .file(file)], webpage: webpage)
        XCTAssertEqual(imageHeights, [90])
    }
}
