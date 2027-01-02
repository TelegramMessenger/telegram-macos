import InputDataUI
import InstantPageRendering
import LoomUI
import TelegramCore
import XCTest
@testable import InstantPageUI

final class InstantPageInlineLimitsTests: XCTestCase {
    private final class Account: LoomUIContextProviding {
        let loomUI = LoomUIEnvironment { LoomUIContext(theme: .light, localize: { $0 }) }
        let loomImages: LoomImageSource? = nil
        let loomMedia: LoomNativeControlFactory? = nil
    }

    func testAPageWithoutACutPointKeepsItsDrawingAndCutsAtTheLimit() throws {
        let page = InstantPage(blocks: [.paragraph(.plain("One")), .paragraph(.plain("Two"))], media: [:], isComplete: true, rtl: false, url: "", views: nil)
        let view = try XCTUnwrap(InstantPageInlineView(account: nil)), theme = instantPageThemeForType(.light, settings: .defaultSettings)
        let full = try XCTUnwrap(view.update(page: page, theme: theme, width: 320, limit: nil))
        let clipped = try XCTUnwrap(view.update(page: page, theme: theme, width: 320, limit: 5))
        XCTAssertEqual(clipped.bottom, full.bottom)
        XCTAssertEqual(clipped.cut, 5)
    }

    func testAnOversizedButtonRowKeepsTheLinkAndPhotoOnEitherSide() throws {
        let id = EngineMedia.Id(namespace: 0, id: 9)
        let representation = TelegramMediaImageRepresentation(dimensions: PixelDimensions(width: 640, height: 480), resource: LocalFileMediaResource(fileId: 9), progressiveSizes: [], immediateThumbnailData: nil)
        let image = TelegramMediaImage(imageId: id, representations: [representation], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
        let button = InstantPageButton(text: .plain("Open"), action: .disabled, color: nil)
        let page = InstantPage(blocks: [
            .paragraph(.url(text: .plain("Read more"), url: "https://telegram.org", webpageId: nil)),
            .buttonRow(alignment: .left, buttons: Array(repeating: button, count: 257)),
            .image(id: id, caption: InstantPageCaption(text: .empty, credit: .empty), url: nil, webpageId: nil, spoiler: false)
        ], media: [id: .image(image)], isComplete: true, rtl: false, url: "", views: nil)
        let view = try XCTUnwrap(InstantPageInlineView(account: Account()))
        let result = try XCTUnwrap(view.update(page: page, theme: instantPageThemeForType(.light, settings: .defaultSettings), width: 320, limit: 5))
        XCTAssertGreaterThan(result.height, 240)
        XCTAssertNotNil(view.view.pageRect(id: "shape_0_hit_0"))
        XCTAssertEqual(view.media("0").count, 1)
    }

    func testAMessageOverALimitStillDraws() throws {
        let nested = (0 ..< 130).reduce(InstantPageBlock.paragraph(.plain("Deep"))) { inner, _ in .details(title: .plain("More"), blocks: [inner], expanded: true) }
        let button = InstantPageButton(text: .plain("Open"), action: .disabled, color: nil)
        let cases: [(String, [InstantPageBlock])] = [
            ("formulas", Array(repeating: .formula(latex: "x"), count: 129)), ("latex", [.formula(latex: String(repeating: "x", count: 65537))]),
            ("buttons", [.buttonRow(alignment: .left, buttons: Array(repeating: button, count: 257))]), ("depth", [nested]),
            ("partial", [.paragraph(.plain("Before")), .blockQuote(blocks: [.divider], caption: .empty, collapsed: false)]),
        ]
        let theme = instantPageThemeForType(.light, settings: .defaultSettings)
        for (name, blocks) in cases {
            let view = try XCTUnwrap(InstantPageInlineView(account: Account()))
            let page = InstantPage(blocks: blocks, media: [:], isComplete: true, rtl: false, url: "", views: nil)
            XCTAssertGreaterThan(view.update(page: page, theme: theme, width: 320, limit: nil)?.height ?? 0, 0, name)
        }
    }
}
