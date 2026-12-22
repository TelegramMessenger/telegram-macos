import Cocoa
import XCTest
import LoomAppKit; import FoundationUtils; import Colors
import ColorPalette
import InAppSettings
import LoomCore
import Postbox
import TelegramCore
import TelegramTheme
import InstantPageRendering
@testable import InstantPageUI

final class InstantPageBlockQuoteTests: XCTestCase {
    override func setUp() {
        super.setUp()
        _ = NSApplication.shared
        let image = NSImage(size: NSMakeSize(16, 16), flipped: false, drawingHandler: { _ in true })
        TelegramThemeHooks.install(TelegramThemeHooks(image: { _ in image }, icons: { generateIcons(from: $0, bubbled: $1) }, setDefaultTheme: { _ in }, liteMode: { .standart }, darkAppearance: { theme }))
        let presentation = generateTheme(palette: dayClassicPalette, cloudTheme: nil, bubbled: false, fontSize: 13, wallpaper: .init(), liquidGlass: false)
        telegramUpdateTheme(presentation, window: nil, animated: false)
    }

    private func builtBlocks(quoting quoteBlocks: [InstantPageBlock]) -> [LoomRecord] {
        let page = InstantPage(blocks: [.blockQuote(blocks: quoteBlocks, caption: .empty, collapsed: nil)], media: [:], isComplete: true, rtl: false, url: "", views: nil)
        let content = TelegramMediaWebpageLoadedContent(url: "", displayUrl: "", hash: 0, type: nil, websiteName: nil, title: nil, text: nil, embedUrl: nil, embedType: nil, embedSize: nil, duration: nil, author: nil, isMediaLargeByDefault: nil, imageIsVideoCover: false, image: nil, file: nil, story: nil, attributes: [], instantPage: page)
        let document = InstantPageDocumentBuilder(
            webPage: TelegramMediaWebpage(webpageId: MediaId(namespace: 0, id: 0), content: .Loaded(content)),
            pageTheme: instantPageThemeForType(.light, settings: InstantViewAppearance.defaultSettings),
            appTheme: theme,
            boundingWidth: 320,
            storedDetails: [:],
            initialAnchor: "",
            savedScrollBlockId: "",
            savedScrollOffset: 0,
            highlightVersion: 0
        ).build()
        guard case let .record(fields) = document.record, case let .list(blocks)? = fields["blocks"] else { return [] }
        return blocks.compactMap { block in
            if case let .record(dict) = block {
                return dict
            }
            return nil
        }
    }

    func testListAndNestedQuoteInsideQuoteAreKept() {
        let blocks = builtBlocks(quoting: [
            .paragraph(.plain("Steps:")),
            .list(items: [.text(.plain("first"), nil, nil), .text(.plain("second"), nil, nil)], ordered: false),
            .blockQuote(blocks: [.paragraph(.plain("nested"))], caption: .empty, collapsed: nil)
        ])
        XCTAssertEqual(blocks.map { $0["kind"]?.asString }, ["text", "listItem", "listItem", "blockQuote"])
        XCTAssertEqual(blocks.map { $0["embedDepth"]?.isTruthy }, [true, true, true, true])
    }

    func testTextOnlyQuoteStaysOneBlock() {
        let blocks = builtBlocks(quoting: [.paragraph(.plain("one")), .paragraph(.plain("two"))])
        XCTAssertEqual(blocks.map { $0["kind"]?.asString }, ["blockQuote"])
    }
}
