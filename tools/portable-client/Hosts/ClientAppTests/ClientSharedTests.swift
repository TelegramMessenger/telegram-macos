@testable import ClientApp
import Foundation
import LoomCore
import Postbox
import TelegramCore
import XCTest

final class ClientSharedTests: XCTestCase {
    private let person = SamplePeers.id(5)
    private let channel = SamplePeers.id(5, Namespaces.Peer.CloudChannel)

    private func message(_ id: Int32, _ text: String = "", _ media: [Media] = [], _ marks: [(Range<Int>, MessageTextEntityType)] = []) -> Message {
        let entities = marks.map { MessageTextEntity(range: $0.0, type: $0.1) }
        return Message(stableId: UInt32(id), stableVersion: 0, id: MessageId(peerId: person, namespace: Namespaces.Message.Cloud, id: id), globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil,
                       timestamp: 1_700_000_000, flags: [.Incoming], tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: nil, author: nil, text: text,
                       attributes: entities.isEmpty ? [] : [TextEntitiesMessageAttribute(entities: entities)], media: media, peers: SimpleDictionary(), associatedMessages: SimpleDictionary(), associatedMessageIds: [],
                       associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
    }

    private func file(_ attributes: [TelegramMediaFileAttribute], size: Int64? = nil, previews: [TelegramMediaImageRepresentation] = []) -> TelegramMediaFile {
        TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.LocalFile, id: 1), partialReference: nil, resource: LocalFileMediaResource(fileId: 1), previewRepresentations: previews, videoThumbnails: [], immediateThumbnailData: nil,
                          mimeType: "", size: size, attributes: attributes, alternativeRepresentations: [])
    }

    private func picture(_ side: Int32) -> TelegramMediaImageRepresentation {
        TelegramMediaImageRepresentation(dimensions: PixelDimensions(width: side * 2, height: side), resource: LocalFileMediaResource(fileId: Int64(side)), progressiveSizes: [], immediateThumbnailData: nil)
    }

    private func row(_ message: Message, _ kind: ClientSharedKind) -> [String: Value] { ClientSharedRow.value(message, kind, author: "Noor", image: "picture").fields?.reduce(into: [:]) { $0[$1.key] = $1.value } ?? [:] }

    func testAWindowGrowsOnceForEachPageThatArrived() {
        var window = ClientSharedWindow()
        XCTAssertFalse(window.grow())
        window.receive(count: 3, earlier: true, hole: false, loading: false)
        XCTAssertTrue(window.grow())
        XCTAssertEqual(window.limit, ClientSharedWindow.page)
        XCTAssertFalse(window.grow())
        window.receive(count: 60, earlier: true, hole: false, loading: false)
        XCTAssertTrue(window.grow())
        XCTAssertEqual(window.limit, 2 * ClientSharedWindow.page)
    }

    func testAWindowStopsAtTheOldestMessage() {
        var window = ClientSharedWindow()
        window.receive(count: 2, earlier: false, hole: false, loading: false)
        XCTAssertFalse(window.hasMore)
        XCTAssertFalse(window.grow())
        XCTAssertEqual(window.limit, ClientSharedWindow.probe)
    }

    func testAWindowWaitsForMessagesTheServerStillSends() {
        var window = ClientSharedWindow()
        window.receive(count: 1, earlier: false, hole: true, loading: false)
        XCTAssertTrue(window.isFetching)
        XCTAssertFalse(window.grow())
        window.receive(count: 0, earlier: false, hole: true, loading: true)
        XCTAssertFalse(window.grow())
        window.receive(count: 3, earlier: false, hole: true, loading: false)
        XCTAssertFalse(window.isFetching)
        XCTAssertTrue(window.grow())
    }

    func testEveryMessageHasItsOwnKeyThatLeadsBackToIt() {
        let ids = [person, channel, SamplePeers.id(-9, Namespaces.Peer.SecretChat)].flatMap { peer in
            [Namespaces.Message.Cloud, Namespaces.Message.Local, Int32.min, Int32.max].flatMap { space in
                [Int32.min, -1, 1, 11, Int32.max].map { MessageId(peerId: peer, namespace: space, id: $0) }
            }
        }
        let keys = ids.map(ClientSharedRow.key)
        XCTAssertEqual(Set(keys).count, ids.count)
        XCTAssertEqual(keys.map(ClientSharedRow.id), ids)
    }

    func testInvalidKeysDoNotOpenAnotherMessage() {
        for key in ["members", "5.0", "5.0.1.2", ".5.0.1", "5..0.1", "5.0.1.", "5.x.0.1", "5.0.x", "9223372036854775808.0.1",
                    "5.-2147483649.1", "5.2147483648.1", "5.0.-2147483649", "5.0.2147483648"] {
            XCTAssertNil(ClientSharedRow.id(key), key)
        }
    }

    func testAFileRowKeepsNameAndSize() {
        let fields = row(message(1, "", [file([.FileName(fileName: "plan.pdf")], size: 2048)]), .files)
        XCTAssertEqual(fields["name"], "plan.pdf")
        XCTAssertEqual(fields["bytes"], 2048)
        XCTAssertEqual(row(message(1, "", [file([])]), .files)["bytes"], .null)
    }

    func testOnlyVideosHaveALength() {
        let size = PixelDimensions(width: 2, height: 2)
        XCTAssertEqual(row(message(1, "", [file([.Video(duration: 4, size: size, flags: [], preloadSize: nil, coverTime: nil, videoCodec: nil)])]), .media)["seconds"], .double(4))
        XCTAssertEqual(row(message(1, "", [TelegramMediaImage(imageId: MediaId(namespace: 0, id: 1), representations: [picture(90)], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])]), .media)["seconds"], .null)
    }

    func testALinkRowTakesTheAddressFromTheText() {
        let text = "🙂 www.example.org/a and mail", marks: [(Range<Int>, MessageTextEntityType)] = [(3 ..< 20, .Url), (25 ..< 29, .TextUrl(url: "https://example.com")), (0 ..< 2, .Bold)]
        let shared = message(1, text, [], marks)
        XCTAssertEqual(ClientSharedRow.links(shared), ["www.example.org/a", "https://example.com"])
        XCTAssertEqual(row(shared, .links)["host"], "example.org")
        XCTAssertEqual(row(shared, .links)["text"], .string(text))
        XCTAssertEqual(row(message(1, "a.b", [], [(0 ..< 3, .Url)]), .links)["text"], "")
        XCTAssertEqual(ClientSharedRow.links(message(1, "a.b", [], [(0 ..< 90, .Url), (40 ..< 60, .Url)])), ["a.b"])
    }

    func testALinkWithoutASchemeMayHoldAnotherAddress() {
        for link in ["web.archive.org/web/2020/https://example.org", "example.org/?u=https://example.com", "localhost:3000/a", "example.org"] {
            XCTAssertEqual(ClientLink.address(link), "https://" + link)
        }
        for link in ["https://example.org/?u=http://example.com", "HTTP://example.org", "tg://resolve?domain=durov"] { XCTAssertEqual(ClientLink.address(link), link) }
        XCTAssertEqual(ClientSharedRow.host("example.org/?u=https://example.com"), "example.org")
    }

    func testALinkRowPrefersThePreviewOfThePage() {
        let page = TelegramMediaWebpageLoadedContent(url: "https://example.org/knots", displayUrl: "", hash: 0, type: nil, websiteName: "Example", title: nil, text: "How to tie", embedUrl: nil, embedType: nil, embedSize: nil, duration: nil,
                                                     author: nil, isMediaLargeByDefault: nil, imageIsVideoCover: false, image: nil, file: file([], previews: [picture(300)]), story: nil, attributes: [], instantPage: nil)
        let shared = message(1, "see this", [TelegramMediaWebpage(webpageId: MediaId(namespace: 0, id: 1), content: .Loaded(page))]), fields = row(shared, .links)
        XCTAssertEqual(fields["name"], "Example")
        XCTAssertEqual(fields["text"], "How to tie")
        XCTAssertEqual(fields["link"], "https://example.org/knots")
        XCTAssertEqual(ClientSharedStill(shared)?.stretch, 2)
    }

    func testMusicAndVoiceRowsCarryWhatTheListShows() {
        let music = row(message(1, "", [file([.FileName(fileName: "a.mp3"), .Audio(isVoice: false, duration: 65, title: "Tone", performer: "Noor", waveform: nil)], size: 9)]), .music)
        XCTAssertEqual([music["title"], music["performer"], music["fileName"], music["duration"], music["size"]], ["Tone", "Noor", "a.mp3", .double(65), 9])
        let voice = row(message(1, "", [file([.Audio(isVoice: true, duration: 7, title: nil, performer: nil, waveform: nil)])]), .voice)
        XCTAssertEqual([voice["author"], voice["duration"]], ["Noor", .double(7)])
    }

    func testAPictureCoversItsTile() {
        let tile = CGRect(x: 10, y: 20, width: 80, height: 80)
        XCTAssertEqual(ClientShared.cover(tile, CGSize(width: 320, height: 160)), CGRect(x: -30, y: 20, width: 160, height: 80))
        XCTAssertEqual(ClientShared.cover(tile, CGSize(width: 40, height: 80)), CGRect(x: 10, y: -20, width: 80, height: 160))
        XCTAssertNil(ClientShared.cover(tile, .zero))
    }

    func testAThumbnailIsTheSmallestSizeThatFillsATile() {
        XCTAssertEqual(ClientSharedStill.chosen([picture(1280), picture(90), picture(320)])?.dimensions.height, 320)
        XCTAssertEqual(ClientSharedStill.chosen([picture(40), picture(90)])?.dimensions.height, 90)
        XCTAssertEqual(ClientSharedStill.chosen([picture(65536), picture(90)])?.dimensions.height, 65536)
        XCTAssertNil(ClientSharedStill.chosen([]))
    }
}
