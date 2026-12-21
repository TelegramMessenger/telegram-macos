import Cocoa
import XCTest
import Postbox
import TelegramCore
import InAppSettings
@testable import InstantPageRendering

final class InstantPageCollapsedQuoteTests: XCTestCase {
    func testUnanimatedGroupAppearsWholeAtItsPosition() throws {
        let blocks: [InstantPageBlock] = [
            .paragraph(.plain("Animated body")),
            .paragraph(.plain("Status and links")),
            .divider
        ]
        let encoder = PostboxEncoder()
        encoder.encodeString("footer", forKey: "id")
        encoder.encodeBool(true, forKey: "na")
        encoder.encodeInt64(1, forKey: "s")
        encoder.encodeInt64(3, forKey: "e")
        let group = TypingDraftBlockGroup(decoder: PostboxDecoder(buffer: MemoryBuffer(data: encoder.makeData())))
        let layout = instantPageTestLayout(blocks, draftGroups: [group])
        let map = layout.computeRevealCostMap()
        let body = try XCTUnwrap(map.draftSegments.first)
        XCTAssertGreaterThan(body.cost, 1)
        XCTAssertEqual(layout.items.count, 3)
        XCTAssertEqual(layout.items.map(\.frame), instantPageTestLayout(blocks).items.map(\.frame))
        let before = [body.key: body.cost - 1]
        let atBoundary = [body.key: body.cost]

        let hidden = map.resolvedReveal(revealedCount: 0, layout: layout, draftCursors: before)
        guard case .hidden = hidden[1], case .hidden = hidden[2] else {
            return XCTFail("An unanimated group must wait for the preceding body")
        }
        XCTAssertLessThan(map.revealedItemsMaxY(revealedCount: 0, layout: layout, draftCursors: before), layout.items[1].frame.minY)

        let shown = map.resolvedReveal(revealedCount: 0, layout: layout, draftCursors: atBoundary)
        guard case .full = shown[1], case .full = shown[2] else {
            return XCTFail("All children should appear whole at the group boundary")
        }
        XCTAssertEqual(map.revealedItemsMaxY(revealedCount: 0, layout: layout, draftCursors: atBoundary), layout.items[2].frame.maxY)
    }

    private func details(in layout: InstantPageV2Layout) -> [InstantPageV2DetailsItem] {
        return layout.items.compactMap {
            if case let .details(item) = $0 { return item }
            return nil
        }
    }

    func testCollapsedBlockQuoteRevealsOriginalChildrenAndCaption() throws {
        let quote = InstantPageBlock.blockQuote(blocks: [
            .paragraph(.plain("First paragraph")),
            .paragraph(.plain("Second paragraph")),
            .paragraph(.plain("Third paragraph")),
            .paragraph(.plain("Hidden fourth paragraph"))
        ], caption: .plain("Attribution"), collapsed: true)
        let collapsed = instantPageTestLayout([quote])
        XCTAssertEqual(collapsed.detailsIndices, [0])
        guard case let .blockQuoteDecoration(folded)? = collapsed.items.first,
              case let .text(preview)? = collapsed.items.last else {
            return XCTFail("Expected the folded quote decoration and preview")
        }
        XCTAssertEqual(folded.disclosure?.isExpanded, false)
        XCTAssertEqual(preview.textItem.lines.count, 3)

        let expanded = instantPageTestLayout([quote], toggled: [0])
        guard case let .blockQuoteDecoration(open)? = expanded.items.first else {
            return XCTFail("Expected expanded quote decoration")
        }
        XCTAssertEqual(open.disclosure?.isExpanded, true)
        XCTAssertGreaterThan(expanded.contentSize.height, collapsed.contentSize.height)
        let paragraphs = expanded.items.compactMap { item -> String? in
            guard case let .text(text) = item else { return nil }
            return text.textItem.text.string
        }
        XCTAssertEqual(paragraphs.suffix(2), ["Hidden fourth paragraph", "Attribution"])
    }

    func testNestedCollapsedQuotesReserveDisclosureIndices() {
        let inner = InstantPageBlock.blockQuote(blocks: [.paragraph(.plain("Nested quote"))], caption: .empty, collapsed: true)
        let outer = InstantPageBlock.blockQuote(blocks: [inner], caption: .empty, collapsed: true)
        let following = InstantPageBlock.details(title: .plain("Following disclosure"), blocks: [], expanded: false)
        let blocks = [outer, following]
        XCTAssertEqual(instantPageTestLayout(blocks).detailsIndices, [0, 2])
        XCTAssertEqual(instantPageTestLayout(blocks, toggled: [0]).detailsIndices, [0, 1, 2])
    }

    func testDetailsBodyAppearsAfterExpansion() throws {
        let blocks: [InstantPageBlock] = [.details(title: .plain("Section"), blocks: [.paragraph(.bold(.plain("before quoted passage after")))], expanded: false)]
        let collapsed = instantPageTestLayout(blocks)
        XCTAssertNil(try XCTUnwrap(details(in: collapsed).first).innerLayout)
        let expanded = instantPageTestLayout(blocks, toggled: [0])
        let body = try XCTUnwrap(details(in: expanded).first?.innerLayout)
        let texts = body.items.compactMap { item -> InstantPageText? in
            if case let .text(text) = item { return text.textItem.text }
            return nil
        }
        XCTAssertEqual(texts.map(\.string), ["before quoted passage after"])
    }

    func testNestedParentsExpandInOrder() throws {
        let blocks: [InstantPageBlock] = [
            .details(title: .plain("Outer"), blocks: [
                .details(title: .plain("Inner"), blocks: [.paragraph(.plain("deep quote"))], expanded: false)
            ], expanded: false),
            .details(title: .plain("Unrelated"), blocks: [.paragraph(.plain("other text"))], expanded: false)
        ]
        let outer = try XCTUnwrap(details(in: instantPageTestLayout(blocks, toggled: [0])).first?.innerLayout)
        XCTAssertFalse(try XCTUnwrap(details(in: outer).first).isExpanded)
        let expanded = instantPageTestLayout(blocks, toggled: [0, 1])
        let expandedOuter = try XCTUnwrap(details(in: expanded).first?.innerLayout)
        XCTAssertTrue(try XCTUnwrap(details(in: expandedOuter).first).isExpanded)
        XCTAssertFalse(try XCTUnwrap(details(in: expanded).last).isExpanded)
    }

    func testExpansionPreservesOtherSectionsState() throws {
        let blocks: [InstantPageBlock] = [
            .details(title: .plain("Outer"), blocks: [
                .details(title: .plain("Inner"), blocks: [.paragraph(.plain("target"))], expanded: false)
            ], expanded: false),
            .details(title: .plain("Other"), blocks: [.paragraph(.plain("already open"))], expanded: false)
        ]
        let before = instantPageTestLayout(blocks, toggled: [2])
        XCTAssertTrue(try XCTUnwrap(details(in: before).last).isExpanded)
        let after = instantPageTestLayout(blocks, toggled: [0, 1, 2])
        XCTAssertTrue(try XCTUnwrap(details(in: after).last).isExpanded)
        XCTAssertEqual(details(in: before).map { $0.index }, details(in: after).map { $0.index })
    }

    func testUserCollapsedDefaultExpandedSectionCanBeReopened() throws {
        let blocks: [InstantPageBlock] = [.details(title: .plain("Section"), blocks: [.paragraph(.plain("target"))], expanded: true)]
        let collapsed = instantPageTestLayout(blocks, toggled: [0])
        XCTAssertFalse(try XCTUnwrap(details(in: collapsed).first).isExpanded)
        let expanded = instantPageTestLayout(blocks)
        XCTAssertTrue(try XCTUnwrap(details(in: expanded).first).isExpanded)
    }

    func testNestedDetailsInListKeepSiblingIndicesStable() {
        let blocks: [InstantPageBlock] = [
            .details(title: .plain("Outer"), blocks: [.list(items: [
                .blocks([.details(title: .plain("Inner"), blocks: [.paragraph(.plain("target"))], expanded: false)], nil, nil)
            ], ordered: false)], expanded: false),
            .details(title: .plain("Sibling"), blocks: [.paragraph(.plain("sibling"))], expanded: false)
        ]
        XCTAssertEqual(details(in: instantPageTestLayout(blocks)).map { $0.index }, [0, 2])
        XCTAssertEqual(details(in: instantPageTestLayout(blocks, toggled: [0])).map { $0.index }, [0, 2])
    }
}
