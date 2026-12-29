import LoomCore
import MessageTypes
import Postbox
@testable import SharedMediaRows
import TelegramCore
import XCTest

final class SharedMediaRowTests: XCTestCase {
    private func message(_ text: String = "", _ marks: [(Range<Int>, MessageTextEntityType)] = [], consumed: Bool? = nil) -> Message {
        var attributes: [MessageAttribute] = marks.isEmpty ? [] : [TextEntitiesMessageAttribute(entities: marks.map { MessageTextEntity(range: $0.0, type: $0.1) })]
        if let consumed { attributes.append(ConsumableContentMessageAttribute(consumed: consumed)) }
        let peer = EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(5))
        return Message(stableId: 1, stableVersion: 0, id: EngineMessage.Id(peerId: peer, namespace: Namespaces.Message.Cloud, id: 1), globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil,
                       timestamp: 1_700_000_000, flags: [.Incoming], tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: nil, author: nil, text: text, attributes: attributes, media: [],
                       peers: SimpleDictionary(), associatedMessages: SimpleDictionary(), associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
    }

    private func file(_ attributes: [TelegramMediaFileAttribute], size: Int64? = nil) -> TelegramMediaFile {
        TelegramMediaFile(fileId: EngineMedia.Id(namespace: Namespaces.Media.LocalFile, id: 1), partialReference: nil, resource: LocalFileMediaResource(fileId: 1), previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil,
                          mimeType: "", size: size, attributes: attributes, alternativeRepresentations: [])
    }

    private func page(_ url: String, type: String? = nil, site: String? = nil, title: String? = nil, text: String? = nil, blocks: [InstantPageBlock]? = nil) -> TelegramMediaWebpage {
        TelegramMediaWebpage(webpageId: EngineMedia.Id(namespace: 0, id: 1), content: .Loaded(TelegramMediaWebpageLoadedContent(
            url: url, displayUrl: "", hash: 0, type: type, websiteName: site, title: title, text: text, embedUrl: nil, embedType: nil, embedSize: nil, duration: nil, author: nil, isMediaLargeByDefault: nil, imageIsVideoCover: false,
            image: nil, file: nil, story: nil, attributes: [], instantPage: blocks.map { InstantPage(blocks: $0, media: [:], isComplete: true, rtl: false, url: url, views: nil) })))
    }

    private func link(_ url: String, _ type: MessageTextEntityType = .Url) -> [String: Value] { SharedMediaRow.link.fields(message(url, [(0 ..< url.utf16.count, type)]), nil) }

    func testAMessageKeepsEveryLinkWithItsLabel() {
        let shared = message("🙂 www.example.org/a, here and me@example.org", [(3 ..< 20, .Url), (22 ..< 26, .TextUrl(url: "https://example.com")), (31 ..< 45, .Email), (0 ..< 2, .Bold)])
        XCTAssertEqual(SharedMediaRow.link.fields(shared, nil, webURL: { $0.hasPrefix("https") ? $0 : nil })["links"], [
            ["id": 0, "url": "www.example.org/a", "label": "www.example.org/a", "webURL": .null],
            ["id": 1, "url": "https://example.com", "label": "here", "webURL": "https://example.com"],
            ["id": 2, "url": "me@example.org", "label": "me@example.org", "webURL": .null],
        ])
    }

    func testHiddenWordsAndLinksStayHidden() {
        let door = page("https://a.org/48213", title: "48213"), marks = [(0 ..< 11, MessageTextEntityType.Url), (15 ..< 20, .TextUrl(url: "b.org")), (15 ..< 20, .Bold)]
        for (cover, links, seen) in [(6 ..< 11, ["b.org"], [0, 1]), (17 ..< 18, ["a.org/48213"], [1, 1]), (0 ..< 20, [], [0, 0]), (11 ..< 15, ["a.org/48213", "b.org"], [1, 2])] {
            let row = SharedMediaRow.covered(message("a.org/48213 or 48213", marks + [(cover, .Spoiler)]).withUpdatedMedia([door]))
            XCTAssertEqual(SharedMediaRow.links(row).map(\.url), links)
            XCTAssertEqual([row.media.count, row.text.components(separatedBy: "48213").count - 1], seen, row.text)
        }
    }

    func testADateInFrontOfALinkShowsTheTimeOfTheReader() {
        let format = MessageTextEntityType.DateTimeFormat.full(timeFormat: .short, dateFormat: nil, dayOfWeek: false)
        let shared = message("At noon: example.org", [(3 ..< 7, .FormattedDate(format: format, date: 1_700_000_000)), (9 ..< 20, .Url)])
        let text = Value.string("At \(formatDateTimeEntity(format: format, date: 1_700_000_000)): example.org")
        let fields = SharedMediaRow.link.fields(shared, nil)
        XCTAssertEqual([fields["subtitle"], fields["message"], fields["title"]], [text, text, "example.org"])
    }

    func testAMarkOutsideTheTextIsNoLink() {
        let shared = message("a.b", [(0 ..< 90, .Url), (-2 ..< 1, .Url), (1 ..< 1, .Email), (40 ..< 60, .TextUrl(url: "https://example.org"))])
        XCTAssertEqual(SharedMediaRow.links(shared), [.init(url: "https://example.org", label: "https://example.org", isEmail: false)])
    }

    func testALinkIsNamedByItsHostAndWithoutOneStaysWhole() {
        for (url, host) in [("me@example.org", nil), ("mailto:me@example.org", nil), ("tel:+123456789", nil), ("/a", nil), ("https://example.org/a?b", "example.org"), ("https://www.example.org/a", "example.org"), ("www.example.org/a", "example.org"), ("example.org/a?b", "example.org"), ("example.org", "example.org"), ("example.org:8080/a", "example.org"), ("web.example.org/save/https://example.com", "web.example.org"),
                            ("пример.рф/путь", "пример.рф")] {
            XCTAssertEqual([link(url)["title"], link(url)["initial"], link(url)["subtitle"]], [.string(host ?? url), .string(host.map { String($0.prefix(1)) } ?? "L"), ""], url)
        }
        XCTAssertEqual([link("me@example.org", .Email)["title"], link("me@example.org", .Email)["initial"]], ["me@example.org", "L"])
    }

    func testAPageNamesTheLink() {
        let shared = message("see example.org/knots", [(4 ..< 21, .Url)])
        let named = SharedMediaRow.link.fields(shared, page("https://example.org/knots", site: "Example", text: "How to tie"))
        XCTAssertEqual([named["title"], named["subtitle"], named["initial"], named["pageURL"], named["hasPage"]], ["Example", "How to tie", "e", "https://example.org/knots", true])
        XCTAssertEqual([page("https://example.org/knots", site: "Example", title: "Knots"), page("https://example.org/knots")].map { SharedMediaRow.link.fields(shared, $0)["title"] }, ["Knots", "example.org"])
        XCTAssertEqual(SharedMediaRow.link.fields(shared, nil)["subtitle"], "see example.org/knots")
    }

    func testAnAlbumWithoutWordsIsNoArticle() {
        func opens(_ last: InstantPageBlock, type: String? = nil, site: String? = nil) -> Bool {
            SharedMediaRow.hasInstantPage(page("https://example.org", type: type, site: site, blocks: [.title(.plain("Kites")), .paragraph(.plain("Text")), last]))
        }
        let bare = InstantPageCaption(text: .empty, credit: .empty), told = InstantPageCaption(text: .plain("Three kites"), credit: .empty)
        XCTAssertEqual([opens(.collage(items: [], caption: bare)), opens(.slideshow(items: [], caption: bare)), opens(.collage(items: [], caption: told))], [false, false, true])
        XCTAssertEqual([opens(.paragraph(.empty)), opens(.paragraph(.empty), type: "telegram_album"), opens(.paragraph(.empty), site: "Instagram"), opens(.paragraph(.empty), site: "Telegram")], [true, false, false, true])
        XCTAssertFalse(SharedMediaRow.hasInstantPage(page("https://example.org")))
    }

    func testFilesMusicAndVoiceCarryWhatTheirRowsShow() {
        let plan = SharedMediaRow(.file).fields(message(), file([.FileName(fileName: "plan.pdf")], size: 2048))
        XCTAssertEqual([plan["kind"], plan["title"], plan["bytes"]], ["file", "plan.pdf", 2048])
        let song = SharedMediaRow(.music).fields(message(), file([.FileName(fileName: "a.mp3"), .Audio(isVoice: false, duration: 65, title: "Tone", performer: "Noor", waveform: nil)], size: 9))
        XCTAssertEqual([song["kind"], song["title"], song["performer"], song["fileName"], song["duration"], song["size"]], ["music", "Tone", "Noor", "a.mp3", .double(65), 9])
        XCTAssertEqual(SharedMediaRow(.file).fields(message(), nil), ["kind": "unsupported"])
    }

    func testAVoiceMessageSaysIfItWasPlayed() {
        let voice = file([.Audio(isVoice: true, duration: 7, title: nil, performer: nil, waveform: nil)])
        for consumed in [nil, false, true] {
            let row = SharedMediaRow(.voiceOrInstantVideo).fields(message(consumed: consumed), voice, author: "Noor")
            XCTAssertEqual([row["kind"], row["author"], row["duration"], row["consumed"], row["instantVideo"]], ["voice", "Noor", .double(7), consumed.map(Value.bool), false])
        }
    }
}
