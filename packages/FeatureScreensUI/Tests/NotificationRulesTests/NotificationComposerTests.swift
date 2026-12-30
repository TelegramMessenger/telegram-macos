import Localization
import PlatformServices
import TelegramCore
import XCTest
@testable import NotificationRules

final class NotificationComposerTests: XCTestCase {
    private let me = EnginePeer(testUser(1, first: "Me", username: "me")), ann = EnginePeer(testUser(2, first: "Ann")), replies = EnginePeer(testUser(3, first: "Replies"))
    private let family = EnginePeer(testChannel(4, title: "Family", broadcast: false)), news = EnginePeer(testChannel(5, title: "News", broadcast: true))
    private let account = AccountRecordId(rawValue: 9), photo = PlatformImage.empty, chime = PeerMessageSound.cloud(fileId: 42)
    private let hiddenSender = NotificationPresentation(muted: false, sound: .default, showPreview: true, hideSender: true)

    override func setUp() {
        let texts = ["LockedPreview": "New message", "Reaction.Hidden": "New reaction", "Contact.Reacted": "%1$@ to %2$@", "Group.Reacted": "%1$@: %2$@ to %3$@", "Reminder": "Reminder",
                     "MarkAsRead": "Mark as Read", "Story.Hidden": "New story", "Story.Posted": "Posted a story"]
        let english = TelegramCore.Localization(version: 0, entries: texts.map { .string(key: "Notification." + $0, value: $1) })
        applyUILocalization(LocalizationSettings(primaryComponent: LocalizationComponent(languageCode: "en", localizedName: "English", localization: english, customPluralizationCode: nil), secondaryComponent: nil))
    }

    private func composer(locked: Bool = false, previews: Bool = true, several: Bool = false, tone: PeerMessageSound = .default) -> NotificationComposer {
        NotificationComposer(accountId: account, accountPeer: me, repliesPeerId: replies.id, severalAccounts: several, displayPreviews: previews, screenLocked: locked,
                             deviceTone: tone, soundPaths: [(.default, "tone"), (chime, "chime"), (.none, nil)]) { $0.debugDisplayTitle }
    }

    private func compose(_ message: EngineMessage, _ source: NotificationSource? = nil, _ presentation: NotificationPresentation = .visible, with composer: NotificationComposer? = nil,
                         canSend: @escaping (EnginePeer, Bool) -> Bool = { _, _ in true }, text: @escaping () -> String = { "Ann\rHello" }) -> PlatformNotificationRequest {
        (composer ?? self.composer()).message(message, of: source ?? .messages([message], .root, nil), presentation: presentation, image: photo,
                                              canSendMessage: canSend, text: text, reaction: { "👍" }, repliesChatTitle: { "Travel" })
    }

    private func topic(muted: Bool = false) -> MessageHistoryThreadData {
        let settings = TelegramPeerNotificationSettings(muteState: muted ? .muted(until: .max) : .unmuted, messageSound: .default, displayPreviews: .default, storySettings: .default)
        return MessageHistoryThreadData(creationDate: 0, isOwnedByMe: false, author: me.id, info: .init(title: "Trips", icon: nil, iconColor: 0), incomingUnreadCount: 0, isMarkedUnread: false, maxIncomingReadId: 0, maxKnownMessageId: 0, maxOutgoingReadId: 0, isClosed: false, isHidden: false, notificationSettings: settings, isMessageFeeRemoved: false)
    }

    private func assert(_ shown: PlatformNotificationRequest, title: String, subtitle: String? = nil, body: String, sound: String? = "tone", reply: Bool, photo: Bool = true, line: UInt = #line) {
        XCTAssertEqual([shown.title, shown.subtitle, shown.body, shown.soundName, shown.categoryIdentifier], [title, subtitle, body, sound, reply ? "reply" : nil], line: line)
        XCTAssertEqual(shown.image != nil, photo, line: line)
    }

    func testAMessageShowsItsSenderOrItsGroup() {
        let direct = compose(testMessage(in: ann, from: ann), text: { "Hello" })
        assert(direct, title: "Ann", body: "Hello", reply: true)
        XCTAssertEqual(direct.identifier, NotificationKey.deliveredMessage(testMessage(in: ann, from: ann).id, accountId: account))
        XCTAssertEqual(direct.dismissButtonTitle, "Mark as Read")
        XCTAssertTrue(direct.hasActionButton)
        let crew = TelegramGroup(id: testPeerId(Namespaces.Peer.CloudGroup, 6), title: "Family", photo: [], participantCount: 2, role: .member, membership: .Member, flags: [], defaultBannedRights: nil, migrationReference: nil, creationDate: 0, version: 1)
        for group in [family, .legacyGroup(crew)] { assert(compose(testMessage(in: group, from: ann)), title: "Family", subtitle: "Ann", body: "Hello", reply: true) }
        assert(compose(testMessage(in: family, from: ann), canSend: { peer, isThread in peer.id != self.family.id || isThread }), title: "Family", subtitle: "Ann", body: "Hello", reply: false)
        assert(compose(testMessage(in: news, from: news)), title: "News", subtitle: "Ann", body: "Hello", reply: false)
    }

    func testALockedScreenShowsNoNameTextPhotoOrSound() {
        let message = testMessage(in: family, from: ann), locked = composer(locked: true, several: true)
        for (source, body) in [(NotificationSource.messages([message], .root, topic()), "New message"), (.reaction(message, ann, .stars, 0, nil, topic()), "New reaction")] {
            let shown = compose(message, source, with: locked, text: { XCTFail("The text of a locked message was read"); return "" })
            assert(shown, title: "Telegram", body: body, sound: nil, reply: false, photo: false)
        }
        let story = locked.story(StoryNotification(peer: ann, hideSender: false, sound: .default), image: photo)
        assert(story, title: "Telegram", body: "New story", sound: nil, reply: false, photo: false)
    }

    func testHiddenPreviewsKeepTheNameAndTheReplyButton() {
        let secret = TelegramSecretChat(id: testPeerId(Namespaces.Peer.SecretChat, 1), creationDate: 0, regularPeerId: ann.id, accessHash: 0, role: .participant, embeddedState: .active, messageAutoremoveTimeout: nil)
        let hidden = NotificationPresentation(muted: false, sound: chime, showPreview: false, hideSender: false), message = testMessage(in: ann, from: ann)
        assert(compose(message, with: composer(previews: false)), title: "Ann", body: "New message", reply: true)
        assert(compose(message, nil, hidden), title: "Ann", body: "New message", sound: "chime", reply: true)
        assert(compose(testMessage(in: .secretChat(secret), from: ann)), title: "Ann", body: "New message", reply: true)
    }

    func testAReactionNamesTheReactorOnlyWhenAllowed() {
        let direct = testMessage(in: ann, from: me), group = testMessage(in: family, from: me)
        assert(compose(direct, .reaction(direct, ann, .stars, 0, nil, nil), text: { "Hi" }), title: "Ann", body: "👍 to Hi", reply: true)
        assert(compose(group, .reaction(group, ann, .stars, 0, nil, nil), text: { "Hi" }), title: "Family", body: "Ann: 👍 to Hi", reply: true)
        assert(compose(group, .reaction(group, ann, .stars, 0, nil, nil), hiddenSender), title: "Telegram", body: "New reaction", reply: true, photo: false)
    }

    func testAHiddenReactionLeavesNothingAboutItselfInTheNotification() {
        let heart = ReactionsMessageAttribute(canViewList: true, isTags: false, reactions: [], recentPeers: [.init(value: .builtin("👍"), isLarge: false, isUnseen: true, isMy: false, peerId: ann.id, timestamp: 1)], topPeers: [])
        let message = testMessage(in: ann, from: me, attributes: [heart])
        for (presentation, composer) in [(.visible, composer(previews: false)), (.visible, composer(locked: true)), (hiddenSender, composer())] as [(NotificationPresentation, NotificationComposer)] {
            let shown = compose(message, .reaction(message, ann, .builtin("👍"), 1, nil, nil), presentation, with: composer)
            for request in [shown, hiddenChatNotification(shown, allowsActivity: true, hidden: true)!] {
                XCTAssertFalse("\(request)".contains("👍"))
                XCTAssertNotNil((request.userInfo["reaction"] as? String).flatMap(UUID.init(uuidString:)))
            }
        }
    }

    func testMarkAsReadReadsWhatTheNotificationShows() {
        let secret = TelegramSecretChat(id: testPeerId(Namespaces.Peer.SecretChat, 1), creationDate: 0, regularPeerId: ann.id, accessHash: 0, role: .participant, embeddedState: .active, messageAutoremoveTimeout: nil)
        let mention = ConsumablePersonalMentionMessageAttribute(consumed: false, pending: false), played = ConsumableContentMessageAttribute(consumed: true), unplayed = ConsumableContentMessageAttribute(consumed: false)
        let forum = EnginePeer(testChannel(6, broadcast: false, flags: .isForum)), trips = EngineMessage.AssociatedThreadInfo(title: "Trips", icon: nil, iconColor: 0, isClosed: false)
        func heart(isUnseen: Bool) -> EngineMessage.Attribute {
            ReactionsMessageAttribute(canViewList: true, isTags: false, reactions: [], recentPeers: [.init(value: .stars, isLarge: false, isUnseen: isUnseen, isMy: false, peerId: ann.id, timestamp: 1)], topPeers: [])
        }
        for (chat, topic, flags, attributes, reads) in [
            (forum, trips, .Incoming, [], [.wholeTopic(50), .topic(50)]), (forum, nil, .Incoming, [], [.chat]), (me, trips, .CountedAsIncoming, [], [.chat]), (.secretChat(secret), nil, .Incoming, [], []),
            (family, nil, .Incoming, [mention, played], [.mention, .chat]), (family, nil, .Incoming, [mention, unplayed], [.chat]),
            (ann, nil, [], [heart(isUnseen: true)], [.reaction]), (ann, nil, [], [heart(isUnseen: false)], []),
        ] as [(EnginePeer, EngineMessage.AssociatedThreadInfo?, EngineMessage.Flags, [EngineMessage.Attribute], [NotificationRead])] {
            XCTAssertEqual(notificationReads(testMessage(in: chat, from: ann, threadId: 50, topic: topic, flags: flags, attributes: attributes), isNewestInTopic: true), reads)
        }
        XCTAssertNil(compose(testMessage(in: .secretChat(secret), from: ann)).dismissButtonTitle)
    }

    func testScheduledMessagesAreReminders() {
        let own = compose(testMessage(in: me, from: me, flags: .WasScheduled)), sent = compose(testMessage(in: ann, from: me, attributes: [OutgoingScheduleInfoMessageAttribute(scheduleTime: 1, repeatPeriod: nil)]))
        assert(own, title: "Reminder", body: "Hello", reply: false)
        assert(sent, title: "📆 Me", body: "Hello", reply: false)
        for shown in [own, sent] { XCTAssertFalse(shown.hasActionButton) }
    }

    func testSilentMessagesAndASilentDevicePlayNothing() {
        let silent = testMessage(in: ann, from: ann, attributes: [NotificationInfoMessageAttribute(flags: .muted)])
        assert(compose(silent), title: "Ann 🔕", subtitle: "Ann", body: "Hello", sound: nil, reply: true)
        assert(compose(silent, .reaction(silent, ann, .stars, 0, nil, nil), text: { "Hi" }), title: "Ann", body: "👍 to Hi", reply: true)
        assert(compose(testMessage(in: ann, from: ann), with: composer(tone: .none)), title: "Ann", subtitle: "Ann", body: "Hello", sound: nil, reply: true)
    }

    func testSeveralAccountsAreNamed() {
        let several = composer(several: true)
        assert(compose(testMessage(in: ann, from: ann), with: several), title: "Ann → me", subtitle: "Ann", body: "Hello", reply: true)
        let story = several.story(StoryNotification(peer: ann, hideSender: false, sound: chime), image: photo)
        assert(story, title: "Ann → me", body: "Posted a story", sound: "chime", reply: false)
        XCTAssertEqual(notificationPeerId(story.userInfo), ann.id)
        assert(several.story(StoryNotification(peer: ann, hideSender: true, sound: .none), image: photo), title: "Telegram → me", body: "New story", sound: nil, reply: false, photo: false)
    }

    func testTopicsAndRepliesLeadBackToTheirThread() {
        let first = EngineMessage.Id(peerId: family.id, namespace: Namespaces.Message.Cloud, id: 50)
        let message = testMessage(in: family, from: ann, threadId: 50, attributes: [ReplyMessageAttribute(messageId: first, threadMessageId: first, quote: nil, isQuote: false, innerSubject: nil)])
        let shown = compose(message, .messages([message], .root, topic()))
        assert(shown, title: "Family", subtitle: "Ann → Trips", body: "Hello", reply: true)
        XCTAssertEqual(getNotificationMessageId(userInfo: shown.userInfo, for: "thread"), first)
        XCTAssertEqual(getNotificationMessageId(userInfo: shown.userInfo, for: "reply"), message.id)
        XCTAssertTrue(shown.userInfo["is_thread"] as? Bool == true && shown.userInfo["thread_data"] is Data && shown.userInfo["accountId"] as? Int64 == 9)

        let general = compose(testMessage(in: family, from: ann, threadId: 1))
        XCTAssertEqual(getNotificationMessageId(userInfo: general.userInfo, for: "thread"), EngineMessage.Id(peerId: family.id, namespace: Namespaces.Message.Cloud, id: 1))
        XCTAssertNil(general.userInfo["is_thread"])
        let implicit = compose(testMessage(in: family, from: ann, threadId: 42))
        XCTAssertTrue(notificationIsRead(implicit.userInfo, in: family.id, threadId: 42, upTo: first, accountId: account))
        XCTAssertFalse(notificationIsRead(implicit.userInfo, in: family.id, threadId: 1, upTo: first, accountId: account))

        let reply = testMessage(in: replies, from: ann, attributes: [SourceReferenceMessageAttribute(messageId: first)], peers: [family])
        for canSend in [false, true] {
            let shown = compose(reply, canSend: { $0.id == self.family.id && $1 && canSend })
            assert(shown, title: "Ann", subtitle: "Travel", body: "Hello", reply: canSend)
            XCTAssertEqual(getNotificationMessageId(userInfo: shown.userInfo, for: "source"), first)
        }
    }

    func testMutedChatsAndTopicsNotifyOnlyAboutMentions() {
        let muted = NotificationPresentation(muted: true, sound: .default, showPreview: true, hideSender: false), mention = ConsumablePersonalMentionMessageAttribute(consumed: false, pending: false)
        for (presentation, thread, isMuted) in [(NotificationPresentation.visible, topic(), false), (muted, nil, true), (.visible, topic(muted: true), true)] as [(NotificationPresentation, MessageHistoryThreadData?, Bool)] {
            for (message, notifies) in [(testMessage(in: family, from: ann), !isMuted), (testMessage(in: family, from: ann, attributes: [mention]), true), (testMessage(in: family, from: me), false), (testMessage(in: family, from: ann, imported: true, attributes: [mention]), false)] {
                XCTAssertEqual(NotificationSource.messages([message], .root, thread).shouldNotify(message, presentation: presentation, accountPeerId: me.id), notifies)
            }
        }
    }

    func testATopicThatWasUnmutedNotifiesInAMutedChatAndAMuteThatRanOutDoesNot() {
        let now: Int32 = 1_800_000_000, message = testMessage(in: family, from: ann)
        func presentation(muted: Bool) -> NotificationPresentation { NotificationPresentation(muted: muted, sound: .default, showPreview: true, hideSender: false, serverNow: now) }
        func data(_ state: PeerMuteState) -> MessageHistoryThreadData {
            var data = topic()
            data.notificationSettings = TelegramPeerNotificationSettings(muteState: state, messageSound: .default, displayPreviews: .default, storySettings: .default)
            return data
        }
        for (chatMuted, state, notifies) in [(true, PeerMuteState.unmuted, true), (true, .default, false), (true, .muted(until: now - 1), true), (true, .muted(until: now + 1), false),
                                             (false, .default, true), (false, .muted(until: .max), false), (false, .muted(until: now - 1), true)] as [(Bool, PeerMuteState, Bool)] {
            XCTAssertEqual(NotificationSource.messages([message], .root, data(state)).shouldNotify(message, presentation: presentation(muted: chatMuted), accountPeerId: me.id), notifies, "\(chatMuted) \(state)")
        }
    }

    func testAHiddenChatShowsOnlyThatSomethingArrived() {
        let shown = compose(testMessage(in: ann, from: ann))
        XCTAssertNil(hiddenChatNotification(shown, allowsActivity: false, hidden: true))
        let hidden = hiddenChatNotification(shown, allowsActivity: true, hidden: true), visible = hiddenChatNotification(shown, allowsActivity: true, hidden: false)
        XCTAssertEqual(hidden.map { [$0.title, $0.subtitle, $0.body, $0.categoryIdentifier, $0.soundName] }, ["Telegram", nil, "New message", nil, "tone"])
        XCTAssertTrue(hidden != nil && hidden?.image == nil && visible?.title == "Ann" && visible?.image == photo)
    }

    func testTheOpenAccountNotifiesOnlyWhenItsWindowIsNotInUse() {
        for (primary, isKeyWindow, outOfFocus, wasScheduled, expected) in [(false, nil, true, false, true), (true, nil, false, true, false), (true, true, true, false, false), (true, false, true, false, true),
                                                                           (true, true, true, true, true), (true, true, false, false, true)] as [(Bool, Bool?, Bool, Bool, Bool)] {
            XCTAssertEqual(shouldPresentNotification(primary: primary, isKeyWindow: isKeyWindow, showNotificationsOutOfFocus: outOfFocus, wasScheduled: wasScheduled), expected)
        }
    }
}
