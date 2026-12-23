@testable import ClientApp
import Foundation
import LoomCore
import Postbox
import TelegramCore
import XCTest

final class ClientNewsRecordTests: XCTestCase {
    private let channel = SamplePeers.channel(7)

    private func records(_ sample: SampleApp) throws -> ClientNewsRecord {
        try sample.settle("open account") { sample.app.main != nil }
        let main = try XCTUnwrap(sample.app.main)
        let pictures = ClientPictures(sample.account)
        let media = ClientMedia(sample.account, engine: main.engine, pictures: pictures)
        let screen = try sample.app.screen("client.window") { _ in }
        return try ClientNewsRecord(app: sample.app, screen: screen, labels: main.labels,
                                    avatars: ClientAvatars(main.labels, pictures: pictures), media: media)
    }

    private func post(_ message: Message, album: [Message] = []) -> ClientNews.Post {
        ClientNews.Post(key: "article", channel: channel, target: album.first?.id ?? message.id, body: message, messages: album.isEmpty ? [message] : album, date: 99)
    }

    func testReaderUsesPostIdentityAndMeasuredTextWithoutExposingSpoilers() throws {
        let sample = try SampleApp(self, opensSettings: false)
        let records = try records(sample)
        let message = SamplePeers.service(.historyCleared, in: channel, by: channel).withUpdatedMedia([]).withUpdatedText("Rain hidden")
            .withUpdatedAttributes([ViewCountMessageAttribute(count: 12), TextEntitiesMessageAttribute(entities: [
                MessageTextEntity(range: 0 ..< 4, type: .Bold), MessageTextEntity(range: 5 ..< 11, type: .Spoiler),
                MessageTextEntity(range: 5 ..< 11, type: .TextUrl(url: "https://example.org/hidden")),
            ])])
        let compact = try XCTUnwrap(records.row(post(message), key: 41, width: 300, expanded: false).fields)
        let row = try XCTUnwrap(records.row(post(message), key: 41, width: 300, expanded: true).fields)
        XCTAssertEqual(row["identity"], compact["identity"])
        XCTAssertEqual(row["key"], 41)
        XCTAssertEqual(row["timeDate"], 99)
        XCTAssertEqual(row["label"], "Channel")
        XCTAssertFalse(try XCTUnwrap(row["value"]?.asString).contains("hidden"))
        XCTAssertEqual(row["value"], compact["value"])
        XCTAssertFalse(try XCTUnwrap(compact["text"]?.asList?.first?.fields?["text"]?.asString).contains("hidden"))
        let detail = try XCTUnwrap(row["x"]?.fields)
        let body = try XCTUnwrap(detail["body"]?.fields)
        let spans = try XCTUnwrap(body["s"]?.asList)
        XCTAssertEqual(spans.first?.fields?["weight"], "semibold")
        XCTAssertFalse(spans.contains { $0.fields?["link"] != nil || $0.fields?["text"]?.asString?.contains("hidden") == true })
        XCTAssertEqual(body["w"]?.asDouble, 226)
        XCTAssertGreaterThan(try XCTUnwrap(body["h"]?.asDouble), 0)
        XCTAssertEqual(detail["actions"]?.fields?["views"], 12)
    }

    func testReactionWrapAccountsForEachLineAndKeepsChipActions() throws {
        let sample = try SampleApp(self, opensSettings: false)
        let records = try records(sample)
        let message = SamplePeers.service(.historyCleared, in: channel, by: channel).withUpdatedMedia([]).withUpdatedText("Rain")
        let chips: [Value] = ["👍", "🔥"].map { ["id": .string("b:" + $0), "emoji": .string($0), "count": "1", "chosen": true] }
        let reactions: Value = ["chips": .list(chips), "canReact": true]
        func height(_ width: CGFloat) throws -> Double {
            let row = records.row(post(message), key: 17, width: width, expanded: true, reactions: reactions)
            let detail = try XCTUnwrap(row.fields?["x"]?.fields)
            let bar = try XCTUnwrap(detail["reactions"]?.fields)
            XCTAssertEqual(bar["canReact"], true)
            let first = try XCTUnwrap(bar["chips"]?.asList?.first?.fields)
            XCTAssertEqual(first["id"], "b:👍")
            XCTAssertEqual(first["chosen"], true)
            XCTAssertGreaterThan(try XCTUnwrap(first["w"]?.asDouble), 46)
            let actionY = try XCTUnwrap(detail["actions"]?.fields?["y"]?.asDouble)
            return actionY - (try XCTUnwrap(bar["y"]?.asDouble))
        }
        XCTAssertEqual(try height(450), 28 + 4)
        XCTAssertEqual(try height(164), 62 + 4)
    }

    func testAlbumGeometryIncludesOnlyVisibleMediaInBothModes() throws {
        let sample = try SampleApp(self, opensSettings: false)
        let records = try records(sample)
        let item = TelegramMediaImageRepresentation(dimensions: PixelDimensions(width: 320, height: 180), resource: LocalFileMediaResource(fileId: 12),
                                                    progressiveSizes: [], immediateThumbnailData: nil)
        let photo = TelegramMediaImage(imageId: MediaId(namespace: Namespaces.Media.LocalImage, id: 12), representations: [item],
                                       immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
        let message = SamplePeers.service(.historyCleared, in: channel, by: channel).withUpdatedMedia([photo])
        let hidden = message.withUpdatedId(id: MessageId(peerId: channel.id, namespace: message.id.namespace, id: 2))
            .withUpdatedAttributes([MediaSpoilerMessageAttribute()])
        let album = post(message, album: [hidden, message])
        let compact = records.row(album, key: 4, width: 400, expanded: false)
        let expanded = records.row(album, key: 4, width: 400, expanded: true)
        let detail = try XCTUnwrap(expanded.fields?["x"]?.fields)
        let tiles = try XCTUnwrap(detail["tiles"]?.asList)
        XCTAssertEqual(tiles.count, 1)
        XCTAssertEqual(tiles.first?.fields?["image"], compact.fields?["thumb"])
        XCTAssertEqual(tiles.first?.fields?["w"]?.asDouble, 326)
        XCTAssertEqual(detail["galleryH"]?.asDouble, 183)
        XCTAssertEqual(records.row(post(hidden), key: 5, width: 400, expanded: false).fields?["thumb"], "")
        XCTAssertEqual(records.row(post(hidden), key: 5, width: 400, expanded: true).fields?["x"]?.fields?["tiles"], [])
    }
}
