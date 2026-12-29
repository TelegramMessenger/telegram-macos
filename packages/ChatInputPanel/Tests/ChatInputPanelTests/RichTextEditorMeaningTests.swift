import XCTest
import TelegramCore
import RichTextEditorCore
import RichTextEditorViews
@testable import ChatInputPanel

final class RichTextEditorMeaningTests: XCTestCase {
    private func page(_ text: RichText) -> InstantPage {
        InstantPage(blocks: [.paragraph(text)], media: [:], isComplete: true, rtl: false, url: "", views: nil)
    }

    private func opened(_ text: RichText) -> [TextRun] {
        guard case let .paragraph(paragraph)? = richTextDocument(from: page(text)).blocks.first else { return [] }
        return paragraph.runs
    }

    private func sentAgain(_ text: RichText) -> RichText? {
        let outgoing = richTextOutgoing(from: page(text))
        guard case let .paragraph(sent)? = richTextInstantPage(from: outgoing.blocks, media: outgoing.media)?.blocks.first else { return nil }
        return sent
    }

    func testAMarkSurvivesOpeningTheText() {
        let runs = opened(.concat([.plain("a "), .marked(.plain("marked"))]))
        XCTAssertEqual(runs.map(\.text), ["a ", "marked"])
        XCTAssertNil(runs[0].attributes.highlight)
        XCTAssertNotNil(runs[1].attributes.highlight)
    }

    func testSubscriptAndSuperscriptSurviveOpeningTheText() {
        let runs = opened(.concat([.plain("x"), .superscript(.plain("2")), .subscript(.plain("i"))]))
        XCTAssertEqual(runs.map(\.text), ["x", "2", "i"])
        XCTAssertNil(runs[0].attributes.baselineOffset)
        XCTAssertGreaterThan(runs[1].attributes.baselineOffset ?? 0, 0)
        XCTAssertLessThan(runs[2].attributes.baselineOffset ?? 0, 0)
    }

    func testEMailAndPhoneLinksSurviveOpeningTheText() {
        let runs = opened(.concat([.email(text: .plain("write"), email: "a@b.c"), .phone(text: .plain("call"), phone: "+123")]))
        XCTAssertEqual(runs.map(\.attributes.link), ["mailto:a@b.c", "tel:+123"])
    }

    func testAMentionNameIsALinkOnlyForARealUserId() {
        XCTAssertEqual(opened(.textMentionName(text: .plain("Ann"), peerId: 7)).map(\.attributes.link), ["tg://user?id=7"])
        for id: Int64 in [0, -1, 1 << 52] {
            let runs = opened(.textMentionName(text: .plain("Ann"), peerId: id))
            XCTAssertEqual(runs.map(\.text), ["Ann"])
            XCTAssertEqual(runs.map(\.attributes.link), [nil], "\(id)")
        }
    }

    func testLinksFoundInTheTextStayTextBecauseTheyAreFoundAgainWhenTheTextGoesOut() {
        let found: [RichText] = [.textAutoUrl(text: .plain("telegram.org")), .textAutoEmail(text: .plain("a@b.c")), .textAutoPhone(text: .plain("+123")),
                                 .textMention(text: .plain("@a")), .textHashtag(text: .plain("#a")), .textBotCommand(text: .plain("/a")),
                                 .textCashtag(text: .plain("$A")), .textTonAddress(text: .plain("EQ1")), .textBankCard(text: .plain("4242"))]
        for text in found {
            let runs = opened(text)
            XCTAssertEqual(runs.map(\.text), [text.plainText], "\(text)")
            XCTAssertEqual(runs.map(\.attributes.link), [nil], "\(text)")
            XCTAssertEqual(sentAgain(text), .plain(text.plainText), "\(text)")
        }
    }

    func testADateKeepsItsLink() {
        let runs = opened(.textDate(text: .plain("noon"), date: 1_700_000_000, format: nil))
        XCTAssertEqual(runs.map(\.attributes.link), ["tg://timestamp?t=1700000000"])
    }

    func testAnEmojiWithoutAltTextIsAnAtomWithoutAltText() {
        let runs = opened(.textCustomEmoji(fileId: 4, alt: ""))
        XCTAssertEqual(runs.map(\.text), ["\u{FFFC}"])
        XCTAssertNil(runs.first?.attributes.emoji?.altText)
    }

    func testFormulaAndButtonStayAtoms() {
        let button = InstantPageButton(text: .plain("Open"), action: .url("https://telegram.org"), color: nil)
        let runs = opened(.concat([.formula(latex: "x^2"), .textButton(button)]))
        XCTAssertEqual(runs.map(\.text), ["\u{FFFC}", "\u{FFFC}"])
        XCTAssertEqual(runs[0].attributes.formula, "x^2")
        XCTAssertNotNil(runs[1].attributes.button)
    }

    func testAnUntouchedTextGoesOutWithTheSameMeaning() {
        let text = RichText.concat([
            .plain("a "), .marked(.plain("m")), .superscript(.plain("2")), .subscript(.plain("i")),
            .textMentionName(text: .plain("Ann"), peerId: 7), .textDate(text: .plain("noon"), date: 1_700_000_000, format: nil),
            .url(text: .plain("site"), url: "https://telegram.org", webpageId: nil),
        ])
        XCTAssertEqual(sentAgain(text), text)
    }

    func testAnEMailOrPhoneLinkGoesOutAsALinkWithTheSameTarget() {
        let text = RichText.concat([.email(text: .plain("mail"), email: "a@b.c"), .phone(text: .plain("call"), phone: "+123")])
        XCTAssertEqual(sentAgain(text), .concat([.url(text: .plain("mail"), url: "mailto:a@b.c", webpageId: nil), .url(text: .plain("call"), url: "tel:+123", webpageId: nil)]))
    }

    func testAnInvalidMentionNameDoesNotGoOutAsAnAddress() {
        XCTAssertEqual(sentAgain(.textMentionName(text: .plain("Ann"), peerId: 0)), .plain("Ann"))
    }

    private func sentParagraph(_ runs: [TextRun]) -> [InstantPageBlock]? {
        richTextInstantPage(from: [.paragraph(ParagraphBlock(id: .generate(), style: .body, runs: runs))], media: [:])?.blocks
    }

    func testAShiftedBaselineGoesOutAsSubscriptOrSuperscriptOnlyFromOnePoint() {
        func run(_ text: String, _ offset: Double) -> TextRun {
            TextRun(text: text, attributes: .init(baselineOffset: offset))
        }
        let runs = [run("u", 6), run("d", -4), run("f", 0), run("s", 0.2), run("t", -0.9), run("e", 1)]
        let expected: RichText = .concat([.superscript(.plain("u")), .subscript(.plain("d")), .plain("f"), .plain("s"), .plain("t"), .superscript(.plain("e"))])
        XCTAssertEqual(sentParagraph(runs), [.paragraph(expected)])
    }

    func testAnAtomWithAShiftedBaselineIsNotWrappedAsAScript() {
        let emoji = EmojiRef(id: "9", instanceID: BlockID.generate().rawValue, altText: "🙂")
        let button = ButtonRef(label: [TextRun(text: "Open")], action: .url("https://telegram.org"))
        let atoms: [CharacterAttributes] = [.init(baselineOffset: 6, emoji: emoji), .init(baselineOffset: -6, formula: "x^2"), .init(baselineOffset: 6, button: button)]
        let sent = sentParagraph(atoms.map { TextRun(text: "\u{FFFC}", attributes: $0) })
        let expected = InstantPageButton(text: .plain("Open"), action: .url("https://telegram.org"), color: nil)
        XCTAssertEqual(sent, [.paragraph(.concat([.textCustomEmoji(fileId: 9, alt: "🙂"), .formula(latex: "x^2"), .textButton(expected)]))])
    }

    func testDeepNestingOpensWithoutStopping() {
        var text = RichText.plain("deep")
        for index in 0 ..< 300 { text = index.isMultiple(of: 3) ? .marked(text) : (index % 3 == 1 ? .textAutoUrl(text: text) : .superscript(text)) }
        XCTAssertEqual(opened(text).map(\.text), ["deep"])
    }
}
