import XCTest
import TelegramMediaImages
import TelegramCore
@testable import PeerMediaUI

func mediaMessage(
    id: Int32,
    timestamp: Int32,
    peerId: EnginePeer.Id = EnginePeer.Id(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(1)),
    namespace: Int32 = Namespaces.Message.Cloud,
    tags: EngineMessage.Tags = [.photoOrVideo],
    attributes: [EngineMessage.Attribute] = [],
    media: [EngineRawMedia] = []
) -> EngineRawMessage {
    return EngineRawMessage(stableId: UInt32(id), stableVersion: 0, id: EngineMessage.Id(peerId: peerId, namespace: namespace, id: id),
        globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: timestamp,
        flags: [], tags: tags, globalTags: [], localTags: [], customTags: [],
        forwardInfo: nil, author: nil, text: "", attributes: attributes, media: media,
        peers: EngineSimpleDictionary(), associatedMessages: EngineSimpleDictionary(), associatedMessageIds: [],
        associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
}

final class PeerMediaGridLayoutTests: XCTestCase {
    func testPhotoGridKeepsVisibleTilesWhileTheNextHistoryPageIsLoading() throws {
        func page(_ messages: [EngineRawMessage], loading: Bool) -> EngineRawMessageHistoryView {
            let entries = messages.map {
                EngineRawMessageHistoryEntry(message: $0, isRead: true, location: nil, monthLocation: nil, attributes: .init(authorIsContact: false))
            }
            return EngineRawMessageHistoryView(tag: nil, namespaces: .all, entries: entries, holeEarlier: loading, holeLater: loading, isLoading: loading)
        }
        let messages = (1 ... 72).map { mediaMessage(id: $0, timestamp: 100 + $0) }
        let current = page(messages, loading: false)
        let waiting = page([], loading: true)
        let empty = page([], loading: false)
        let next = page(Array(messages.prefix(12)), loading: true)
        XCTAssertNil(PeerMediaPhotosHistory.historyMessages(waiting, replacing: current))
        XCTAssertNil(PeerMediaPhotosHistory.historyMessages(nil, replacing: current))
        XCTAssertTrue(try XCTUnwrap(PeerMediaPhotosHistory.historyMessages(waiting, replacing: nil)).isEmpty)
        XCTAssertTrue(try XCTUnwrap(PeerMediaPhotosHistory.historyMessages(nil, replacing: nil)).isEmpty)
        XCTAssertTrue(try XCTUnwrap(PeerMediaPhotosHistory.historyMessages(empty, replacing: current)).isEmpty)
        XCTAssertEqual(PeerMediaPhotosHistory.historyMessages(next, replacing: current)?.map(\.id), messages.prefix(12).map(\.id))
    }

    func testPhotoSelectionPublishesOnlyPageKeysForMatchingMessageIds() {
        let messages = (1 ... 12).map { mediaMessage(id: $0, timestamp: 100 + $0) }
        let indexed = Dictionary(uniqueKeysWithValues: messages.map { (LoomMediaImages.key($0.id), $0) })
        let otherNamespace = mediaMessage(id: messages[0].id.id, timestamp: messages[0].timestamp, namespace: Namespaces.Message.Local)
        let outside = mediaMessage(id: 50, timestamp: messages[0].timestamp)
        let missing = [otherNamespace.id, outside.id]
        for indices in [[], [1], [0, 7], Array(3 ..< 10), Array(messages.indices)] {
            let selection = Set(missing + indices.map { messages[$0].id })
            let result = PeerMediaPhotosHistory.selected(selection, indexed: indexed)
            XCTAssertEqual(result.count, indices.count)
            for index in indices {
                XCTAssertEqual(result[LoomMediaImages.key(messages[index].id)], true)
            }
        }
        XCTAssertEqual(PeerMediaPhotosHistory.selected([], indexed: indexed).count, 0)
        XCTAssertEqual(PeerMediaPhotosHistory.selected([messages[0].id], indexed: [:]).count, 0)
    }
}
