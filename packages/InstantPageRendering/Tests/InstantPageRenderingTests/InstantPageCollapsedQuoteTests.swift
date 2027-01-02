import XCTest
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
        let encoder = EnginePostboxEncoder()
        encoder.encodeString("footer", forKey: "id")
        encoder.encodeBool(true, forKey: "na")
        encoder.encodeInt64(1, forKey: "s")
        encoder.encodeInt64(3, forKey: "e")
        let group = TypingDraftBlockGroup(decoder: EnginePostboxDecoder(buffer: EngineMemoryBuffer(data: encoder.makeData())))
        let layout = instantPageTestLayout(blocks, draftGroups: [group])
        let map = layout.computeRevealCostMap()
        let body = try XCTUnwrap(map.draftSegments.first)
        XCTAssertGreaterThan(body.cost, 1)
        XCTAssertEqual(layout.items.count, 3)
        XCTAssertEqual(layout.items.map(\.frame), instantPageTestLayout(blocks).items.map(\.frame))
        let before = [body.key: body.cost - 1]
        let atBoundary = [body.key: body.cost]

        func kept(_ count: Int) -> [Int]? {
            map.revealPlan(layout: layout, main: [], segments: [body.key: [(time: 0, count: count)]], pieces: [(top: 1, kind: 3), (top: 2, kind: 2)])?.kept
        }

        XCTAssertEqual(kept(body.cost - 1), [], "An unanimated group must wait for the preceding body")
        XCTAssertLessThan(map.revealBounds(revealedCount: 0, layout: layout, draftCursors: before).itemsMaxY, layout.items[1].frame.minY)

        XCTAssertEqual(kept(body.cost), [0, 1], "All children should appear whole at the group boundary")
        XCTAssertEqual(map.revealBounds(revealedCount: 0, layout: layout, draftCursors: atBoundary).itemsMaxY, layout.items[2].frame.maxY)
    }

    private func details(in layout: InstantPageV2Layout) -> [InstantPageV2DetailsItem] {
        return layout.items.compactMap {
            if case let .details(item) = $0 { return item }
            return nil
        }
    }

    private func disclosureIndices(in layout: InstantPageV2Layout) -> [Int] {
        layout.items.compactMap { item in
            switch item {
            case let .details(details): return details.index
            case let .blockQuoteDecoration(quote): return quote.disclosure?.index
            default: return nil
            }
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
        XCTAssertEqual(disclosureIndices(in: collapsed), [0])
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
        let paragraphs = expanded.items.compactMap { $0.text?.textItem.text.string }
        XCTAssertEqual(paragraphs.suffix(2), ["Hidden fourth paragraph", "Attribution"])
    }

    func testNestedCollapsedQuotesReserveDisclosureIndices() {
        let inner = InstantPageBlock.blockQuote(blocks: [.paragraph(.plain("Nested quote"))], caption: .empty, collapsed: true)
        let outer = InstantPageBlock.blockQuote(blocks: [inner], caption: .empty, collapsed: true)
        let following = InstantPageBlock.details(title: .plain("Following disclosure"), blocks: [], expanded: false)
        let blocks = [outer, following]
        XCTAssertEqual(disclosureIndices(in: instantPageTestLayout(blocks)), [0, 2])
        XCTAssertEqual(disclosureIndices(in: instantPageTestLayout(blocks, toggled: [0])), [0, 1, 2])
    }

    func testDetailsBodyAppearsAfterExpansion() throws {
        let blocks: [InstantPageBlock] = [.details(title: .plain("Section"), blocks: [.paragraph(.bold(.plain("before quoted passage after")))], expanded: false)]
        let collapsed = instantPageTestLayout(blocks)
        XCTAssertNil(try XCTUnwrap(details(in: collapsed).first).innerLayout)
        let expanded = instantPageTestLayout(blocks, toggled: [0])
        let body = try XCTUnwrap(details(in: expanded).first?.innerLayout)
        XCTAssertEqual(body.items.compactMap { $0.text?.textItem.text.string }, ["before quoted passage after"])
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
