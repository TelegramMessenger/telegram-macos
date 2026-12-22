import Foundation
import XCTest
import TelegramCore
@testable import ChatModeTypes

final class InstantPagePreviewTests: XCTestCase {
    func testOrderedListPreviewKeepsExplicitItemNumbers() {
        let explicit = InstantPageBlock.list(items: [.text(.plain("Eggs"), "3", nil), .text(.plain("Milk"), "4", nil)], ordered: true)
        XCTAssertEqual(instantPagePreviewText(page([explicit])), "3. Eggs, 4. Milk")
        let implicit = InstantPageBlock.list(items: [.text(.plain("Eggs"), nil, nil), .text(.plain("Milk"), "", nil)], ordered: true)
        XCTAssertEqual(instantPagePreviewText(page([implicit])), "1. Eggs, 2. Milk")
        let partly = InstantPageBlock.list(items: [.text(.empty, "2", nil), .text(.plain("Eggs"), "3", nil), .text(.plain("Milk"), nil, nil)], ordered: true)
        XCTAssertEqual(instantPagePreviewText(page([partly])), "3. Eggs, Milk")
        let bullets = InstantPageBlock.list(items: [.text(.plain("Eggs"), "3", nil)], ordered: false)
        XCTAssertEqual(instantPagePreviewText(page([bullets])), "• Eggs")
    }

    private func page(_ blocks: [InstantPageBlock]) -> InstantPage {
        return InstantPage(blocks: blocks, media: [:], isComplete: true, rtl: false, url: "", views: nil)
    }

    private func caption(_ text: String) -> InstantPageCaption {
        return InstantPageCaption(text: .plain(text), credit: .empty)
    }

    private func table(_ texts: [RichText], title: RichText = .empty) -> InstantPageBlock {
        let cells = texts.map { InstantPageTableCell(text: $0, header: false, alignment: .left, verticalAlignment: .top, colspan: 1, rowspan: 1) }
        return .table(title: title, rows: [InstantPageTableRow(cells: cells)], bordered: false, striped: false, compact: false)
    }

    func testThinkingDoesNotHideAnswerOrProducePreview() {
        let thinking = InstantPageBlock.thinking(.plain(String(repeating: "Thinking ", count: 40)))
        XCTAssertEqual(instantPagePreviewText(page([thinking, .paragraph(.plain("Answer"))])), "Answer")
        XCTAssertEqual(instantPagePreviewText(page([thinking])), "")
        XCTAssertEqual(instantPagePreviewText(page([.cover(thinking), .paragraph(.plain("Answer"))])), "Answer")
        XCTAssertEqual(instantPagePreviewText(page([.details(title: .empty, blocks: [thinking, .paragraph(.plain("Answer"))], expanded: false)])), "Answer")
    }

    func testSpoilersAreConcealedOnRequest() {
        let spoiler = page([.paragraph(.concat([.plain("Code "), .textSpoiler(text: .plain("1234"))]))])
        XCTAssertEqual(instantPagePreviewText(spoiler), "Code 1234")
        let concealed = instantPagePreview(spoiler, concealSpoilers: true).text
        XCTAssertTrue(concealed.hasPrefix("Code "))
        XCTAssertFalse(concealed.contains("1234"))
        XCTAssertEqual((concealed as NSString).length, 9)
    }

    func testTableCellsAndButtonsHaveSeparators() {
        XCTAssertEqual(instantPagePreviewText(page([table([.plain("Name"), .plain("Age"), .plain("Alice"), .plain("30")])])), "Name Age Alice 30")
        let buttons = ["Yes", "", "No"].map { InstantPageButton(text: .plain($0), action: .text, color: nil) }
        XCTAssertEqual(instantPagePreviewText(page([.buttonRow(alignment: .left, buttons: buttons)])), "Yes No")
        XCTAssertEqual(instantPagePreviewText(page([table([.plain("Cell")], title: .plain("Title"))])), "Title")
    }

    func testSeparatedCellsPreserveUTF16EmojiRanges() {
        let preview = instantPagePreview(page([table([.plain("Name"), .textCustomEmoji(fileId: 42, alt: "😀"), .plain("Age")])]))
        XCTAssertEqual(preview.text, "Name 😀 Age")
        XCTAssertEqual(preview.entities.count, 1)
        XCTAssertEqual(preview.entities.first?.range, 5 ..< 7)
        XCTAssertEqual(preview.entities.first?.type, .CustomEmoji(stickerPack: nil, fileId: 42))
    }

    func testPreviewCoverExtractionDoesNotChangeLegacyRichText() {
        let emptyCover = InstantPageBlock.cover(.unsupported)
        XCTAssertEqual(instantPagePreviewText(page([.paragraph(.plain("First")), emptyCover, .paragraph(.plain("Last"))])), "First Last")
        let cover = InstantPageBlock.cover(.paragraph(.plain("Covered")))
        XCTAssertEqual(instantPagePreviewText(page([cover])), "Covered")
        let paragraphs: [InstantPageBlock] = [.paragraph(.plain("First")), .paragraph(.empty), .paragraph(.plain("Last"))]
        XCTAssertEqual(instantPagePreviewText(page(paragraphs)), "First Last")
    }

    func testNestedPreviewUsesAllSupportedChildrenWithoutEmptySeparators() {
        let blocks: [InstantPageBlock] = [.cover(.unsupported), table([.plain("Name"), .plain("Alice")]), .paragraph(.plain("Answer"))]
        XCTAssertEqual(instantPagePreviewText(page([.blockQuote(blocks: blocks, caption: .empty, collapsed: false)])), "Name Alice Answer")
        XCTAssertEqual(instantPagePreviewText(page([.list(items: [.blocks(blocks, nil, nil)], ordered: false)])), "• Name Alice Answer")
    }

    func testPostEmbedBodyCaptionAndAuthorFallbacks() {
        func embedded(_ blocks: [InstantPageBlock], _ captionText: String, _ author: String) -> InstantPageBlock {
            return .postEmbed(url: "", webpageId: nil, avatarId: nil, author: author, date: 0, blocks: blocks, caption: caption(captionText))
        }
        XCTAssertEqual(instantPagePreviewText(page([embedded([.paragraph(.plain("Body"))], "Caption", "Author")])), "Body")
        XCTAssertEqual(instantPagePreviewText(page([embedded([], "Caption", "Author")])), "Caption")
        XCTAssertEqual(instantPagePreviewText(page([embedded([], "", "Author")])), "Author")
    }

    func testCollageSlideshowAndMediaCaptionFallbacks() {
        let mediaId = EngineMedia.Id(namespace: 0, id: 1)
        let image = InstantPageBlock.image(id: mediaId, caption: caption("Photo"), url: nil, webpageId: nil, spoiler: false)
        XCTAssertEqual(instantPagePreviewText(page([.cover(image)])), "Photo")
        XCTAssertEqual(instantPagePreviewText(page([.collage(items: [image], caption: caption("Collection"))])), "Photo")
        XCTAssertEqual(instantPagePreviewText(page([.slideshow(items: [], caption: caption("Slides"))])), "Slides")
        XCTAssertEqual(instantPagePreviewText(page([.document(id: mediaId, caption: caption("Document"))])), "Document")
        let emptyImage = InstantPageBlock.image(id: mediaId, caption: caption(""), url: nil, webpageId: nil, spoiler: false)
        XCTAssertEqual(instantPagePreviewText(page([.cover(emptyImage), .unsupported])), "")
    }

    func testTrimmedFragmentsShiftEmojiRangesAndHandleListsAndBudget() {
        let trimmed = instantPagePreview(page([
            .paragraph(.concat([.plain("  \n\t "), .textCustomEmoji(fileId: 7, alt: "🚀"), .plain(" Launch \u{00A0} ")])),
            .paragraph(.plain("   \n  ")),
            .paragraph(.concat([.plain("Go "), .textCustomEmoji(fileId: 8, alt: "✨")]))
        ]))
        XCTAssertEqual(trimmed.text, "🚀 Launch Go ✨")
        XCTAssertEqual(trimmed.entities.map(\.range), [0 ..< 2, 13 ..< 14])
        XCTAssertEqual(trimmed.entities.map(\.type), [
            .CustomEmoji(stickerPack: nil, fileId: 7),
            .CustomEmoji(stickerPack: nil, fileId: 8)
        ])

        let list = InstantPageBlock.list(items: [
            .text(.plain("Done"), markdownTaskListCheckedNumber, nil),
            .text(.empty, nil, nil),
            .text(.plain("Todo"), markdownTaskListUncheckedNumber, nil),
            .text(.plain("Explicit"), nil, true),
            .blocks([.paragraph(.plain("Nested"))], nil, nil)
        ], ordered: true)
        XCTAssertEqual(instantPagePreviewText(page([list])), "☑ Done, ☐ Todo, ☑ Explicit, 4. Nested")

        let formulaAndPull = page([
            .formula(latex: "x^2"),
            .pullQuote(text: .empty, caption: .plain("Caption"))
        ])
        XCTAssertEqual(instantPagePreviewText(formulaAndPull), "𝑓𝑥 Caption")

        let longA = String(repeating: "a", count: 145)
        let longB = "should-not-appear"
        XCTAssertEqual(instantPagePreviewText(page([.paragraph(.plain(longA)), .paragraph(.plain(longB))])), longA)
    }
}
