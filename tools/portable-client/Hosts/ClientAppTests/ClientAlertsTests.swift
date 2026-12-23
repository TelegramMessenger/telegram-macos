@testable import ClientApp
@testable import ClientSecurity
import Foundation
import LoomCore
import PlatformServices
import Postbox
import SwiftSignalKit
import TelegramCore
import XCTest

final class ClientAlertsTests: XCTestCase {
    private static let hidden = "Telegram||You have a new message"
    private let mira = SamplePeers.id(2), tomas = SamplePeers.id(3), oskar = SamplePeers.id(6), group = SamplePeers.id(7, Namespaces.Peer.CloudGroup), forum = ClientSample.forum.id
    private var platform: RecordingPlatform!
    private var sample: SampleApp!
    private var last: Int32 = 5000

    override func setUpWithError() throws {
        platform = RecordingPlatform()
        Platform.install(platform)
        sample = try SampleApp(self, opensSettings: false)
        try sample.settle("first badge") { platform.app.dockBadgeLabel != nil && sample.chats.contains(mira) }
        try finish(main.engine.peers.updatePeerMuteSetting(peerId: group, threadId: nil, muteInterval: nil))
    }

    override func tearDown() {
        (sample, platform) = (nil, nil)
        Platform.install(Platform.headless())
    }

    private var main: ClientMain { sample.app.main! }
    private var manager: ClientAlertSettings.Manager { sample.app.session.manager }
    private var posted: [PlatformNotificationRequest] { platform.recorded.posted }
    private var place: PeerAndThreadId? { sample.history?.place }

    private func database<T>(_ work: @escaping (Transaction) -> T) throws -> T { try XCTUnwrap(first(sample.account.postbox.transaction(work))) }

    private func finish<T>(_ signal: Signal<T, NoError>) throws {
        let done = Atomic(value: false)
        let watching = signal.start(completed: { _ = done.swap(true) })
        defer { watching.dispose() }
        try sample.settle("change") { done.with { $0 } }
    }

    private func change(_ update: @escaping (InAppNotificationSettings) -> InAppNotificationSettings) throws { try finish(updateInAppNotificationSettingsInteractively(accountManager: manager, update)) }

    private func toggle(_ key: String) throws { try change { ClientAlertSettings.toggled(key, $0)! } }

    private func changeGroups(_ update: @escaping (inout MessageNotificationSettings) -> Void) throws {
        try finish(updateGlobalNotificationSettingsInteractively(postbox: sample.account.postbox) {
            var settings = $0
            update(&settings.groupChats)
            return settings
        })
    }

    private func receive(_ text: String, in chat: PeerId, topic: Int64? = nil, from author: PeerId? = nil, _ attributes: [MessageAttribute] = [], flags: StoreMessageFlags = [.Incoming], isRead: Bool = false) throws {
        last += 1
        let id = MessageId(peerId: chat, namespace: Namespaces.Message.Cloud, id: last)
        let message = StoreMessage(id: id, customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: topic, timestamp: Int32(Date().timeIntervalSince1970), flags: flags, tags: [], globalTags: [], localTags: [],
                                   forwardInfo: nil, authorId: author ?? chat, text: text, attributes: attributes, media: [])
        let batch = try database { transaction -> ClientAlerts.Batch in
            _ = transaction.addMessages([message], location: .UpperHistoryBlock)
            for thread in Set([nil, topic]) { transaction.closeHistoryRange(peerId: chat, threadId: thread, namespace: id.namespace, space: .everywhere, range: 1 ... Int32.max - 1) }
            if flags.contains(.WasScheduled) { return [([transaction.getMessage(id)!], .root, true, nil)] }
            if isRead { transaction.applyIncomingReadMaxId(id) }
            let found = messagesForNotification(transaction: transaction, id: id, alwaysReturnMessage: false)
            return [(found.messages, .root, found.notify, found.threadData)]
        }
        try XCTUnwrap(main.alerts).receive(batch)
    }

    private func alert(_ text: String, in chat: PeerId, topic: Int64? = nil, from author: PeerId? = nil, _ attributes: [MessageAttribute] = [], flags: StoreMessageFlags = [.Incoming]) throws -> PlatformNotificationRequest {
        let count = posted.count
        try receive(text, in: chat, topic: topic, from: author, attributes, flags: flags)
        try sample.settle("alert for \(text)") { posted.count > count }
        XCTAssertEqual(posted.count, count + 1, text)
        return posted[count]
    }

    private func quiet(_ text: String, in chat: PeerId, topic: Int64? = nil, from author: PeerId? = nil, _ attributes: [MessageAttribute] = [], flags: StoreMessageFlags = [.Incoming], isRead: Bool = false, line: UInt = #line) throws {
        let count = posted.count
        try receive(text, in: chat, topic: topic, from: author, attributes, flags: flags, isRead: isRead)
        try flush()
        XCTAssertEqual(posted.dropFirst(count).map(words), [], line: line)
    }

    private func flush() throws {
        for _ in 0 ..< 3 {
            _ = try database { _ in 0 }
            _ = first(manager.transaction { _ in 0 })
        }
    }

    private func words(_ request: PlatformNotificationRequest) -> String { [request.title, request.subtitle ?? "", request.body].joined(separator: "|") }

    private func open(_ place: PeerAndThreadId) throws {
        main.open(place)
        try sample.settle("open chat") { self.place == place && sample.history?.isLoading == false }
    }

    private func lock() throws {
        if !sample.app.lock.hasPasscode {
            try sample.app.lock.vault.enable("1234")
            sample.app.lock.refresh()
        }
        sample.app.lock.lock()
        try sample.settle("lock screen") { sample.shows("passcode") && sample.app.lock.screen.editing }
    }

    private func unlock() throws {
        sample.type("1234")
        sample.press("enter")
        try sample.settle("unlocked window") { !sample.app.lock.isLocked && !sample.shows("lock") }
    }

    func testTheOpenChatIsQuietOnlyInAFocusedWindow() throws {
        try open(PeerAndThreadId(peerId: mira, threadId: nil))
        platform.app.setActive(true)
        try quiet("seen in the chat", in: mira)
        let other = try alert("another chat", in: oskar)
        XCTAssertEqual(words(other), "Oskar Holm||another chat")
        XCTAssertEqual(other.soundName, PlatformNotificationRequest.defaultSoundName)
        platform.app.setActive(false)
        XCTAssertEqual(words(try alert("window behind", in: mira)), "Mira Lindqvist||window behind")
        platform.app.setActive(true)
        XCTAssertTrue(main.handle("chatInfo", []))
        XCTAssertEqual(try alert("profile in front", in: mira).body, "profile in front")
    }

    func testAnOpenTopicIsQuietAndItsNeighboursAreNot() throws {
        platform.app.setActive(true)
        try open(PeerAndThreadId(peerId: forum, threadId: 3))
        try quiet("seen in the topic", in: forum, topic: 3, from: mira)
        XCTAssertEqual(words(try alert("another topic", in: forum, topic: 5, from: mira)), "Layout Forum|Mira Lindqvist → Ideas|another topic")
        try open(PeerAndThreadId(peerId: forum, threadId: nil))
        try quiet("the whole forum is open", in: forum, topic: 5, from: mira)
    }

    func testMutedChatsStayQuietExceptForMentions() throws {
        let peers = main.engine.peers
        try quiet("muted chat", in: tomas)
        try finish(peers.updatePeerMuteSetting(peerId: group, threadId: nil, muteInterval: Int32.max))
        try quiet("muted group", in: group, from: mira)
        let mention: [MessageAttribute] = [ConsumablePersonalMentionMessageAttribute(consumed: false, pending: false), NotificationInfoMessageAttribute(flags: [.personal])]
        XCTAssertEqual(words(try alert("@alexsample", in: group, from: mira, mention)), "Design Review|Mira Lindqvist|@alexsample")
        try changeGroups { $0.enabled = false }
        try finish(peers.updatePeerMuteSetting(peerId: group, threadId: nil, muteInterval: nil))
        try quiet("groups are off", in: group, from: mira)
    }

    func testATopicCanBeMutedAndUnmutedByItself() throws {
        let peers = main.engine.peers
        try quiet("muted topic", in: forum, topic: 4, from: mira)
        try finish(peers.updatePeerMuteSetting(peerId: forum, threadId: nil, muteInterval: Int32.max))
        try quiet("muted forum", in: forum, topic: 3, from: mira)
        try finish(peers.updatePeerMuteSetting(peerId: forum, threadId: 3, muteInterval: 0))
        XCTAssertEqual(try alert("unmuted topic", in: forum, topic: 3, from: mira).body, "unmuted topic")
    }

    func testTheSwitchesAreObeyed() throws {
        let silent = try alert("sent without sound", in: oskar, [NotificationInfoMessageAttribute(flags: [.muted])])
        XCTAssertNil(silent.soundName)
        XCTAssertEqual(silent.title, "Oskar Holm 🔕")
        try change { $0.withUpdatedTone(.none) }
        XCTAssertNil(try alert("no tone", in: oskar).soundName)
        platform.app.setActive(true)
        try toggle("inFocus")
        try quiet("window in front", in: oskar)
        platform.app.setActive(false)
        XCTAssertEqual(try alert("window behind", in: oskar).body, "window behind")
        try toggle("enabled")
        try quiet("switched off", in: oskar)
    }

    func testAMessageAlertsOnceAndOwnMessagesNever() throws {
        let request = try alert("once", in: oskar), id = try XCTUnwrap(getNotificationMessageId(userInfo: request.userInfo, for: "reply"))
        let message = try XCTUnwrap(database { $0.getMessage(id) })
        main.alerts?.receive([([message], .root, true, nil)])
        try quiet("own", in: mira, from: sample.account.peerId)
        try quiet("read on another device", in: oskar, isRead: true)
        XCTAssertEqual(posted.count, 1)
    }

    func testPreviewsOffHideTheSenderAndTheText() throws {
        try toggle("previews")
        XCTAssertEqual(words(try alert("private words", in: oskar)), Self.hidden)
        XCTAssertEqual(words(try alert("topic words", in: forum, topic: 3, from: mira)), Self.hidden)
        let request = try alert("group words", in: group, from: mira)
        XCTAssertEqual(words(request), Self.hidden)
        XCTAssertNil(request.categoryIdentifier)
        XCTAssertNil(request.dismissButtonTitle)
        try toggle("previews")
        XCTAssertEqual(words(try alert("open words", in: group, from: mira)), "Design Review|Mira Lindqvist|open words")
        try changeGroups { $0.displayPreviews = false }
        XCTAssertEqual(words(try alert("hidden by the category", in: group, from: mira)), Self.hidden)
        try finish(main.engine.peers.updatePeerDisplayPreviewsSetting(peerId: oskar, threadId: nil, displayPreviews: .hide))
        XCTAssertEqual(words(try alert("hidden by the chat", in: oskar)), Self.hidden)
    }

    func testSpoilersAndLoginCodesAreCovered() throws {
        let spoiler = try alert("the butler did it", in: oskar, [TextEntitiesMessageAttribute(entities: [MessageTextEntity(range: 4 ..< 10, type: .Spoiler)])]).body
        XCTAssertTrue(spoiler.hasPrefix("the ") && spoiler.hasSuffix(" did it") && !spoiler.contains("butler"), spoiler)
        try database { $0.updatePeersInternal([SamplePeers.user(777_000, "Telegram")]) { $1 } }
        let code = try alert("Login code: 48213. Do not share it.", in: servicePeerId).body
        XCTAssertTrue(code.hasPrefix("Login code: ") && !code.contains("48213"), code)
    }

    func testSecretChatsNeverShowTheirText() throws {
        let secret = SamplePeers.id(9, Namespaces.Peer.SecretChat), mira = mira
        try database { $0.updatePeersInternal([TelegramSecretChat(id: secret, creationDate: 0, regularPeerId: mira, accessHash: 0, role: .creator, embeddedState: .active, messageAutoremoveTimeout: nil)]) { $1 } }
        XCTAssertEqual(words(try alert("between us", in: secret, from: mira)), "Mira Lindqvist||You have a new message")
    }

    func testScheduledMessagesAreReminders() throws {
        let own = sample.account.peerId, request = try alert("buy milk", in: own, from: own, flags: [.WasScheduled])
        XCTAssertEqual(words(request), "📆 Reminder||buy milk")
        XCTAssertNil(request.categoryIdentifier)
        XCTAssertFalse(request.hasActionButton)
        XCTAssertEqual(try alert("see you soon", in: oskar, from: own, flags: [.WasScheduled]).title, "📆 Oskar Holm")
        try quiet("scheduled in a muted chat", in: tomas, from: own, flags: [.WasScheduled])
    }

    func testALockedClientSaysNothingAboutTheMessage() throws {
        _ = try alert("before the lock", in: oskar)
        platform.recorded.holds = true
        _ = try alert("still queued", in: oskar)
        platform.recorded.holds = false
        XCTAssertEqual([platform.recorded.shown.count, platform.recorded.queued.count], [1, 1])
        try open(PeerAndThreadId(peerId: mira, threadId: nil))
        try lock()
        XCTAssertTrue(platform.recorded.shown.isEmpty && platform.recorded.queued.isEmpty)
        let request = try alert("secret plans", in: group, from: mira)
        XCTAssertEqual(words(request), Self.hidden)
        XCTAssertNil(request.soundName)
        XCTAssertNil(request.categoryIdentifier)
        XCTAssertNil(request.dismissButtonTitle)
        XCTAssertNil(request.image)
        for word in ["secret", "Mira", "Design"] { XCTAssertFalse("\(request)".contains(word), word) }
        platform.app.setActive(true)
        XCTAssertEqual(words(try alert("behind the lock", in: mira)), Self.hidden)
        try unlock()
        XCTAssertEqual(words(try alert("after the lock", in: oskar)), "Oskar Holm||after the lock")
    }

    func testAClickBringsTheWindowForwardAndOpensTheChat() throws {
        let request = try alert("open me", in: group, from: mira)
        XCTAssertNil(place)
        try sample.tap("settings-open")
        platform.recorded.answer(request, .opened)
        try sample.settle("chat") { place == PeerAndThreadId(peerId: group, threadId: nil) }
        XCTAssertEqual(platform.app.activations, 1)
        XCTAssertTrue(platform.app.isActive)
        try sample.settle("message") { sample.shows("open me") || sample.history?.message(MessageId(peerId: group, namespace: Namespaces.Message.Cloud, id: last)) != nil }
        platform.recorded.answer(PlatformNotificationRequest(identifier: "old", title: "", body: "", userInfo: ["accountId": Int64(1)]), .opened)
        try sample.settle("window") { platform.app.activations == 2 }
        XCTAssertEqual(place?.peerId, group)
    }

    func testAClickOpensTheTopicOfTheMessage() throws {
        platform.recorded.answer(try alert("look here", in: forum, topic: 5, from: mira), .opened)
        try sample.settle("topic") { place == PeerAndThreadId(peerId: forum, threadId: 5) }
        platform.recorded.answer(try alert("and here", in: forum, topic: 3, from: mira), .opened)
        try sample.settle("other topic") { place == PeerAndThreadId(peerId: forum, threadId: 3) }
    }

    func testAClickOnALockedClientWaitsForTheUnlock() throws {
        try lock()
        platform.recorded.answer(try alert("later", in: oskar), .opened)
        try sample.settle("window") { platform.app.activations == 1 }
        try flush()
        XCTAssertNil(place)
        try unlock()
        try sample.settle("chat") { place?.peerId == oskar }
    }

    func testAReplyIsSentToTheChatAndTheTopic() throws {
        func sent(_ chat: PeerId) throws -> [Message] {
            try database { transaction in
                var found: [Message] = []
                transaction.withAllMessages(peerId: chat, namespace: Namespaces.Message.Local) {
                    found.append($0)
                    return true
                }
                return found
            }
        }
        let request = try alert("coming?", in: group, from: mira), topic = try alert("ready?", in: forum, topic: 3, from: mira)
        XCTAssertEqual(request.categoryIdentifier, platform.recorded.categories.first?.identifier)
        XCTAssertEqual(platform.recorded.categories.first?.reply?.buttonTitle, "Reply")
        platform.recorded.answer(request, .replied("  "))
        platform.recorded.answer(request, .replied("On my way"))
        platform.recorded.answer(topic, .replied("Tomorrow"))
        try sample.settle("replies") { try! !sent(group).isEmpty && !sent(forum).isEmpty }
        let replies = try [sent(group), sent(forum)].flatMap { $0 }
        XCTAssertEqual(replies.map(\.text), ["On my way", "Tomorrow"])
        XCTAssertEqual(replies.map { $0.attributes.compactMap { ($0 as? ReplyMessageAttribute)?.messageId } }, [request, topic].map { [getNotificationMessageId(userInfo: $0.userInfo, for: "reply")!] })
        XCTAssertEqual(replies.last?.threadId, 3)
        XCTAssertEqual(platform.app.activations, 0)
    }

    func testTheBadgeRisesAndReadingClearsItWithTheAlert() throws {
        let start = try XCTUnwrap(platform.app.dockBadgeLabel.flatMap(Int32.init))
        try finish(main.engine.messages.togglePeersUnreadMarkInteractively(peerIds: [mira], setToValue: false))
        let before = try XCTUnwrap(platform.app.dockBadgeLabel.flatMap(Int32.init))
        XCTAssertTrue([start, start - 1].contains(before))
        let request = try alert("one", in: mira)
        try sample.settle("higher badge") { platform.app.dockBadgeLabel == String(before + 1) }
        try open(PeerAndThreadId(peerId: mira, threadId: nil))
        sample.draw(20)
        try flush()
        XCTAssertEqual(platform.app.dockBadgeLabel, String(before + 1))
        XCTAssertEqual(platform.recorded.shown.map(\.identifier), [request.identifier])
        platform.app.setActive(true)
        try sample.settle("lower badge") { platform.app.dockBadgeLabel == String(before) }
        try sample.settle("removed alert") { platform.recorded.shown.isEmpty }
        let unread = try database { transaction in transaction.getUnreadChatListPeerIds(groupId: .root, filterPredicate: nil, additionalFilter: nil, stopOnFirstMatch: false) }
        try finish(main.engine.messages.togglePeersUnreadMarkInteractively(peerIds: unread, setToValue: false))
        try sample.settle("empty badge") { platform.app.dockBadgeLabel == nil }
    }

    func testMarkAsReadRemovesTheAlertOfAChatAndATopic() throws {
        let chat = try alert("one", in: oskar), topic = try alert("two", in: forum, topic: 3, from: mira), other = try alert("three", in: forum, topic: 5, from: mira)
        XCTAssertEqual(chat.dismissButtonTitle, "Mark as Read")
        platform.recorded.answer(chat, .dismissedWithButton)
        try sample.settle("read chat") { platform.recorded.shown.map(\.identifier) == [topic, other].map(\.identifier) }
        platform.recorded.answer(topic, .dismissedWithButton)
        try sample.settle("read topic") { platform.recorded.shown.map(\.identifier) == [other.identifier] }
        XCTAssertEqual(platform.app.activations, 0)
    }

    func testTheBadgeFollowsItsSwitches() throws {
        let chats = platform.app.dockBadgeLabel
        func label(after key: String, _ expected: (String?) -> Bool) throws -> String? {
            try toggle(key)
            try sample.settle("badge after \(key)") { expected(platform.app.dockBadgeLabel) }
            return platform.app.dockBadgeLabel
        }
        let messages = try label(after: "countMessages") { $0 != chats }
        _ = try label(after: "groups") { $0 != messages }
        _ = try label(after: "groups") { $0 == messages }
        _ = try label(after: "badge") { $0 == nil }
        _ = try label(after: "badge") { $0 == messages }
        _ = try label(after: "countMessages") { $0 == chats }
    }

    func testAttentionIsAskedForOnlyBehindOtherWindows() throws {
        _ = try alert("not asked for", in: oskar)
        try toggle("attention")
        try flush()
        _ = try alert("behind", in: oskar)
        try sample.settle("attention") { platform.app.attention == [.informational] }
        platform.app.setActive(true)
        _ = try alert("in front", in: oskar)
        try flush()
        XCTAssertEqual(platform.app.attention, [.informational])
    }

    func testReadMarksWaitForAnOpenFocusedWindow() throws {
        let alerts = try XCTUnwrap(main.alerts)
        XCTAssertFalse(alerts.isWatched)
        platform.app.isRunning = false
        XCTAssertTrue(alerts.isWatched)
        platform.app.isRunning = true
        platform.app.setActive(true)
        XCTAssertTrue(alerts.isWatched)
        try lock()
        XCTAssertFalse(alerts.isWatched)
        try unlock()
        XCTAssertTrue(alerts.isWatched)
    }

    func testTheShownWindowDecidesWhatIsQuietAndRead() throws {
        var front = true, activations = 0
        ClientWindow.shown = ClientWindow(isActive: { front }, activate: { activations += 1 })
        defer { ClientWindow.shown = nil }
        platform.app.isRunning = false
        let alerts = try XCTUnwrap(main.alerts)
        try open(PeerAndThreadId(peerId: oskar, threadId: nil))
        try quiet("in front", in: oskar)
        XCTAssertTrue(alerts.isWatched)
        front = false
        XCTAssertFalse(alerts.isWatched)
        let request = try alert("behind", in: oskar)
        sample.draw(20)
        try flush()
        XCTAssertEqual(platform.recorded.shown.map(\.identifier), [request.identifier])
        platform.recorded.answer(request, .opened)
        try sample.settle("window") { activations == 1 }
        front = true
        try sample.settle("removed alert") { platform.recorded.shown.isEmpty }
    }

    func testAClosedAccountTakesItsAlertsAndBadgeAway() throws {
        let app = sample.app, account = sample.account, badge = platform.app.dockBadgeLabel
        var first: ClientMain? = try ClientMain(app, account: account), second: ClientMain? = try ClientMain(app, account: account)
        weak var closing = first?.alerts
        first = nil
        try sample.settle("first account to close") { closing == nil }
        XCTAssertTrue(platform.recorded.delegate === second?.alerts)
        XCTAssertEqual(platform.app.dockBadgeLabel, badge)
        _ = try alert("bye", in: oskar)
        closing = second?.alerts
        second = nil
        try sample.settle("second account to close") { closing == nil }
        XCTAssertTrue(platform.recorded.shown.isEmpty)
        XCTAssertNil(platform.app.dockBadgeLabel)
    }
}
