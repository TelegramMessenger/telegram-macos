import AccountTestSupport
import TelegramCore
import XCTest
@testable import ChatPermissions

final class CopyProtectionTests: XCTestCase {
    private func group(_ role: TelegramGroupRole, flags: TelegramGroupFlags = []) -> TelegramGroup {
        testGroup(role, flags: flags)
    }

    private func channel(isGroup: Bool, creator: Bool = false, admin: Bool = false, flags: TelegramChannelFlags = []) -> TelegramChannel {
        testChannel(admin ? [.canDeleteMessages] : nil, info: isGroup ? .group(.init(flags: [])) : .broadcast(.init(flags: [])), flags: creator ? flags.union(.isCreator) : flags)
    }

    private func bareMessage(peerId: EnginePeer.Id, flags: EngineMessage.Flags = []) -> EngineRawMessage {
        EngineRawMessage(stableId: 1, stableVersion: 0, id: EngineMessage.Id(peerId: peerId, namespace: Namespaces.Message.Cloud, id: 10), globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: 0, flags: flags, tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: nil, author: nil, text: "Text", attributes: [], media: [], peers: EngineSimpleDictionary(), associatedMessages: EngineSimpleDictionary(), associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
    }

    func testBasicGroupAppliesFlagForEveryRole() {
        for role in [TelegramGroupRole.member, .admin(.init(rights: [.canDeleteMessages]), rank: nil), .creator(rank: nil)] {
            XCTAssertFalse(group(role).isCopyProtected(cachedData: nil))
            XCTAssertTrue(group(role, flags: [.copyProtectionEnabled]).isCopyProtected(cachedData: nil))
            XCTAssertTrue(chatExportIsRestricted(peer: group(role, flags: [.copyProtectionEnabled]), cachedData: nil))
            XCTAssertTrue(testMessage(in: group(role, flags: [.copyProtectionEnabled])).isCopyProtected(cachedData: nil))
        }
    }

    func testChannelsApplyFlagForEveryRole() {
        for isGroup in [false, true] {
            for (creator, admin) in [(false, false), (false, true), (true, false), (true, true)] {
                let open = channel(isGroup: isGroup, creator: creator, admin: admin)
                let locked = channel(isGroup: isGroup, creator: creator, admin: admin, flags: [.copyProtectionEnabled])
                XCTAssertFalse(open.isCopyProtected(cachedData: nil))
                XCTAssertTrue(locked.isCopyProtected(cachedData: nil))
                XCTAssertTrue(chatExportIsRestricted(peer: locked, cachedData: nil))
                XCTAssertTrue(testMessage(in: locked).isCopyProtected(cachedData: nil))
            }
        }
    }

    func testPrivateChatUsesCachedUserFlagsAndIgnoresThemForGroups() {
        let peerOnly = CachedUserData().withUpdatedFlags(.copyProtectionEnabled)
        let mineOnly = CachedUserData().withUpdatedFlags(.myCopyProtectionEnabled)
        let both = CachedUserData().withUpdatedFlags([.copyProtectionEnabled, .myCopyProtectionEnabled])
        XCTAssertFalse(friend.isCopyProtected(cachedData: nil))
        XCTAssertFalse(friend.isCopyProtected(cachedData: CachedUserData()))
        XCTAssertTrue(friend.isCopyProtected(cachedData: peerOnly))
        XCTAssertTrue(friend.isCopyProtected(cachedData: mineOnly))
        XCTAssertTrue(friend.isCopyProtected(cachedData: both))
        XCTAssertFalse(group(.member).isCopyProtected(cachedData: both))
        XCTAssertFalse(channel(isGroup: false).isCopyProtected(cachedData: both))
        XCTAssertFalse(testMessage(in: friend).isCopyProtected(cachedData: CachedUserData()))
        XCTAssertTrue(testMessage(in: friend).isCopyProtected(cachedData: peerOnly))
        XCTAssertTrue(testMessage(in: friend).isCopyProtected(cachedData: mineOnly))
    }

    func testSecretChatAndExplicitPeerFallback() {
        let secret = TelegramSecretChat(id: EnginePeer.Id(namespace: Namespaces.Peer.SecretChat, id: ._internalFromInt64Value(5)), creationDate: 0, regularPeerId: friend.id, accessHash: 0, role: .creator, embeddedState: .active, messageAutoremoveTimeout: nil)
        XCTAssertFalse(secret.isCopyProtected(cachedData: nil))
        XCTAssertTrue(secret.isCopyProtected(cachedData: CachedUserData().withUpdatedFlags(.copyProtectionEnabled)))
        XCTAssertTrue(chatExportIsRestricted(peer: secret, cachedData: nil))
        XCTAssertFalse(chatExportIsRestricted(peer: friend, cachedData: nil))
        XCTAssertTrue(chatExportIsRestricted(peer: friend, cachedData: CachedUserData().withUpdatedFlags(.copyProtectionEnabled)))
        XCTAssertTrue(chatExportIsRestricted(peer: friend, cachedData: CachedUserData().withUpdatedFlags(.myCopyProtectionEnabled)))

        let protectedGroup = group(.creator(rank: nil), flags: [.copyProtectionEnabled])
        let detachedGroupMessage = bareMessage(peerId: protectedGroup.id)
        XCTAssertFalse(detachedGroupMessage.isCopyProtected(cachedData: nil))
        XCTAssertTrue(detachedGroupMessage.isCopyProtected(cachedData: nil, peer: protectedGroup))

        let detachedUserMessage = bareMessage(peerId: friend.id)
        let lockedUser = CachedUserData().withUpdatedFlags(.copyProtectionEnabled)
        XCTAssertFalse(detachedUserMessage.isCopyProtected(cachedData: lockedUser))
        XCTAssertTrue(detachedUserMessage.isCopyProtected(cachedData: lockedUser, peer: friend))
        XCTAssertTrue(bareMessage(peerId: friend.id, flags: [.CopyProtected]).isCopyProtected(cachedData: nil))
    }

    func testLoadedMessagesOfAProtectedPrivateChatAreMarked() throws {
        let chats = try PrivateChats()
        defer { chats.close() }
        let timed = testMessage(in: friend, attributes: [AutoremoveTimeoutMessageAttribute(timeout: 10, countdownBeginTime: nil)], media: [testFile("video/mp4", [.Video(duration: 1, size: PixelDimensions(width: 1, height: 1), flags: [], preloadSize: nil, coverTime: nil, videoCodec: nil)])])
        XCTAssertEqual(try chats.value(chats.engine.markingCopyProtected([chats.open, chats.locked, timed])).map { $0.isCopyProtected() }, [false, true, true])
        XCTAssertEqual(try chats.value(chats.engine.copyProtectedChats([chats.open.id.peerId, chats.locked.id.peerId])), [chats.locked.id.peerId])
    }
}
