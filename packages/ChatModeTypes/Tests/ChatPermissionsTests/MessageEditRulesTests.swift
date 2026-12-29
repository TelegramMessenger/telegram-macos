import XCTest
import TelegramCore
@testable import ChatPermissions

final class MessageEditRulesTests: XCTestCase {
    private let interval: Int32 = 1000

    private func canEdit(_ message: EngineRawMessage, after seconds: Int32 = 10, isAnimatedEmoji: Bool = false, ignorePoll: Bool = false) -> Bool {
        canEditMessage(EngineMessage(message), media: message.media.first.map(EngineMedia.init), isAnimatedEmoji: isAnimatedEmoji, accountPeerId: me.id, timestamp: message.timestamp + seconds, interval: interval, ignorePoll: ignorePoll)
    }

    func testAnOwnMessageCanBeEditedUntilTheTimeIsUp() {
        XCTAssertTrue(canEdit(testMessage(in: friend), after: interval - 1))
        XCTAssertFalse(canEdit(testMessage(in: friend), after: interval))
        XCTAssertFalse(canEdit(testMessage(in: friend, own: false)))
        XCTAssertTrue(canEdit(testMessage(in: me), after: interval * 100), "Saved Messages have no limit")
    }

    func testMessagesThatNeverChange() {
        let forward = EngineMessage.ForwardInfo(author: friend, source: nil, sourceMessageId: nil, date: 0, authorSignature: nil, psaType: nil, flags: [])
        let secret = TelegramSecretChat(id: EnginePeer.Id(namespace: Namespaces.Peer.SecretChat, id: ._internalFromInt64Value(5)), creationDate: 0, regularPeerId: friend.id, accessHash: 0, role: .creator, embeddedState: .terminated, messageAutoremoveTimeout: nil)
        XCTAssertFalse(canEdit(testMessage(in: friend, forward: forward)))
        XCTAssertFalse(canEdit(testMessage(in: secret)))
        XCTAssertFalse(canEdit(testMessage(in: friend, flags: .Unsent)))
        XCTAssertFalse(canEdit(testMessage(in: friend, flags: .Failed)))
        XCTAssertFalse(canEdit(testMessage(in: friend, namespace: Namespaces.Message.Local)))
        XCTAssertFalse(canEdit(testMessage(in: friend, attributes: [InlineBotMessageAttribute(peerId: friend.id, title: nil)])))
        XCTAssertFalse(canEdit(testMessage(in: friend, attributes: [AutoremoveTimeoutMessageAttribute(timeout: 60, countdownBeginTime: nil)])))
        XCTAssertTrue(canEdit(testMessage(in: friend, attributes: [AutoremoveTimeoutMessageAttribute(timeout: 61, countdownBeginTime: nil)])))
    }

    func testMediaWithoutACaptionIsFixed() {
        let sticker = TelegramMediaFileAttribute.Sticker(displayText: "a", packReference: nil, maskData: nil)
        let animated = testFile("application/x-tgsticker", [.FileName(fileName: "telegram-animoji.tgs"), sticker])
        let fixed: [EngineRawMedia] = [testFile("image/webp", [sticker]), animated, TelegramMediaDice(emoji: "d"), TelegramMediaAction(action: .pinnedMessageUpdated),
                              TelegramMediaContact(firstName: "A", lastName: "", phoneNumber: "1", peerId: nil, vCardData: nil), TelegramMediaMap(latitude: 0, longitude: 0, heading: nil, accuracyRadius: nil, venue: nil)]
        for media in fixed { XCTAssertFalse(canEdit(testMessage(in: friend, media: [media])), "\(type(of: media))") }
        XCTAssertTrue(canEdit(testMessage(in: friend, media: [animated]), isAnimatedEmoji: true), "a large emoji is a text")
        XCTAssertTrue(canEdit(testMessage(in: friend, media: [testFile("text/plain", [.FileName(fileName: "a.txt")])])))
    }

    func testAPollCanOnlyBeStopped() {
        let results = TelegramMediaPollResults(voters: nil, totalVoters: nil, recentVoters: [], solution: nil, hasUnseenVotes: nil, canViewStats: false)
        let poll = TelegramMediaPoll(pollId: EngineMedia.Id(namespace: 0, id: 4), publicity: .anonymous, kind: .poll(multipleAnswers: false), text: "", textEntities: [], options: [], correctAnswers: nil, results: results, isClosed: false, deadlineTimeout: nil, deadlineDate: nil, pollHash: 0)
        XCTAssertFalse(canEdit(testMessage(in: friend, media: [poll])))
        XCTAssertTrue(canEdit(testMessage(in: friend, media: [poll]), ignorePoll: true))
    }

    func testChecklistsAndOpenSuggestionsHaveNoTimeLimit() {
        let suggestion = { SuggestedPostMessageAttribute(amount: nil, timestamp: nil, state: $0) }
        XCTAssertTrue(canEdit(testMessage(in: friend, media: [TelegramMediaTodo(flags: [], text: "", textEntities: [], items: [])]), after: interval * 100))
        XCTAssertTrue(canEdit(testMessage(in: friend, attributes: [suggestion(nil)]), after: interval * 100))
        XCTAssertFalse(canEdit(testMessage(in: friend, attributes: [suggestion(.accepted)]), after: interval * 100))
    }

    func testAChannelAsksForRights() {
        let post = { (rights: TelegramChatAdminRightsFlags?, own: Bool, namespace: Int32) in testMessage(in: testChannel(rights), own: own, namespace: namespace) }
        let cloud = Namespaces.Message.Cloud, scheduled = Namespaces.Message.ScheduledCloud
        XCTAssertTrue(canEdit(post([.canPostMessages], true, cloud)))
        XCTAssertFalse(canEdit(post([.canPostMessages], false, cloud)))
        XCTAssertTrue(canEdit(post([.canEditMessages], false, cloud)))
        XCTAssertFalse(canEdit(post([.canPostMessages], true, cloud), after: interval))
        XCTAssertTrue(canEdit(post([.canPostMessages, .canPinMessages], true, cloud), after: interval), "who may pin has no time limit")
        XCTAssertTrue(canEdit(post([.canEditMessages], false, cloud), after: interval), "who may edit posts may pin them too")
        XCTAssertFalse(canEdit(post([.canPinMessages], true, cloud)))
        XCTAssertTrue(canEdit(post([.canPostMessages], false, scheduled), after: interval))
        XCTAssertFalse(canEdit(post([.canPinMessages], true, scheduled)))
    }

    func testInAGroupTheTimeLimitIsForThoseWhoMayNotPin() {
        let group = { (rights: TelegramChatAdminRightsFlags?, banned: TelegramChatBannedRightsFlags) in testChannel(rights, info: .group(.init(flags: [])), banned: banned) }
        XCTAssertTrue(canEdit(testMessage(in: group(nil, .banPinMessages))))
        XCTAssertFalse(canEdit(testMessage(in: group(nil, .banPinMessages)), after: interval))
        XCTAssertFalse(canEdit(testMessage(in: group([.canDeleteMessages], .banPinMessages)), after: interval))
        XCTAssertTrue(canEdit(testMessage(in: group([.canPinMessages], .banPinMessages)), after: interval))
        XCTAssertTrue(canEdit(testMessage(in: group(nil, [])), after: interval), "everybody may pin here")
        XCTAssertFalse(canEdit(testMessage(in: group([.canPinMessages, .canEditMessages], []), own: false)))
    }
}
