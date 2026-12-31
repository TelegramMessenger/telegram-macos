import LoomApp
import TelegramCore
import XCTest
@testable import InstantPageDocument

final class InstantPageRunsTests: XCTestCase {
    private func source(_ text: RichText) -> InstantPageSource {
        InstantPageSource(page: InstantPage(blocks: [.paragraph(text)], media: [:], isComplete: true, rtl: false, url: "", views: nil),
                          webPage: TelegramMediaWebpage(webpageId: EngineMedia.Id(namespace: 0, id: 0), content: .Pending(0, nil)))
    }

    private func runs(_ source: InstantPageSource) -> [[String: Value]] {
        source.blocks.first?.asRecord?["runs"]?.asList?.compactMap { $0.asRecord?.dictionary } ?? []
    }

    private func runs(_ text: RichText) -> [[String: Value]] { runs(source(text)) }

    private func plainText(_ source: InstantPageSource) -> String {
        runs(source).map { $0["text"]?.text ?? "" }.joined()
    }

    private func partial(_ source: InstantPageSource) -> Value? {
        source.document(scale: 1, ring: "", colors: .null, fonts: .null)["partial"]
    }

    func testEveryStyleMarksItsRun() {
        let styles: [(RichText, String)] = [(.bold(.plain("a")), "bold"), (.italic(.plain("a")), "italic"), (.underline(.plain("a")), "underline"), (.strikethrough(.plain("a")), "strike"),
                                            (.fixed(.plain("a")), "mono"), (.marked(.plain("a")), "marked"), (.textSpoiler(text: .plain("a")), "spoiler"), (.textBankCard(text: .plain("a")), "card")]
        for (text, key) in styles { XCTAssertEqual(runs(text), [["text": "a", key: true]]) }
        XCTAssertEqual(runs(.superscript(.subscript(.plain("a")))), [["text": "a", "script": 2]])
        XCTAssertEqual(runs(.bold(.italic(.plain("a")))), [["text": "a", "bold": true, "italic": true]])
        XCTAssertEqual(runs(.textDate(text: .plain("a"), date: 1, format: nil)), [["text": "a"]])
    }

    func testEqualNeighboursJoinAndCustomEmojiStaysAlone() {
        XCTAssertEqual(runs(.concat([.plain("a"), .empty, .plain("b"), .bold(.plain("c")), .bold(.plain("d")), .plain("e")])), [["text": "ab"], ["text": "cd", "bold": true], ["text": "e"]])
        let emoji = RichText.textCustomEmoji(fileId: 7, alt: "🙂")
        XCTAssertEqual(runs(.concat([emoji, emoji, .plain("a"), .textCustomEmoji(fileId: 8, alt: "")])), [["text": "🙂", "emoji": "7"], ["text": "🙂", "emoji": "7"], ["text": "a"], ["text": " ", "emoji": "8"]])
        XCTAssertEqual(plainText(source(.concat([.plain("a"), .bold(.plain("b"))]))), "ab")
    }

    func testLinksOfEveryKind() {
        let plain = RichText.plain("a b")
        let links: [(RichText, String, Bool)] = [
            (.url(text: plain, url: "https://example.com", webpageId: nil), "https://example.com", false), (.email(text: plain, email: "me@example.com"), "mailto:me@example.com", true),
            (.phone(text: plain, phone: "+100"), "tel:+100", true), (.textAutoEmail(text: plain), "mailto:a b", false), (.textAutoPhone(text: plain), "tel:a b", false),
            (.textAutoUrl(text: plain), "a b", false), (.textMention(text: plain), "a b", false), (.textHashtag(text: plain), "a b", false), (.textBotCommand(text: plain), "a b", false),
            (.textCashtag(text: plain), "a b", false), (.textTonAddress(text: plain), "https://t.me/sendgrams?to=a%20b", false), (.textMentionName(text: plain, peerId: 5), "tg://user?id=5", false),
        ]
        for (text, link, contact) in links { XCTAssertEqual(runs(text), [["text": "a b", "link": .string(link)].merging(contact ? ["contact": true] : [:]) { $1 }]) }
        for peerId in [Int64.min, -1, 0, 1 << 52, .max] { XCTAssertEqual(runs(.textMentionName(text: plain, peerId: peerId)), [["text": "a b"]]) }
        let instant = source(.url(text: plain, url: "https://example.com", webpageId: EngineMedia.Id(namespace: 1, id: 2)))
        XCTAssertEqual(instant.links, ["https://example.com": "1:2"])
        XCTAssertEqual(runs(instant), [["text": "a b", "link": "https://example.com", "instant": true]])
        XCTAssertEqual(links.map { partial(source($0.0)) == true }, (0 ..< 12).map { $0 == 10 })
    }

    func testALinkThatNamesAnotherSiteIsMarked() {
        for (words, url, marked) in [
            ("example.org", "https://other.example", true), ("See https://known.example/a now", "https://known.example.other.example/a", true),
            ("example.org/a", "https://Example.org/b", false), ("https://known.example", "https://known.example/", false), ("example.org", "https://www.example.org/a", false), ("Read more", "https://other.example", false),
        ] {
            let link = RichText.url(text: .concat([.bold(.plain(String(words.prefix(3)))), .plain(String(words.dropFirst(3)))]), url: url, webpageId: nil)
            XCTAssertEqual(source(link).misnamedLinks, marked ? [url] : [], words)
        }
    }

    func testTextStopsWhereRustStopsAndTheRestStays() {
        let nestings: [(RichText) -> RichText] = [
            { .concat([$0]) }, { .textMentionName(text: $0, peerId: 0) }, { .bold($0) }, { .url(text: $0, url: "", webpageId: nil) },
            { .textBankCard(text: $0) }, { .anchor(text: $0, name: "a") }, { .textButton(InstantPageButton(text: $0, action: .url(""), color: nil)) },
        ]
        for (index, nest) in nestings.enumerated() {
            for (depth, words) in [(127, "deep after"), (128, " after"), (999, " after")] {
                let source = source(.concat([(0 ..< depth).reduce(.plain("deep")) { text, _ in nest(text) }, .underline(.plain(" after"))]))
                XCTAssertEqual(plainText(source), words, "\(index) \(depth)")
                XCTAssertEqual(partial(source), .bool(index == 6 || depth > 127))
            }
        }
    }

    func testWhatCannotBeDrawnLeavesItsTextAndAPartialMark() {
        let button = InstantPageButton(text: .plain("Open"), action: .url("https://example.com"), color: nil)
        for (text, expected) in [(RichText.textButton(button), "Open"), (.formula(latex: "x^2"), "x^2"), (.image(id: EngineMedia.Id(namespace: 0, id: 1), dimensions: PixelDimensions(width: 1, height: 1)), "")] {
            let source = source(text)
            XCTAssertEqual(plainText(source), expected)
            XCTAssertEqual(partial(source), true)
        }
        XCTAssertEqual(partial(source(.plain("text"))), false)
        XCTAssertEqual(source(.empty).blocks.first?.asRecord?["runs"], .list([]))
    }
}
