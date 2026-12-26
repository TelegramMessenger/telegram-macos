import AccountTestSupport
import LoomCore
import LoomTelegramAPI
import Postbox
import SwiftSignalKit
import TelegramCore
import XCTest
@testable import TelegramEngineBackend

final class CopyProtectionBackendTests: XCTestCase {
    private func bareMessage(peerId: PeerId, flags: MessageFlags = [], media: [Media] = []) -> Message {
        Message(stableId: 1, stableVersion: 0, id: MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: 1), globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: 1, flags: flags, tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: nil, author: nil, text: "Text", attributes: [], media: media, peers: SimpleDictionary(), associatedMessages: SimpleDictionary(), associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
    }

    func testPollVotersFollowTheCopyProtectionOfTheChat() {
        let ada = PickerPeers.user(12, "Ada")
        let openGroup = PickerPeers.group(20, "Group")
        let lockedGroupCreator = PickerPeers.group(20, "Group", role: .creator(rank: nil), flags: [.copyProtectionEnabled])
        let lockedChannelAdmin = PickerPeers.channel(21, "Channel", flags: [.copyProtectionEnabled], rights: [.canPostMessages])
        let lockedChannelCreator = PickerPeers.channel(21, "Channel", flags: [.isCreator, .copyProtectionEnabled], rights: [.canPostMessages])
        let lockedUser = CachedUserData().withUpdatedFlags(.copyProtectionEnabled)
        let mineLocked = CachedUserData().withUpdatedFlags(.myCopyProtectionEnabled)

        XCTAssertTrue(PollVoterPages.allowsCopying(bareMessage(peerId: openGroup.id), peer: openGroup, cachedData: nil))
        XCTAssertFalse(PollVoterPages.allowsCopying(bareMessage(peerId: openGroup.id), peer: nil, cachedData: nil))
        XCTAssertFalse(PollVoterPages.allowsCopying(bareMessage(peerId: lockedGroupCreator.id), peer: lockedGroupCreator, cachedData: nil))
        XCTAssertFalse(PollVoterPages.allowsCopying(bareMessage(peerId: lockedChannelAdmin.id), peer: lockedChannelAdmin, cachedData: nil))
        XCTAssertFalse(PollVoterPages.allowsCopying(bareMessage(peerId: lockedChannelCreator.id), peer: lockedChannelCreator, cachedData: nil))
        XCTAssertFalse(PollVoterPages.allowsCopying(bareMessage(peerId: ada.id), peer: ada, cachedData: lockedUser))
        XCTAssertFalse(PollVoterPages.allowsCopying(bareMessage(peerId: ada.id), peer: ada, cachedData: mineLocked))
        XCTAssertTrue(PollVoterPages.allowsCopying(bareMessage(peerId: ada.id), peer: ada, cachedData: CachedUserData()))
    }

    func testReadsOfAProtectedPrivateChatCarryNoPicture() throws {
        let chats = try PrivateChats()
        defer { chats.close() }
        let visibility = LoomTelegramReadVisibility(hiddenPeerIds: [], isPrivate: false) { _ in true }
        let backend = LoomTelegramEngineReadBackend(engine: chats.engine, accountManager: chats.manager, visibility: .single(visibility))
        func picture(_ message: Message) throws -> String? {
            let peer = telegramReadPeerKey(message.id.peerId), arguments = try XCTUnwrap(TelegramReadArguments(validating: .chatsLastMessages, values: [.string(peer), 1]))
            let page = try chats.value(Signal { subscriber in
                ActionDisposable(action: backend.start(.chatsLastMessages, arguments: arguments, emit: { subscriber.putNext($0) }, complete: { subscriber.putCompletion() }))
            } |> filter { $0.asList?.isEmpty == false })
            guard case let .record(record)? = page.asList?.first, case let .record(media)? = record["media"]?.asList?.first else { return "no picture record" }
            return media["image"]?.asString
        }
        XCTAssertEqual(try picture(chats.open), "photo:message:0:2:0:1")
        XCTAssertNil(try picture(chats.locked))
    }
}
