import Foundation
import XCTest
import TelegramCore
import ChatModeTypes; import Localization; import TelegramUtils
@testable import ChatPermissions

final class ChatHistoryEntryIdTests: XCTestCase {
    func testStableIdentityMediaIdsAndSetMembership() {
        let peerId = EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(1)); func msg(_ stableId: UInt32, _ text: String) -> EngineRawMessage { makeChatTestMessage(stableId: stableId, id: EngineMessage.Id(peerId: peerId, namespace: Namespaces.Message.Cloud, id: 100), timestamp: 1000, text: text) }; func index(_ id: Int32) -> EngineMessage.Index { EngineMessage.Index(id: EngineMessage.Id(peerId: peerId, namespace: Namespaces.Message.Cloud, id: id), timestamp: 1000 + id) }
        let id1 = ChatHistoryEntryId.mediaId(0, msg(10, "hello")), id2 = ChatHistoryEntryId.mediaId(0, msg(10, "edited")), id3 = ChatHistoryEntryId.mediaId(0, msg(20, "hello")), other = ChatHistoryEntryId.mediaId(1, msg(10, "hello"))
        XCTAssertTrue(id1 == id2 && id1.hashValue == id2.hashValue && id1 != id3 && id1 != other && id1.stableIndex == id2.stableIndex)
        let set: Set<ChatHistoryEntryId> = [id1]; XCTAssertTrue(set.contains(id2) && !set.contains(id3) && !set.contains(other))
        let message = ChatHistoryEntryId.message(msg(10, "hello")), edited = ChatHistoryEntryId.message(msg(10, "edited")), different = ChatHistoryEntryId.message(msg(11, "hello"))
        XCTAssertTrue(message == edited && message.hashValue == edited.hashValue && message != different && message != id1 && message.stableIndex == UInt64(1) << 40)
        let grouped = ChatHistoryEntryId.groupedPhotos(groupInfo: EngineMessage.GroupInfo(stableId: 3)), sameGroup = ChatHistoryEntryId.groupedPhotos(groupInfo: EngineMessage.GroupInfo(stableId: 3)); XCTAssertTrue(grouped == sameGroup && grouped != .groupedPhotos(groupInfo: EngineMessage.GroupInfo(stableId: 4)) && grouped.stableIndex == UInt64(2) << 40)
        XCTAssertTrue(ChatHistoryEntryId.date(index(1)) == .date(index(1)) && ChatHistoryEntryId.date(index(1)) != .date(index(2)) && ChatHistoryEntryId.empty(index(1)) == .empty(index(1)) && ChatHistoryEntryId.empty(index(1)) != .empty(index(2)))
        XCTAssertTrue(ChatHistoryEntryId.topicSeparator(index(1)) == .topicSeparator(index(1)) && ChatHistoryEntryId.topicSeparator(index(1)) != .newThread(index(1)) && ChatHistoryEntryId.newThread(index(1)) == .newThread(index(1)) && ChatHistoryEntryId.maybeId(1) == .maybeId(1) && ChatHistoryEntryId.maybeId(1) != .maybeId(2))
        let singles: [ChatHistoryEntryId] = [.unread, .undefined, .commentsHeader, .repliesHeader, .topThreadInset, .userInfo, .bottom]; for (i, left) in singles.enumerated() { for (j, right) in singles.enumerated() { XCTAssertEqual(left == right, i == j) } }
        let ch = makeChatTestChannel(id: EnginePeer.Id(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(42)), title: "Group", info: .group(.init(flags: [])), bannedRights: TelegramChatBannedRights(flags: sendingRightsFlags.subtracting(.banSendGifs), untilDate: Int32.max)); XCTAssertTrue(ch.canSendSomething() && sendingRightsFlags.contains(.banSendGifs))
    }

    func testSendRestrictionsNameTheirKindAndDuration() {
        applyMacEnglishStrings()
        let until: Int32 = 1_800_000_000
        let kinds: [(flag: TelegramChatBannedRightsFlags, name: String, inheritsMedia: Bool)] = [
            (.banSendText, "Messages", false), (.banSendMedia, "Media", true), (.banSendStickers, "Stickers", false), (.banSendGifs, "Gifs", true),
            (.banSendPolls, "Poll", true), (.banSendInline, "Inline", false), (.banSendGames, "Inline", false), (.banSendVoice, "Voice", true), (.banSendInstantVideos, "InstantVideo", true),
            (.banSendVideos, "Video", true), (.banSendPhotos, "Photo", true), (.banSendFiles, "File", true), (.banSendMusic, "Music", true)
        ]
        func rights(_ flags: TelegramChatBannedRightsFlags, _ date: Int32 = Int32.max) -> TelegramChatBannedRights { TelegramChatBannedRights(flags: flags, untilDate: date) }
        func channel(personal: TelegramChatBannedRights? = nil, defaults: TelegramChatBannedRights? = nil) -> TelegramChannel {
            makeChatTestChannel(id: EnginePeer.Id(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(42)), title: "Group", info: .group(.init(flags: [])), bannedRights: personal, defaultBannedRights: defaults)
        }
        var texts = Set<String>()
        for (flag, name, inheritsMedia) in kinds {
            func expected(_ duration: String, _ arguments: [CVarArg] = []) -> String { translate(key: "Channel.Persmission.Denied.Send\(name).\(duration)", arguments) }
            let finite = expected("Until", [stringForFullDate(timestamp: until)]), forever = expected("Forever"), standard = expected("DefaultRestrictedText")
            for (date, text) in [(until, finite), (0, forever), (Int32.max, forever)] {
                XCTAssertEqual(permissionText(from: channel(personal: rights(flag, date)), for: flag), text, name)
                XCTAssertEqual(permissionText(from: channel(personal: rights(flag, date), defaults: rights(flag, until)), for: flag), standard, name)
                XCTAssertEqual(permissionText(from: channel(personal: rights(.banSendMedia, date)), for: flag), inheritsMedia ? text : nil, name)
            }
            let group = makeChatTestGroup(id: EnginePeer.Id(namespace: Namespaces.Peer.CloudGroup, id: ._internalFromInt64Value(43)), title: "Group", participantCount: 2, defaultBannedRights: rights(flag))
            XCTAssertEqual(permissionText(from: group, for: flag), standard, name)
            XCTAssertNil(permissionText(from: channel(personal: rights(.banPinMessages), defaults: rights([])), for: flag), name)
            texts.formUnion([finite, forever, standard])
        }
        XCTAssertEqual(texts.count, 36)
        for flag: TelegramChatBannedRightsFlags in [.banEmbedLinks, .banSendReactions, .banPinMessages, [.banSendText, .banSendPolls]] {
            XCTAssertNil(permissionText(from: channel(personal: rights(flag, until)), for: flag))
        }
    }
}
