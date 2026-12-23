@testable import ClientApp
import LoomCore
import Postbox
import SwiftSignalKit
import TelegramCore
import XCTest

final class ClientReplyTests: XCTestCase {
    func testTapOnAStickerReplyLoadsTheOriginalMessage() throws {
        try checkReply(accessibility: false)
    }

    func testAccessibilityOnARoundVideoReplyLoadsTheOriginalMessage() throws {
        try checkReply(accessibility: true)
    }

    func testAClearedHistoryIsReadThoughItHasNoRow() throws {
        let sample = try SampleApp(self, opensSettings: false)
        for (number, lines) in [(Int64(43), 0), (44, 1)] {
            let peer = ClientSample.user(number, "Robin \(number)").peer, place = PeerAndThreadId(peerId: peer.id, threadId: nil)
            func unread() -> Int32? { first(sample.account.postbox.transaction { $0.getCombinedPeerReadState(peer.id)?.count }) ?? nil }
            let _ = first(sample.account.postbox.transaction { transaction in
                transaction.updatePeersInternal([peer]) { $1 }
                let messages = (0 ... lines).map { index in
                    StoreMessage(id: MessageId(peerId: peer.id, namespace: Namespaces.Message.Cloud, id: Int32(index + 1)), customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: 1_700_000_000 + Int32(index), flags: [.Incoming],
                                 tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: peer.id, text: index < lines ? "Line" : "", attributes: [], media: index < lines ? [] : [TelegramMediaAction(action: .historyCleared)])
                }
                ClientSample.keep(messages, in: peer.id, last: Int32(lines + 1), unread: Int32(lines + 1), transaction)
            })
            XCTAssertEqual(unread(), Int32(lines + 1))
            sample.app.main?.open(place)
            try sample.settle("read chat \(number)") { sample.history?.place == place && unread() == 0 }
        }
    }

    private func checkReply(accessibility: Bool) throws {
        let sample = try SampleApp(self), peer = ClientSample.user(42, "Robin Fisher").peer
        let ids = (1 ... 100).map { MessageId(peerId: peer.id, namespace: Namespaces.Message.Cloud, id: Int32($0)) }
        let size = PixelDimensions(width: 128, height: 128)
        func file(_ id: Int64, _ type: String, _ attributes: [TelegramMediaFileAttribute]) -> TelegramMediaFile {
            TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.LocalFile, id: id), partialReference: nil, resource: LocalFileMediaResource(fileId: id),
                              previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: type, size: nil, attributes: attributes, alternativeRepresentations: [])
        }
        let sticker = file(8101, "image/webp", [.Sticker(displayText: "", packReference: nil, maskData: nil), .ImageSize(size: size)])
        let round = file(8102, "video/mp4", [.Video(duration: 4, size: size, flags: .instantRoundVideo, preloadSize: nil, coverTime: nil, videoCodec: nil)])
        let reply = ReplyMessageAttribute(messageId: ids[0], threadMessageId: nil, quote: nil, isQuote: false, innerSubject: nil)
        let account = sample.account.peerId
        let keys = try XCTUnwrap(first(sample.account.postbox.transaction { transaction -> [Int] in
            transaction.updatePeersInternal([peer]) { $1 }
            let messages = ids.map { id -> StoreMessage in
                let media: [Media] = id.id == 99 ? [sticker] : id.id == 100 ? [round] : []
                return StoreMessage(id: id, customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: 1_700_000_000 + id.id, flags: id.id == 100 ? [] : [.Incoming],
                                    tags: ClientSampleChannels.tags(media), globalTags: [], localTags: [], forwardInfo: nil, authorId: id.id == 100 ? account : peer.id,
                                    text: media.isEmpty ? "Line \(id.id)" : "", attributes: media.isEmpty ? [] : [reply], media: media)
            }
            ClientSample.keep(messages, in: peer.id, last: 100, transaction)
            return [ids[0], ids[98], ids[99]].compactMap { transaction.getMessage($0).map { Int($0.stableId) } }
        }))
        guard keys.count == 3 else { return XCTFail("Missing sample messages") }
        try sample.tap("settings-close")
        let chats = try XCTUnwrap(sample.app.screens["chats"])
        chats.send("open", [.string("chat-\(peer.id.toInt64())")])
        func loaded(_ key: Int) -> Bool { sample.app.screens["history"]?.value("rows").asList?.contains { $0.fields?["k"]?.asInt == key } == true }
        try sample.settle("floating media") { loaded(keys[2]) }
        XCTAssertFalse(loaded(keys[0]))
        let stickerPanel = "reply-\(keys[1])", roundPanel = "reply-\(keys[2])"
        XCTAssertTrue(sample.shows(stickerPanel))
        XCTAssertTrue(sample.shows(roundPanel))
        if accessibility {
            let history = try XCTUnwrap(sample.app.screens["history"])
            XCTAssertEqual(history.emitted?("drawnRow", [.int(keys[2]), "reply", 0]), true)
        } else {
            try sample.tap(stickerPanel)
        }
        try sample.settle("original message") { loaded(keys[0]) }
        func highlighted() -> [String] { sample.app.screens["history"]?.value("ix").fields?.filter { $0.value.fields?["mh"] != nil }.map(\.key) ?? [] }
        try sample.settle("a highlight") { highlighted() == ["\(keys[0])"] }
        try sample.settle("no highlight") { highlighted().isEmpty }
    }
}
