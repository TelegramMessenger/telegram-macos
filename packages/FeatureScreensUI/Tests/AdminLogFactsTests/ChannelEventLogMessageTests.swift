import Foundation
import TelegramCore
import XCTest
@testable import AdminLogFacts

final class ChannelEventLogMessageTests: XCTestCase {
    private let admin = TelegramUser(id: EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(1)), accessHash: nil, firstName: "Ann", lastName: nil, username: "ann", phone: nil, photo: [], botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)

    private func message(_ text: String = "Log event", media: [EngineMedia] = []) -> EngineMessage {
        EngineMessage(stableId: 3, stableVersion: 4, id: EngineMessage.Id(peerId: EnginePeer.Id(1), namespace: 0, id: 2), globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: 5, timestamp: 6, flags: [.Incoming], tags: [], globalTags: [], localTags: [], customTags: [EngineMessage.CustomTag(data: Data([7]))], forwardInfo: nil, author: .user(admin), text: text, attributes: [], media: media, peers: [:], associatedMessages: [:], associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
    }

    private func item(_ action: AdminLogEventAction) -> AdminLogItem {
        AdminLogItem(id: 9, date: 8, peerId: admin.id, action: action, peers: [admin.id: admin])
    }

    private func facts(_ action: AdminLogEventAction) throws -> NSDictionary {
        try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(AdminLogFact(item(action), media: { $0.media.first.map(EngineMedia.init) }))) as? NSDictionary)
    }

    func testLogMessageTimestamp() {
        let message = message(), display = channelEventLogMessageWithTimestamp(message._asMessage(), 8)
        XCTAssertTrue(display.timestamp == 8 && display.customTags.isEmpty && display.id == message.id && display.stableId == 3 && display.stableVersion == 4 && display.threadId == 5 && display.flags == [.Incoming] && display.text == "Log event")
        XCTAssertTrue(message.timestamp == 6 && message.customTags.count == 1)
    }

    func testTheMessageOfAnEvent() throws {
        XCTAssertEqual(item(.deleteMessage(message()._asMessage())).message(original: "Original")?.timestamp, 8)
        XCTAssertNil(item(.participantJoin).message(original: "Original"))
        XCTAssertNil(item(.updatePinned(nil)).message(original: "Original"))
        let edited = try XCTUnwrap(item(.editMessage(prev: message("Before")._asMessage(), new: message("After")._asMessage())).message(original: "Original"))
        guard case let .Loaded(page)? = (edited.media.first as? TelegramMediaWebpage)?.content else { return XCTFail("the old text is missing") }
        XCTAssertEqual([edited.text, page.text, page.websiteName, page.type], ["After", "Before", "Original", "edited"])
    }

    func testFactsOfAnEvent() throws {
        let title = try facts(.changeTitle(prev: "Old", new: "New"))
        XCTAssertEqual(["id", "kind", "old", "value"].map { title[$0] as? String }, ["9", "title", "Old", "New"])
        XCTAssertEqual((title["actor"] as? NSDictionary)?["username"] as? String, "ann")
        XCTAssertEqual(try facts(.changeAvailableReactions(previousValue: .all, updatedValue: .limited([.builtin("a"), .custom(5)])))["reactions"] as? [String], ["a", ""])
        XCTAssertEqual(try facts(.toggleAutoTranslation(true))["kind"] as? String, "unknown")
    }

    func testAChangeOfATopic() throws {
        let topic = EngineMessageHistoryThread.Info(title: "Plans", icon: 5, iconColor: 0)
        let edit = try facts(.editTopic(prevInfo: .init(info: topic, isClosed: false, isHidden: true), newInfo: .init(info: topic, isClosed: true, isHidden: false)))
        XCTAssertEqual(["prevClosed", "closed", "prevHidden", "hidden"].map { edit[$0] as? Bool }, [false, true, true, false])
        XCTAssertEqual([try facts(.deleteTopic(info: topic))["value"], try facts(.pinTopic(prevInfo: topic, newInfo: nil))["old"], edit["old"]].map { $0 as? String }, ["Plans", "Plans", "Plans"])
    }

    func testARestrictionKeepsBothSetsOfRights() throws {
        func member(_ flags: TelegramChatBannedRightsFlags, until: Int32) -> RenderedChannelParticipant {
            let ban = ChannelParticipantBannedInfo(rights: TelegramChatBannedRights(flags: flags, untilDate: until), restrictedBy: admin.id, timestamp: 0, isMember: true)
            return RenderedChannelParticipant(participant: .member(id: admin.id, invitedAt: 0, adminInfo: nil, banInfo: ban, rank: nil, subscriptionUntilDate: nil), peer: EnginePeer(admin))
        }
        let change = try facts(.participantToggleBan(prev: member(.banSendText, until: 1), new: member(.banSendMedia, until: 50)))
        XCTAssertEqual(change["kind"] as? String, "restriction")
        XCTAssertEqual([change["prevFlags"], change["flags"], change["until"]].map { ($0 as? NSNumber)?.int32Value }, [TelegramChatBannedRightsFlags.banSendText.rawValue, TelegramChatBannedRightsFlags.banSendMedia.rawValue, 50])
    }

    func testAnEditedMessageSaysWhatChanged() throws {
        let photo = TelegramMediaImage(imageId: EngineMedia.Id(namespace: 0, id: 1), representations: [], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
        let edit = try facts(.editMessage(prev: message(media: [.image(photo)])._asMessage(), new: message(media: [.image(photo)])._asMessage()))
        XCTAssertEqual(["media", "hadMedia", "equalMedia", "hasMessage"].map { edit[$0] as? Bool }, [true, true, true, true])
        XCTAssertNil(try facts(.sendMessage(message()._asMessage()))["media"])
    }
}
