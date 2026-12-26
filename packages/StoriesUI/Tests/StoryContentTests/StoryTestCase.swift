import AccountTestSupport
import Foundation
import LoomCompiler
import LoomCore
import NetworkPrimitives
import Postbox
import SwiftSignalKit
import TelegramCore
import XCTest
@testable import StoryContent

func storyStageDocument() throws -> Document {
    let package = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    return try LoomCompiler.compile(String(contentsOf: package.appendingPathComponent("Sources/StoriesUI/Loom/stories.viewer.stage.loom"), encoding: .utf8))
}

func author(_ id: Int64, username: String? = nil) -> EnginePeer {
    let peerId = PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(id))
    return .user(TelegramUser(id: peerId, accessHash: .personal(id), firstName: "Author", lastName: nil, username: username, phone: nil, photo: [], botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil))
}

func story(id: Int32 = 1, timestamp: Int32 = 0, isPublic: Bool = true, protected: Bool = false, username: String? = "storyowner", isMy: Bool = false) -> StoryContentItem {
    let media = TelegramMediaImage(imageId: MediaId(namespace: 0, id: Int64(id)), representations: [], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
    let item = EngineStoryItem(id: id, timestamp: timestamp, expirationTimestamp: Int32.max, media: EngineMedia(media), alternativeMediaList: [], mediaAreas: [], text: "", entities: [], views: nil, privacy: nil, isPinned: false, isExpired: false, isPublic: isPublic, isPending: false, isCloseFriends: !isPublic, isContacts: false, isSelectedContacts: false, isForwardingDisabled: protected, isEdited: false, isMy: isMy, myReaction: nil, forwardInfo: nil, music: nil, author: nil, folderIds: [])
    return StoryContentItem(position: nil, dayCounters: nil, peer: author(100, username: username), storyItem: item, itemPeer: nil)
}

final class StoryServer: SilentServer {
    private let log = Atomic<[Data]>(value: [])
    var requests: [Data] { log.with { $0 } }

    static func incrementStoryViews(userId: Int32, ids: [Int32]) -> Data { payload(-1308456197, userId, ids) }
    static func getStoriesViews(userId: Int32, ids: [Int32]) -> Data { payload(685862088, userId, ids) }

    private static func payload(_ function: Int32, _ userId: Int32, _ ids: [Int32]) -> Data {
        let inputPeerUser: Int32 = -571955892, vector: Int32 = 481674261
        let words = [function, inputPeerUser, userId, 0, userId, 0, vector, Int32(ids.count)] + ids
        return Data(words.flatMap { word in (0 ..< 4).map { UInt8(truncatingIfNeeded: word >> (8 * $0)) } })
    }

    override func add(_ request: NetworkEngineRequest) -> Disposable {
        _ = log.modify { $0 + [request.payload] }
        return EmptyDisposable
    }
}

class StoryTestCase: XCTestCase {
    static let ownId = author(100).id

    let server = StoryServer()
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)

    override func tearDown() {
        AccountManager<TelegramAccountManagerTypes>.sharedQueue.sync {}
        Postbox.sharedQueue.sync { try? FileManager.default.removeItem(at: root) }
        super.tearDown()
    }

    func open(_ fill: @escaping (Transaction) -> Void) throws -> Account {
        _ = AccountFixture.environment
        let fixture = AccountFixture(at: root.path)
        return try first(fixture.open(version: "StoryContentTests", server: server, peerId: Self.ownId, fill: fill))
    }

    func first<T>(_ signal: Signal<T, NoError>, line: UInt = #line) throws -> T {
        var result: T?
        let disposable = (signal |> take(1) |> deliverOnMainQueue).start(next: { result = $0 })
        defer { disposable.dispose() }
        wait("a value", line: line) { result != nil }
        return try XCTUnwrap(result, line: line)
    }

    func read<T>(_ account: Account, _ body: @escaping (Transaction) -> T) throws -> T {
        try first(account.postbox.transaction(body))
    }

    func wait(_ what: String, line: UInt = #line, until done: () -> Bool) {
        let end = Date().addingTimeInterval(30)
        while !done(), Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.005)) }
        XCTAssertTrue(done(), what, line: line)
    }
}
