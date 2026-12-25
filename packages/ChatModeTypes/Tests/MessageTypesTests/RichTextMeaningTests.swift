import Foundation
import Postbox
import TelegramCore
import XCTest
@testable import MessageTypes

final class RichTextMeaningTests: XCTestCase {
    private let inner = RichText.plain("x")
    private let imageId = MediaId(namespace: 0, id: 5)

    func testEveryCaseHasOneMeaning() {
        let size = PixelDimensions(width: 10, height: 20)
        let button = InstantPageButton(text: .plain("b"), action: .url("https://telegram.org"), color: nil, isLink: false)
        let table: [(RichText, RichTextMeaning)] = [
            (.empty, .empty),
            (.plain("p"), .text("p")),
            (.concat([inner, inner]), .parts([inner, inner])),
            (.bold(inner), .styled(.bold, inner)),
            (.italic(inner), .styled(.italic, inner)),
            (.underline(inner), .styled(.underline, inner)),
            (.strikethrough(inner), .styled(.strikethrough, inner)),
            (.fixed(inner), .styled(.fixed, inner)),
            (.marked(inner), .styled(.marked, inner)),
            (.subscript(inner), .styled(.subscript, inner)),
            (.superscript(inner), .styled(.superscript, inner)),
            (.textSpoiler(text: inner), .styled(.spoiler, inner)),
            (.url(text: inner, url: "https://telegram.org", webpageId: nil), .linked(.url("https://telegram.org", webpageId: nil), inner)),
            (.email(text: inner, email: "a@b.c"), .linked(.email("a@b.c"), inner)),
            (.phone(text: inner, phone: "+123"), .linked(.phone("+123"), inner)),
            (.textAutoEmail(text: .plain("a@b.c")), .linked(.detectedEmail("a@b.c"), .plain("a@b.c"))),
            (.textAutoPhone(text: .plain("+123")), .linked(.detectedPhone("+123"), .plain("+123"))),
            (.textAutoUrl(text: .plain("telegram.org")), .linked(.detectedURL("telegram.org"), .plain("telegram.org"))),
            (.textMention(text: .plain("@a")), .linked(.detectedMention("@a"), .plain("@a"))),
            (.textHashtag(text: .plain("#a")), .linked(.detectedHashtag("#a"), .plain("#a"))),
            (.textBotCommand(text: .plain("/a")), .linked(.detectedBotCommand("/a"), .plain("/a"))),
            (.textCashtag(text: .plain("$A")), .linked(.detectedCashtag("$A"), .plain("$A"))),
            (.textTonAddress(text: .plain("EQ1")), .linked(.tonAddress("EQ1"), .plain("EQ1"))),
            (.textBankCard(text: inner), .linked(.bankCard, inner)),
            (.textMentionName(text: inner, peerId: 7), .linked(.user(7), inner)),
            (.textDate(text: inner, date: 100, format: nil), .linked(.date(100, format: nil), inner)),
            (.anchor(text: inner, name: "top"), .anchored(name: "top", inner, isEmpty: false)),
            (.formula(latex: "x^2"), .atom(.formula(latex: "x^2"))),
            (.image(id: imageId, dimensions: size), .atom(.image(id: imageId, dimensions: size))),
            (.textCustomEmoji(fileId: 9, alt: "a"), .atom(.customEmoji(fileId: 9, alt: "a"))),
            (.textButton(button), .atom(.button(button))),
        ]
        for (text, meaning) in table { XCTAssertEqual(RichTextMeaning.of(text), meaning, "\(text)") }
    }

    func testAnEmptyAnchorStillExists() {
        XCTAssertEqual(RichTextMeaning.of(.anchor(text: .empty, name: "here")), .anchored(name: "here", .empty, isEmpty: true))
    }

    func testAMentionNameIsALinkOnlyForARealUserId() {
        for id: Int64 in [0, -5, 1 << 52, Int64.max] {
            XCTAssertEqual(RichTextMeaning.of(.textMentionName(text: inner, peerId: id)), .transparent(inner), "\(id)")
        }
        for id: Int64 in [1, (1 << 52) - 1] {
            XCTAssertEqual(RichTextMeaning.of(.textMentionName(text: inner, peerId: id)), .linked(.user(id), inner), "\(id)")
        }
    }

    func testLinkTargetsAreWrittenOnceForEveryPlace() {
        XCTAssertEqual(RichTextMeaning.Link.email("a@b.c").target, "mailto:a@b.c")
        XCTAssertEqual(RichTextMeaning.Link.detectedEmail("a@b.c").target, "mailto:a@b.c")
        XCTAssertEqual(RichTextMeaning.Link.phone("+123").target, "tel:+123")
        XCTAssertEqual(RichTextMeaning.Link.detectedPhone("+123").target, "tel:+123")
        XCTAssertEqual(RichTextMeaning.Link.user(7).target, "tg://user?id=7")
        XCTAssertEqual(RichTextMeaning.Link.detectedHashtag("#a").target, "#a")
        XCTAssertEqual(RichTextMeaning.Link.tonAddress("EQ1").target, "https://t.me/sendgrams?to=EQ1")
        XCTAssertNil(RichTextMeaning.Link.bankCard.target)
        XCTAssertNil(RichTextMeaning.Link.date(1, format: nil).target)
    }

    func testOnlyWrittenLinksAreWritten() {
        let written: [RichTextMeaning.Link] = [.url("u", webpageId: nil), .email("a"), .phone("1"), .user(1), .date(1, format: nil)]
        let found: [RichTextMeaning.Link] = [.detectedURL("u"), .detectedEmail("a"), .detectedPhone("1"), .detectedMention("@a"), .detectedHashtag("#a"), .detectedBotCommand("/a"), .detectedCashtag("$A"), .tonAddress("E"), .bankCard]
        XCTAssertTrue(written.allSatisfy(\.isWritten))
        XCTAssertFalse(found.contains(where: \.isWritten))
    }

    func testAnEmojiWithoutAltTextStillTakesOnePlace() {
        XCTAssertEqual(RichTextMeaning.Atom.customEmoji(fileId: 1, alt: "").emojiPlaceholder, " ")
        XCTAssertEqual(RichTextMeaning.Atom.customEmoji(fileId: 1, alt: "🙂").emojiPlaceholder, "🙂")
        XCTAssertNil(RichTextMeaning.Atom.formula(latex: "x").emojiPlaceholder)
    }

    private func quote(_ text: RichText) -> (text: String, entities: [MessageTextEntity]) {
        messageReplyQuoteText(EngineMessageReplyQuote(text: "", offset: nil, entities: [], media: nil, richText: [text]))
    }

    func testAQuoteKeepsTheLinksThatTheArticleShows() {
        let cases: [(RichText, MessageTextEntityType)] = [
            (.email(text: .plain("mail"), email: "a@b.c"), .TextUrl(url: "mailto:a@b.c")),
            (.phone(text: .plain("call"), phone: "+123"), .TextUrl(url: "tel:+123")),
            (.textAutoEmail(text: .plain("a@b.c")), .Email),
            (.textAutoPhone(text: .plain("+123")), .PhoneNumber),
            (.textAutoUrl(text: .plain("telegram.org")), .Url),
            (.textMention(text: .plain("@a")), .Mention),
            (.textHashtag(text: .plain("#a")), .Hashtag),
            (.textBotCommand(text: .plain("/a")), .BotCommand),
            (.textTonAddress(text: .plain("EQ1")), .TonAddress),
            (.textBankCard(text: .plain("4242")), .BankCard),
            (.textMentionName(text: .plain("Ann"), peerId: 7), .TextMention(peerId: PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(7)))),
            (.textDate(text: .plain("noon"), date: 100, format: nil), .FormattedDate(format: nil, date: 100)),
        ]
        for (text, type) in cases {
            let shown = quote(text)
            XCTAssertEqual(shown.entities, [MessageTextEntity(range: 0 ..< shown.text.utf16.count, type: type)], "\(text)")
        }
    }

    func testAQuoteHasNoEntityForWhatTheMessageFormatCannotHold() {
        for text in [RichText.marked(.plain("m")), .subscript(.plain("m")), .superscript(.plain("m")), .textCashtag(text: .plain("m")),
                     .textMentionName(text: .plain("m"), peerId: 0), .anchor(text: .plain("m"), name: "a")] {
            let shown = quote(text)
            XCTAssertEqual(shown.text, "m", "\(text)")
            XCTAssertEqual(shown.entities, [], "\(text)")
        }
        XCTAssertEqual(quote(.marked(.bold(.plain("m")))).entities, [MessageTextEntity(range: 0 ..< 1, type: .Bold)])
    }

    func testAQuoteShowsAnEmojiWithoutAltTextInsteadOfLosingIt() {
        let shown = quote(.concat([.plain("a"), .textCustomEmoji(fileId: 5, alt: ""), .plain("b")]))
        XCTAssertEqual(shown.text, "a b")
        XCTAssertEqual(shown.entities, [MessageTextEntity(range: 1 ..< 2, type: .CustomEmoji(stickerPack: nil, fileId: 5))])
    }

    func testAQuoteKeepsTheTextOfAButtonAndTheFormulaPlaceholder() {
        let button = InstantPageButton(text: .bold(.plain("Open")), action: .url("https://telegram.org"), color: nil, isLink: false)
        let shown = quote(.concat([.textButton(button), .plain(" "), .formula(latex: "x^2")]))
        XCTAssertEqual(shown.text, "Open 𝑓𝑥")
        XCTAssertEqual(shown.entities, [MessageTextEntity(range: 0 ..< 4, type: .Bold)])
    }

    func testQuoteRangesCountUTF16UnitsBeforeAndInsideAnEntity() {
        let shown = quote(.concat([.plain("😀 "), .bold(.plain("b😀")), .plain(" "), .textAutoUrl(text: .plain("telegram.org"))]))
        XCTAssertEqual(shown.text, "😀 b😀 telegram.org")
        XCTAssertEqual(shown.entities, [MessageTextEntity(range: 3 ..< 6, type: .Bold), MessageTextEntity(range: 7 ..< 19, type: .Url)])
    }

    func testQuoteRangesOfARightToLeftWord() {
        let shown = quote(.concat([.plain("a "), .italic(.plain("שלום")), .plain(" "), .url(text: .plain("مرحبا"), url: "https://telegram.org", webpageId: nil)]))
        XCTAssertEqual(shown.text, "a שלום مرحبا")
        XCTAssertEqual(shown.entities, [MessageTextEntity(range: 2 ..< 6, type: .Italic), MessageTextEntity(range: 7 ..< 12, type: .TextUrl(url: "https://telegram.org"))])
    }

    func testBoldInsideALinkInsideAQuoteKeepsBothEntitiesInnerFirst() {
        let shown = quote(.concat([.plain("go "), .url(text: .concat([.plain("to "), .bold(.plain("site"))]), url: "https://telegram.org", webpageId: nil)]))
        XCTAssertEqual(shown.text, "go to site")
        XCTAssertEqual(shown.entities, [MessageTextEntity(range: 6 ..< 10, type: .Bold), MessageTextEntity(range: 3 ..< 10, type: .TextUrl(url: "https://telegram.org"))])
    }

    func testDeepNestingDoesNotStopTheRule() {
        var text = RichText.plain("deep")
        for index in 0 ..< 300 { text = index.isMultiple(of: 2) ? .bold(text) : .textAutoUrl(text: text) }
        let shown = quote(text)
        XCTAssertEqual(shown.text, "deep")
        XCTAssertEqual(shown.entities.count, 300)
    }
}
