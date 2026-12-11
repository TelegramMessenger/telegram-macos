import Cocoa
import XCTest
import Postbox
import TelegramCore
import InAppSettings
@testable import InstantPageRendering

final class InstantPageRightToLeftListTests: XCTestCase {
    private func layout(_ blocks: [InstantPageBlock], rtl: Bool = false) -> InstantPageV2Layout {
        let page = InstantPage(blocks: blocks, media: [:], isComplete: true, rtl: rtl, url: "", views: nil)
        let content = TelegramMediaWebpageLoadedContent(url: "", displayUrl: "", hash: 0, type: nil, websiteName: nil, title: nil, text: nil, embedUrl: nil, embedType: nil, embedSize: nil, duration: nil, author: nil, isMediaLargeByDefault: nil, imageIsVideoCover: false, image: nil, file: nil, story: nil, attributes: [], instantPage: page)
        let webpage = TelegramMediaWebpage(webpageId: MediaId(namespace: 0, id: 0), content: .Loaded(content))
        let theme = instantPageThemeForType(.light, settings: InstantViewAppearance.defaultSettings)
        return layoutInstantPageV2(webpage: webpage, instantPage: page, boundingWidth: 320, horizontalInset: 0, theme: theme)
    }

    private func markersAndLines(_ layout: InstantPageV2Layout) throws -> [(marker: CGRect, line: CGRect)] {
        let markers = layout.items.compactMap { item -> CGRect? in
            if case let .listMarker(marker) = item { return marker.frame }
            return nil
        }
        let lines = try layout.items.compactMap { item -> CGRect? in
            guard case let .text(text) = item else { return nil }
            let line = try XCTUnwrap(text.textItem.lines.first)
            return text.textItem.alignedLineFrame(line).offsetBy(dx: text.frame.minX, dy: text.frame.minY)
        }
        XCTAssertEqual(markers.count, lines.count)
        return Array(zip(markers, lines)).map { (marker: $0.0, line: $0.1) }
    }

    private func list(_ texts: [String], ordered: Bool = false, asBlocks: Bool = true) -> InstantPageBlock {
        .list(items: texts.map { text in
            asBlocks ? .blocks([.paragraph(.plain(text))], nil, nil) : .text(.plain(text), nil, nil)
        }, ordered: ordered)
    }

    func testHebrewBlockItemsPutTheirMarkersAndTextOnTheRight() throws {
        for ordered in [false, true] {
            let pairs = try markersAndLines(layout([list(["שלום עולם", "פריט שני"], ordered: ordered)]))
            XCTAssertEqual(pairs.count, 2)
            for pair in pairs {
                XCTAssertGreaterThanOrEqual(pair.marker.minX, pair.line.maxX)
                XCTAssertGreaterThan(pair.line.minX, 160)
                XCTAssertGreaterThan(pair.marker.minX, 280)
            }
        }
    }

    func testRightToLeftMessagesMirrorListsOfAnyText() throws {
        let pairs = try markersAndLines(layout([list(["One", "Two"])], rtl: true))
        XCTAssertEqual(pairs.count, 2)
        for pair in pairs {
            XCTAssertGreaterThanOrEqual(pair.marker.minX, pair.line.maxX)
            XCTAssertGreaterThan(pair.marker.minX, 280)
        }
    }

    func testListsTakeTheirDirectionFromTheFirstLetter() throws {
        let pairs = try markersAndLines(layout([list(["English note،", "Say שלום"])]))
        XCTAssertEqual(pairs.count, 2)
        for pair in pairs {
            XCTAssertLessThanOrEqual(pair.marker.maxX, pair.line.minX)
            XCTAssertLessThan(pair.marker.minX, 40)
        }
        let rightToLeft = try markersAndLines(layout([list(["1. שלום", "פריט"])]))
        XCTAssertEqual(rightToLeft.count, 2)
        for pair in rightToLeft {
            XCTAssertGreaterThan(pair.marker.minX, 280)
        }
    }

    func testLeftToRightListsKeepTheirMarkersOnTheLeft() throws {
        for asBlocks in [true, false] {
            let pairs = try markersAndLines(layout([list(["One", "Two"], asBlocks: asBlocks)]))
            XCTAssertEqual(pairs.count, 2)
            for pair in pairs {
                XCTAssertLessThanOrEqual(pair.marker.maxX, pair.line.minX)
                XCTAssertLessThan(pair.marker.minX, 40)
            }
        }
    }
}
