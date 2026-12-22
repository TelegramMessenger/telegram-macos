import Foundation
import LoomCore
import Postbox
import TelegramCore
import XCTest
@testable import PreviewSenderUI

final class PreviewSenderRowItemTests: XCTestCase {
    private final class ReversedLayout: PreviewSenderGroupedLayoutHost {
        let messages: [Message]
        let dimensions = CGSize(width: 300, height: 120)
        var count: Int { messages.count }

        init(_ messages: [Message]) {
            self.messages = messages.reversed()
        }

        func measure(_ size: CGSize, preview: Bool) {}

        func frame(at index: Int) -> CGRect {
            CGRect(x: CGFloat(index) * 100, y: 10, width: 90, height: 80)
        }
    }

    override func tearDown() {
        PreviewSenderChatHooks.install(PreviewSenderChatHooks())
        super.tearDown()
    }

    func testAlbumTilesKeepTheirOwnPreviewFrameAndActionWhenTheLayoutReordersThem() throws {
        var hooks = PreviewSenderChatHooks()
        hooks.makeGroupedLayout = { ReversedLayout($0) }
        PreviewSenderChatHooks.install(hooks)
        let urls = ["a", "b", "c"].map { URL(fileURLWithPath: "/tmp/\($0).jpg") }
        let messages = urls.indices.map { index -> Message in
            Message(
                stableId: UInt32(index), stableVersion: 0, id: MessageId(peerId: PeerId(0), namespace: 0, id: Int32(index)),
                globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: 0, flags: [], tags: [], globalTags: [], localTags: [], customTags: [],
                forwardInfo: nil, author: nil, text: "", attributes: [],
                media: [TelegramMediaImage(imageId: MediaId(namespace: Namespaces.Media.LocalImage, id: Int64(index)), representations: [], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])],
                peers: SimpleDictionary(), associatedMessages: SimpleDictionary(), associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:]
            )
        }
        var deleted: [URL] = []
        let album = MediaGroupPreviewRowItem(
            CGSize(width: 320, height: 300),
            messages: messages,
            urls: urls,
            keyForURL: { $0.lastPathComponent },
            previewNames: [urls[1]: "previewRendering:b"],
            spoilers: [false, false, false],
            payAmount: nil,
            edit: { _ in },
            paint: { _ in },
            delete: { deleted.append($0) }
        )

        XCTAssertEqual(album.height, 120)
        XCTAssertEqual(Set(album.items.keys), ["a.jpg", "b.jpg", "c.jpg"])
        XCTAssertEqual(album.items["b.jpg"]?.facts.preview, "previewRendering:b")
        XCTAssertNil(album.items["a.jpg"]?.facts.preview)
        album.items["c.jpg"]?.delete?()
        XCTAssertEqual(deleted, [urls[2]])

        guard case let .record(geometry) = album.geometry(size: CGSize(width: 320, height: 130)),
              case let .list(tiles)? = geometry["tiles"] else {
            return XCTFail("The album geometry must hold a list of tiles")
        }
        let keys = tiles.map { tile -> String? in
            guard case let .record(fields) = tile else { return nil }
            return fields["key"]?.asString
        }
        let offsets = tiles.map { tile -> Double? in
            guard case let .record(fields) = tile else { return nil }
            return fields["x"]?.asDouble
        }
        XCTAssertEqual(keys, ["c.jpg", "b.jpg", "a.jpg"])
        XCTAssertEqual(offsets, [0, 100, 200])
        XCTAssertEqual(geometry["albumWidth"]?.asDouble, 300)
    }
}
