import Foundation
import XCTest
import TelegramCore
@testable import MessageTypes

final class InstantPagePreviewTests: XCTestCase {
    private func page(_ blocks: [InstantPageBlock]) -> InstantPage {
        return InstantPage(blocks: blocks, media: [:], isComplete: true, rtl: false, url: "", views: nil)
    }

    private func caption(_ text: String) -> InstantPageCaption {
        return InstantPageCaption(text: .plain(text), credit: .empty)
    }

    func testEncoderMapsPageBlocksAndDecodesEntitiesAndSpoilerFlag() {
        let thinking = InstantPageBlock.thinking(.plain("Hidden"))
        XCTAssertEqual(instantPagePreviewText(page([thinking, .paragraph(.plain("Answer"))])), "Answer")
        XCTAssertEqual(instantPagePreviewText(page([thinking])), "")
        XCTAssertEqual(instantPagePreviewText(page([.cover(thinking), .paragraph(.plain("Answer"))])), "Answer")
        XCTAssertEqual(instantPagePreviewText(page([.details(title: .empty, blocks: [thinking, .paragraph(.plain("Answer"))], expanded: false)])), "Answer")

        let spoiler = page([.paragraph(.concat([.plain("Code "), .textSpoiler(text: .plain("1234"))]))])
        let concealed = instantPagePreview(spoiler, concealSpoilers: true).text
        XCTAssertTrue(concealed.hasPrefix("Code ") && !concealed.contains("1234") && (concealed as NSString).length == 9)

        let mediaId = EngineMedia.Id(namespace: 0, id: 1)
        let image = InstantPageBlock.image(id: mediaId, caption: caption("Photo"), url: nil, webpageId: nil, spoiler: false)
        XCTAssertEqual(instantPagePreviewText(page([.cover(image)])), "Photo")
        XCTAssertEqual(instantPagePreviewText(page([.collage(items: [image], caption: caption("Collection"))])), "Photo")
        XCTAssertEqual(instantPagePreviewText(page([.slideshow(items: [], caption: caption("Slides"))])), "Slides")
        XCTAssertEqual(instantPagePreviewText(page([.document(id: mediaId, caption: caption("Document"))])), "Document")
        XCTAssertEqual(instantPagePreviewText(page([.cover(.image(id: mediaId, caption: caption(""), url: nil, webpageId: nil, spoiler: false)), .unsupported])), "")

        let embed = InstantPageBlock.postEmbed(url: "", webpageId: nil, avatarId: nil, author: "Author", date: 0, blocks: [], caption: caption(""))
        XCTAssertEqual(instantPagePreviewText(page([embed])), "Author")

        let cell = InstantPageTableCell(text: .textCustomEmoji(fileId: 42, alt: "😀"), header: false, alignment: .left, verticalAlignment: .top, colspan: 1, rowspan: 1)
        let table = InstantPageBlock.table(title: .empty, rows: [InstantPageTableRow(cells: [cell])], bordered: false, striped: false, compact: false)
        let preview = instantPagePreview(page([table]))
        XCTAssertEqual(preview.text, "😀")
        XCTAssertEqual(preview.entities.map(\.range), [0 ..< 2])
        XCTAssertEqual(preview.entities.map(\.type), [.CustomEmoji(stickerPack: nil, fileId: 42)])

        let buttons = [InstantPageButton(text: .plain("Yes"), action: .text, color: nil), InstantPageButton(text: .plain("No"), action: .text, color: nil)]
        XCTAssertEqual(instantPagePreviewText(page([.buttonRow(alignment: .left, buttons: buttons)])), "Yes No")
        XCTAssertEqual(instantPagePreviewText(page([.formula(latex: "x^2"), .pullQuote(text: .empty, caption: .plain("Cap"))])), "𝑓𝑥 Cap")
        XCTAssertEqual(instantPagePreviewText(page([.blockQuote(blocks: [.paragraph(.plain("Q"))], caption: .empty, collapsed: false)])), "Q")
        XCTAssertEqual(instantPagePreviewText(page([.list(items: [.text(.plain("Done"), markdownTaskListCheckedNumber, nil)], ordered: true)])), "☑ Done")
    }
}
