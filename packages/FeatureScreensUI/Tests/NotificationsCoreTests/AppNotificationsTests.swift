import AccountTestSupport
import HiddenChats
import InAppSettings
import Localization
import LoomUI
import PlatformServices
import Postbox
import SwiftSignalKit
import TelegramCore
import TelegramTheme
import XCTest
@testable import NotificationRules
@testable import NotificationsCore

final class AppNotificationsTests: XCTestCase {
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent("AppNotificationsTests-\(UUID().uuidString)")
    private let ann = testUser(2, first: "Ann"), bob = testUser(3, first: "Bob"), guide = testUser(4, first: "Guide", botFlags: [.hasForum])
    private let family = TelegramGroup(id: testPeerId(Namespaces.Peer.CloudGroup, 5), title: "Family", photo: [], participantCount: 2, role: .member, membership: .Member, flags: [], defaultBannedRights: nil, migrationReference: nil, creationDate: 0, version: 1)
    private let server = UpdatesServer(), center = RecordingNotifications(), screenLocked = ValuePromise(false), previous = Platform.current
    private var offline: OfflineAccount!, notifications: AppNotifications!, listener: NotificationListener!
    private var isKeyWindow = false, isLocked = false, waiting: [() -> Void] = [], opened: [[String: Any]] = []
    private var windowChecks = 0, attention = 0, rewrites = false, reported: [String] = []

    override class func setUp() { super.setUp(); setDefaultTheme() }

    override func setUpWithError() throws {
        func settings<T>(_ engine: TelegramEngine, _ read: @escaping NotificationReadHooks.Settings<T>) -> Signal<T, NoError> {
            engine.account.postbox.transaction { transaction in
                let global = transaction.getPreferencesEntry(key: PreferencesKeys.globalNotifications)?.get(GlobalNotificationSettings.self)?.effective ?? GlobalNotificationSettingsSet.defaultSettings
                return read(global, { transaction.getPeerNotificationSettings(id: $0) as? TelegramPeerNotificationSettings }, { transaction.isPeerContact(peerId: $0) }, { transaction.getPeer($0) }) {
                    transaction.getMessageHistoryThreadInfo(peerId: $0, threadId: $1)?.data.get(MessageHistoryThreadData.self)
                }
            }
        }
        NotificationReadHooks.reactions = settings
        NotificationReadHooks.presentations = settings
        func status<T>(_ engine: TelegramEngine, _ read: @escaping ((EngineMessage.Id, Bool) -> Bool) -> T) -> Signal<T, NoError> {
            engine.account.postbox.transaction { transaction in read { id, reaction in
                isReadOrDeleted(transaction.getMessage(id), isUnseenReaction: reaction,
                                topic: { transaction.getMessageHistoryThreadInfo(peerId: id.peerId, threadId: $0)?.data.get(MessageHistoryThreadData.self)?.maxIncomingReadId },
                                chat: { transaction.getCombinedPeerReadState(id.peerId)?.isIncomingMessageIndexRead($0) ?? false })
            } }
        }
        NotificationReadHooks.unread = status
        NotificationReadHooks.delivered = status
        NotificationReadHooks.counts = { $0.account.postbox.combinedView(keys: [.unreadCounts(items: [.total(nil), .totalInGroup(Namespaces.PeerGroup.archive)])]) |> map { _ in () } }
        NotificationReadHooks.message = { engine, id in engine.account.postbox.transaction { transaction in
            guard let message = transaction.getMessage(id) else { return nil }
            let top = message.threadId.flatMap { transaction.getMessageHistoryThreadTopMessage(peerId: id.peerId, threadId: $0, namespaces: [id.namespace]) }
            return (EngineMessage(message), top == message.index)
        } }
        let texts = ["LockedPreview": "New message", "MarkAsRead": "Mark as Read", "Reply": "Reply", "Input.Reply": "Write a reply"]
        let english = TelegramCore.Localization(version: 0, entries: texts.map { .string(key: "Notification." + $0, value: $1) })
        applyUILocalization(LocalizationSettings(primaryComponent: LocalizationComponent(languageCode: "en", localizedName: "English", localization: english, customPluralizationCode: nil), secondaryComponent: nil))
        Platform.install(Platform.headless(notifications: center))
        let own = testUser(1, first: "Own"), peers: [Peer] = [own, ann, bob, guide, family]
        offline = try OfflineAccount.open(at: root.path, server: server, state: .init(pts: 1, qts: 0, date: 1, seq: 1)) { transaction in
            transaction.updatePeersInternal(peers) { $1 }
            transaction.updateCurrentPeerNotificationSettings(Dictionary(uniqueKeysWithValues: peers.map { ($0.id, TelegramPeerNotificationSettings.defaultSettings) }))
            for peer in peers {
                transaction.updatePeerChatListInclusion(peer.id, inclusion: .ifHasMessagesOrOneOf(groupId: .root, pinningIndex: nil, minTimestamp: nil))
                transaction.resetIncomingReadStates([peer.id: [Namespaces.Message.Cloud: .idBased(maxIncomingReadId: 0, maxOutgoingReadId: 0, maxKnownId: 0, count: 0, markedUnread: false)]])
            }
        }
        var host = NotificationHost(account: { [unowned self] in $0 == offline.account.id ? offline.account : nil }, isKeyWindow: { [unowned self] _ in isKeyWindow },
                                    requestsAttention: { [unowned self] in attention += 1; return false }, open: { [unowned self] in opened.append($0) })
        host.isLocked = { [unowned self] in isLocked }
        host.whenUnlocked = { [unowned self] in if isLocked { waiting.append($0) } else { $0() } }
        host.sound = { "Played \($0)" }
        host.rewrite = { [unowned self] _, text in rewrites ? .single(text + "!") |> delay(0.05, queue: .mainQueue()) : nil }
        host.sent = { [unowned self] in reported.append($1) }
        notifications = AppNotifications(host)
        listener = NotificationListener(accountManager: offline.manager, screenLocked: screenLocked.get(),
            isKeyWindow: { [unowned self] _ in windowChecks += 1; return isKeyWindow }, deliver: { [unowned self] in notifications.deliver($0) })
        follow([offline.account])
        offline.account.shouldBeServiceTaskMaster.set(.single(.always))
        offline.account.resetStateManagement()
        finish(offline.account.stateManager.isUpdating |> filter { !$0 } |> take(1), "the first difference")
    }

    override func tearDown() {
        follow([]); DeliveredNotifications.queue.sync {}
        change { _ in }; Postbox.sharedQueue.sync {}
        HiddenChatsContext.remove(accountId: offline.account.id)
        (listener, notifications, offline) = (nil, nil, nil)
        Platform.install(previous)
        OfflineAccount.removeAccountDirectory(root)
        super.tearDown()
    }

    private func follow(_ accounts: [Account]) { listener.updateAccounts((accounts.first, accounts.map { ($0.id, $0) })) }

    private func wait(_ what: String, line: UInt = #line, until done: () -> Bool) {
        let deadline = Date().addingTimeInterval(20)
        while !done(), Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.005)) }
        XCTAssertTrue(done(), what, line: line)
    }

    private func change(_ update: @escaping (Transaction) -> Void) { finish(offline.account.postbox.transaction(update), "change") }
    private func finish<T>(_ signal: Signal<T, NoError>, _ what: String, line: UInt = #line) {
        var done = false
        _ = (signal |> deliverOnMainQueue).start(completed: { done = true })
        wait(what, line: line) { done }
    }

    private func shown(_ count: Int = 1, line: UInt = #line) -> [PlatformNotificationRequest] {
        wait("\(count) notifications", line: line) { center.posted.count >= count }
        return center.posted
    }

    private func respond(_ response: PlatformNotificationResponse, to message: EngineMessage.Id, source: EngineMessage.Id? = nil, account: Int64? = nil) {
        var userInfo: [String: Any] = ["accountId": account ?? offline.account.id.int64, "timestamp": Int32(1)]
        setNotificationMessageId(message, for: "reply", in: &userInfo)
        if let source { setNotificationMessageId(source, for: "source", in: &userInfo) }
        center.delegate?.platformNotification(PlatformDeliveredNotification(identifier: "shown", userInfo: userInfo), didReceive: response)
    }

    private func store(_ id: Int32, in chat: Peer, threadId: Int64? = nil, flags: StoreMessageFlags = [.Incoming], attributes: [MessageAttribute] = []) -> EngineMessage.Id {
        let messageId = EngineMessage.Id(peerId: chat.id, namespace: Namespaces.Message.Cloud, id: id)
        change { transaction in
            _ = transaction.addMessages([StoreMessage(id: messageId, customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: threadId, timestamp: id, flags: flags, tags: [], globalTags: [], localTags: [],
                                                      forwardInfo: nil, authorId: chat.id, text: "Question", attributes: attributes, media: [])], location: .UpperHistoryBlock)
        }
        return messageId
    }

    @discardableResult private func react(to id: Int32, in chat: Peer, isUnseen: Bool = true) -> EngineMessage.Id {
        let message = store(id, in: chat, flags: [])
        change { [ann, bob, guide] in $0.replaceContactPeerIds(Set([ann, bob, guide].map(\.id))) }
        server.react("❤", to: message, isUnseen: isUnseen)
        return message
    }

    private func sent(to chat: Peer) -> [Message] {
        var messages: [Message] = []
        change { $0.withAllMessages(peerId: chat.id, namespace: Namespaces.Message.Local) { messages.append($0); return true } }
        return messages
    }

    func testANewMessageIsShownWithAReplyAndASound() throws {
        server.send("Hello", from: ann.id, id: 1)
        let shown = try XCTUnwrap(shown().first)
        XCTAssertEqual([shown.title, shown.body, shown.categoryIdentifier, shown.dismissButtonTitle], ["Ann", "Hello", "reply", "Mark as Read"])
        XCTAssertEqual(NotificationOpening(shown.userInfo), .message(offline.account.id, EngineMessage.Id(peerId: ann.id, namespace: Namespaces.Message.Cloud, id: 1), source: nil, thread: nil))
        XCTAssertEqual(center.categories.map(\.identifier), ["reply"])
        XCTAssertEqual(center.categories.first?.reply?.placeholder, "Write a reply")
    }

    func testASavedSoundIsFetchedBeforeTheNotificationPlaysIt() throws {
        let resource = CloudDocumentMediaResource(datacenterId: 1, fileId: 7, accessHash: 0, size: 3, fileReference: nil, fileName: nil), key = ValueBoxKey(MemoryBuffer(data: Data(count: 8)))
        let file = TelegramMediaFile(fileId: EngineMedia.Id(namespace: Namespaces.Media.CloudFile, id: 7), partialReference: nil, resource: resource, previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "audio/mp4", size: 3, attributes: [], alternativeRepresentations: [])
        let saved = TelegramPeerNotificationSettings(muteState: .default, messageSound: .cloud(fileId: 7), displayPreviews: .default, storySettings: .default), ann = ann.id, mediaBox = offline.account.postbox.mediaBox
        change {
            $0.putItemCacheEntry(id: ItemCacheEntryId(collectionId: Namespaces.CachedItemCollection.notificationSoundList, key: key), entry: CodableEntry(NotificationSoundList(hash: 1, sounds: [.init(file: file)]))!)
            $0.updateCurrentPeerNotificationSettings([ann: saved])
        }
        var loading: Subscriber<MediaResourceDataFetchResult, MediaResourceDataFetchError>?
        mediaBox.fetchResource = { asked, _, _ in
            Signal { subscriber in
                Queue.mainQueue().async { if asked.id == resource.id { loading = subscriber } }
                return EmptyDisposable
            }
        }
        server.send("Hello", from: ann, id: 1)
        wait("the sound is asked for") { loading != nil }
        XCTAssertEqual(center.posted.count, 0)
        loading?.putNext(.dataPart(resourceOffset: 0, data: Data([1, 2, 3]), range: 0 ..< 3, complete: true))
        XCTAssertEqual(shown().first?.soundName, "Played \(mediaBox.resourceStoragePath(resource))")
        mediaBox.encryptionKeyProvider = { MediaBoxEncryptionKey(id: 7, key: Data(repeating: 5, count: 32)) }
        mediaBox.encryptWrites = true
        mediaBox.storeResourceData(MediaResourceId("protected"), data: Data([4, 5, 6]), synchronous: true)
        let stored = try XCTUnwrap(mediaBox.completedResourceStoragePath(id: MediaResourceId("protected")))
        let copies = root.appendingPathComponent("copies")
        let copy = copies.path + "/notification-sounds/" + (stored as NSString).lastPathComponent
        XCTAssertEqual([notificationToneFilePath(stored, container: nil), notificationToneFilePath(stored, container: copies), notificationToneFilePath(stored, container: copies), notificationToneFilePath(root.path + "/absent", container: copies)], [nil, copy, copy, root.path + "/absent"])
        XCTAssertEqual([FileManager.default.contents(atPath: copy), MediaBoxContent.read(path: stored), FileManager.default.contents(atPath: stored)].map { $0 == Data([4, 5, 6]) }, [true, true, false])
    }

    func testAMessageThatMustNotDisturbIsNotShown() {
        let muted = TelegramPeerNotificationSettings(muteState: .muted(until: .max), messageSound: .default, displayPreviews: .default, storySettings: .default), ann = ann.id
        change { $0.updateCurrentPeerNotificationSettings([ann: muted]) }
        server.send("Muted", from: ann, id: 1)
        server.send("Quiet", from: bob.id, id: 2, silent: true)
        server.send("Loud", from: bob.id, id: 3)
        let shown = shown(2)
        XCTAssertEqual(shown.map(\.body), ["Quiet", "Loud"])
        XCTAssertEqual(shown.map(\.title), ["Bob 🔕", "Bob"])
        XCTAssertEqual(shown.map { $0.soundName != nil }, [false, true])
    }

    func testTheLockTakesTheTextsBackStopsThoseOnTheirWayAndHidesTheNextOnes() {
        server.send("Shown", from: ann.id, id: 1)
        let text = shown()[0]
        var answers: [() -> Void] = []
        center.answer = { answers.append($0) }
        for sound in ["chime", nil] { notifications.deliver(PlatformNotificationRequest(identifier: "late", title: "Ann", body: "Late", soundName: sound, userInfo: text.userInfo)) }
        answers.removeFirst()()
        DeliveredNotifications.lock()
        center.answer = { $0() }
        XCTAssertEqual(answers.count, 2)
        answers.forEach { $0() }
        wait("taken back") { center.removed == [text.identifier] }
        screenLocked.set(true)
        server.send("Secret", from: ann.id, id: 2)
        let hidden = shown(2)[1]
        XCTAssertFalse(hidden.title.contains("Ann"))
        XCTAssertEqual([hidden.body, hidden.categoryIdentifier, hidden.soundName], ["New message", nil, nil])
        XCTAssertNil(hidden.image)
    }

    func testTheWindowInFrontShowsNothingUnlessTheSettingAllowsIt() {
        isKeyWindow = true
        server.send("Seen", from: ann.id, id: 1)
        wait("the look at the window") { windowChecks == 1 }
        XCTAssertEqual(center.posted.count, 0)
        listener.showNotificationsOutOfFocus = false
        server.send("Always", from: ann.id, id: 2)
        XCTAssertEqual(shown().map(\.body), ["Always"])
    }

    func testAHiddenChatStaysHidden() {
        let ann = ann.id
        _ = HiddenChatsStorage.update(engine: TelegramEngine(account: offline.account), userId: offline.account.peerId) { $0.adding([ann]) }.start()
        wait("hidden") { HiddenChatsContext.context(for: offline.account).current.hiddenPeerIds.contains(ann) }
        server.send("Private", from: ann, id: 1)
        server.send("Open", from: bob.id, id: 2)
        XCTAssertEqual(shown().map(\.body), ["Open"])
    }

    func testARemovedAccountTakesItsNotificationsAwayAndShowsNothing() {
        server.send("Before", from: ann.id, id: 1)
        let before = shown()
        follow([])
        wait("removed") { center.removed == Set(before.map(\.identifier)) }
        var isHeard = false
        let messages = (offline.account.stateManager.notificationMessages |> filter { !$0.isEmpty } |> take(1) |> deliverOnMainQueue).start(completed: { isHeard = true })
        defer { messages.dispose() }
        server.send("After", from: ann.id, id: 2)
        wait("the message") { isHeard }
        follow([offline.account])
        change { _ in }
        server.send("Again", from: ann.id, id: 3)
        XCTAssertEqual(shown(2).map(\.body), ["Before", "Again"])
    }

    func testNothingIsLostWhileAPictureLoadsAndWhatIsReadDeletedOrSwitchedOffStaysHidden() {
        let photo = TelegramMediaImageRepresentation(dimensions: PixelDimensions(width: 1, height: 1), resource: LocalFileMediaResource(fileId: 1), progressiveSizes: [], immediateThumbnailData: nil)
        change { [ann] in $0.updatePeersInternal([ann.withUpdatedPhoto([photo])]) { $1 } }
        react(to: 5, in: ann)
        server.readContents([5])
        for (index, chat) in [ann, bob, bob, guide].enumerated() {
            server.send("Private", from: chat.id, id: Int32(index + 1))
            wait("the message") { unread(chat) > 0 }
        }
        change { [bob] in $0.applyIncomingReadMaxId(EngineMessage.Id(peerId: bob.id, namespace: Namespaces.Message.Cloud, id: 2)) }
        server.delete([4])
        finish(updateInAppNotificationSettingsInteractively(accountManager: offline.manager) { $0.with(\.displayPreviews, false) }, "the setting")
        XCTAssertEqual(shown(2).map { [$0.title, $0.body] }, [["Ann", "New message"], ["Bob", "New message"]])
    }

    func testPermissionIsAskedOnceAndRespected() {
        center.status = .notDetermined
        server.send("First", from: ann.id, id: 1)
        XCTAssertEqual(shown().map(\.body), ["First"])
        center.status = .denied
        notifications.deliver(PlatformNotificationRequest(identifier: "denied", title: "Ann", body: "Second"))
        center.status = .authorized
        notifications.deliver(PlatformNotificationRequest(identifier: "silent", title: "Ann", body: "Third"))
        notifications.deliver(PlatformNotificationRequest(identifier: "loud", title: "Ann", body: "Fourth", soundName: "chime"))
        XCTAssertEqual(center.posted.map(\.body), ["First", "Third", "Fourth"])
        XCTAssertEqual(center.posted.suffix(2).map(\.soundName), [nil, "Played chime"])
        XCTAssertEqual(center.questions, 1)
    }

    func testARefusedPermissionAndSwitchedOffSoundsAreRespected() {
        (center.status, center.grants) = (.notDetermined, false)
        notifications.deliver(PlatformNotificationRequest(identifier: "refused", title: "Ann", body: "Refused"))
        XCTAssertTrue(center.posted.isEmpty)
        (center.status, center.sounds) = (.authorized, false)
        notifications.deliver(PlatformNotificationRequest(identifier: "quiet", title: "Ann", body: "Quiet", soundName: "chime"))
        XCTAssertEqual(center.posted.map { [$0.body, $0.soundName] }, [["Quiet", nil]])
    }

    func testAttentionIsForAWindowBehindAnotherOneOnly() {
        let notification = PlatformDeliveredNotification(identifier: "shown", userInfo: ["accountId": offline.account.id.int64])
        for isKey in [false, true] {
            isKeyWindow = isKey
            center.delegate?.platformNotificationDelivered(notification)
            XCTAssertEqual(attention, 1)
        }
    }

    func testAReplyToACommentGoesToItsGroupAndTheAppMayChangeIt() {
        let comment = store(2, in: family)
        rewrites = true
        respond(.replied("Thanks"), to: EngineMessage.Id(peerId: bob.id, namespace: Namespaces.Message.Cloud, id: 5), source: comment)
        wait("the reply") { sent(to: family).map(\.text) == ["Thanks!"] }
        XCTAssertTrue(sent(to: bob).isEmpty)
        XCTAssertEqual(reported, ["Thanks!"])
    }

    func testAReplyGoesToTheChatTheGroupMessageAndTheTopic() {
        let direct = store(1, in: ann), grouped = store(2, in: family), topic = store(9, in: guide, threadId: 7)
        for message in [direct, grouped, topic] { respond(.replied("Answer \(message.id)"), to: message) }
        let chats: [Peer] = [ann, family, guide]
        wait("three replies") { chats.allSatisfy { sent(to: $0).count == 1 } }
        let replies = chats.flatMap { sent(to: $0) }
        XCTAssertEqual(replies.map(\.text), ["Answer 1", "Answer 2", "Answer 9"])
        XCTAssertEqual(replies.map { ($0.attributes.first { $0 is ReplyMessageAttribute } as? ReplyMessageAttribute)?.messageId.id }, [nil, 2, 7])
        XCTAssertEqual(replies.last?.threadId, 7)
        XCTAssertTrue(opened.isEmpty)
    }

    func testAReplyBehindTheLockIsDroppedAndAClickWaits() {
        let message = store(1, in: ann)
        isLocked = true
        respond(.replied("Written behind the lock"), to: message)
        XCTAssertEqual(waiting.count, 1, "the lock screen comes forward")
        respond(.opened, to: message)
        XCTAssertTrue(opened.isEmpty)
        isLocked = false
        waiting.forEach { $0() }
        XCTAssertEqual(opened.map(NotificationOpening.init), [.message(offline.account.id, message, source: nil, thread: nil)])
        change { _ in }
        XCTAssertEqual(sent(to: ann).count, 0)
    }

    func testAReplyFromBeforeTheLockIsSentUnlessTheAppStillChangesIt() {
        let message = store(1, in: ann)
        respond(.replied("In time"), to: message)
        isLocked = true
        wait("the reply") { sent(to: ann).map(\.text) == ["In time"] }
        isLocked = false
        rewrites = true
        respond(.replied("Too late"), to: message)
        isLocked = true
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        isLocked = false
        XCTAssertEqual(sent(to: ann).map(\.text), ["In time"])
    }

    func testMarkAsReadReadsTheChat() throws {
        server.send("Hello", from: ann.id, id: 1)
        let shown = try XCTUnwrap(shown().first), markAsRead = { [center] in
            center.delegate?.platformNotification(PlatformDeliveredNotification(identifier: shown.identifier, userInfo: shown.userInfo), didReceive: .dismissedWithButton)
        }
        XCTAssertEqual(unread(ann), 1)
        isLocked = true
        markAsRead()
        change { _ in }
        XCTAssertEqual(unread(ann), 1)
        isLocked = false
        markAsRead()
        wait("read") { unread(ann) == 0 }
        wait("removed") { center.removed == [shown.identifier] }
    }

    private func seedTopics(_ peer: EnginePeer.Id, _ counts: [(Int64, Int32)]) {
        change { transaction in counts.forEach { threadId, unread in
            let data = MessageHistoryThreadData(creationDate: 0, isOwnedByMe: false, author: peer, info: .init(title: "Topic", icon: nil, iconColor: 0), incomingUnreadCount: unread, isMarkedUnread: false, maxIncomingReadId: 10, maxKnownMessageId: 13, maxOutgoingReadId: 0, isClosed: false, isHidden: false, notificationSettings: .defaultSettings, isMessageFeeRemoved: false)
            transaction.setMessageHistoryThreadInfo(peerId: peer, threadId: threadId, info: CodableEntry(data).map { StoredMessageHistoryThreadInfo(data: $0, summary: .init(totalUnreadCount: unread, isMarkedUnread: false, mutedUntil: nil, maxOutgoingReadId: 0)) })
        } }
    }

    func testMarkAsReadReadsOnlyWhatTheNotificationShowed() {
        let heart = ReactionsMessageAttribute.RecentPeer(value: .stars, isLarge: false, isUnseen: true, isMy: false, peerId: ann.id, timestamp: 1), mention = ConsumablePersonalMentionMessageAttribute(consumed: false, pending: false)
        let liked = store(5, in: guide, threadId: 8, flags: [], attributes: [ReactionsMessageAttribute(canViewList: true, isTags: false, reactions: [], recentPeers: [heart], topPeers: [])]), other = store(11, in: guide, threadId: 7)
        let shown = store(12, in: guide, threadId: 8, attributes: [mention]), newest = store(13, in: guide, threadId: 8), bot = guide.id
        seedTopics(bot, [(7, 1), (8, 5)])
        for (message, expected) in [(liked, [1, 5, 1]), (shown, [1, 4, 0]), (other, [0, 4, 0]), (newest, [0, 0, 0])] as [(EngineMessage.Id, [Int])] {
            var left: [Int] = []
            respond(.dismissedWithButton, to: message)
            wait("\(message.id) leaves \(expected)") {
                change { transaction in
                    left = [7, 8].compactMap { transaction.getMessageHistoryThreadInfo(peerId: bot, threadId: $0)?.data.get(MessageHistoryThreadData.self) }.map { Int($0.incomingUnreadCount) }
                    left.append([liked, shown].flatMap { transaction.getMessage($0)?.attributes ?? [] }.filter { ($0 as? ReactionsMessageAttribute)?.hasUnseen == true || ($0 as? ConsumablePersonalMentionMessageAttribute)?.pending == false }.count)
                }
                return left == expected
            }
        }
        wait("the chat") { unread(guide) == 0 }
    }

    func testANotificationGoesAwayWhenItsMessageIsDeleted() {
        server.send("Mistake", from: ann.id, id: 1)
        server.send("Kept", from: bob.id, id: 2)
        let shown = shown(2)
        server.delete([1])
        wait("removed") { !center.removed.isEmpty }
        change { _ in }
        XCTAssertEqual(center.removed, [shown[0].identifier])
    }

    func testANotificationOfAReactionGoesAwayWithTheOwnMessage() {
        var userInfo: [String: Any] = ["accountId": offline.account.id.int64]
        setNotificationMessageId(store(1, in: ann, flags: []), for: "reply", in: &userInfo)
        notifications.deliver(PlatformNotificationRequest(identifier: "reaction", title: "Ann", body: "Liked it", userInfo: userInfo))
        server.delete([1])
        wait("removed") { center.removed == ["reaction"] }
    }

    func testASeenReactionTakesOnlyItsNotificationAwayAndSoDoesTheNextOne() {
        let messages = [ann, bob, guide].enumerated().map { react(to: Int32($0 + 1), in: $1, isUnseen: $1 !== guide) }
        server.send("Hello", from: ann.id, id: 4)
        let seen = NotificationKey.deliveredMessage(messages[0], accountId: offline.account.id)
        XCTAssertEqual(shown(4).map(\.title).sorted(), ["Ann", "Ann", "Bob", "Guide"])
        server.readContents([1])
        wait("removed") { !center.removed.isEmpty }
        change { _ in }
        XCTAssertEqual(center.removed, [seen])
        center.removed = []
        server.react("🔥", to: messages[0])
        XCTAssertEqual(shown(5).last?.identifier, seen)
        change { _ in }
        XCTAssertEqual(center.removed, [])
        offline.account.viewTracker.updateMarkReactionsAndVotesSeenForMessageIds(messageIds: [messages[0]])
        wait("removed again") { center.removed == [seen] }
    }

    func testAReactionThatComesWhileTheSeenOneIsTakenAwayStays() {
        react(to: 1, in: ann)
        var next = shown()[0], asked = 0
        next.userInfo["reaction"] = "the next one"
        center.whenAskedForPending = { [center] in (asked, center.posted) = (asked + 1, [next]) }
        server.readContents([1])
        wait("the request") { asked > 0 }
        change { _ in }
        XCTAssertEqual(center.removed, [])
    }

    func testReadingOnAnotherDeviceClearsTheNotificationsOfAnAccountInTheBackground() {
        react(to: 3, in: guide)
        let reaction = shown()[0].identifier
        listener.updateAccounts((nil, [(offline.account.id, offline.account)]))
        server.send("Hello", from: ann.id, id: 1)
        server.send("Kept", from: bob.id, id: 2)
        let posted = shown(3), ann = ann.id
        change { $0.applyIncomingReadMaxId(EngineMessage.Id(peerId: ann, namespace: Namespaces.Message.Cloud, id: 1)) }
        wait("removed") { !center.removed.isEmpty }
        change { _ in }
        XCTAssertEqual(center.removed, [posted[1].identifier])
        server.readContents([3])
        wait("the reaction") { center.removed == [posted[1].identifier, reaction] }
    }

    func testATopicReadOnAnotherDeviceTakesItsNotificationAway() {
        let club = TelegramChannel(id: testPeerId(Namespaces.Peer.CloudChannel, 6), accessHash: .personal(1), title: "Club", username: nil, photo: [], creationDate: 0, version: 0, participationStatus: .member, info: .group(.init(flags: [])), flags: [.isForum], restrictionInfo: nil, adminRights: nil, bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil)
        change { transaction in
            transaction.updatePeersInternal([club]) { $1 }
            transaction.updatePeerChatListInclusion(club.id, inclusion: .ifHasMessagesOrOneOf(groupId: .root, pinningIndex: nil, minTimestamp: nil))
            transaction.resetIncomingReadStates([club.id: [Namespaces.Message.Cloud: .idBased(maxIncomingReadId: 0, maxOutgoingReadId: 0, maxKnownId: 13, count: 2, markedUnread: false)]])
        }
        var topics = 0
        let markers = (DeliveredNotifications.topicMarkers(TelegramEngine(account: offline.account)) |> deliverOnMainQueue).start(next: { topics = $0.count })
        defer { markers.dispose() }
        for (id, threadId) in [(Int32(12), Int64(7)), (13, 8)] {
            var userInfo: [String: Any] = ["accountId": offline.account.id.int64]
            setNotificationMessageId(store(id, in: club, threadId: threadId), for: "reply", in: &userInfo)
            notifications.deliver(PlatformNotificationRequest(identifier: "topic \(threadId)", title: "Club", body: "Question", userInfo: userInfo))
        }
        seedTopics(club.id, [(7, 1), (8, 1)])
        _ = shown(2); change { _ in }; DeliveredNotifications.queue.sync {}
        wait("both topic observers") { topics == 2 }
        server.readTopic(7, in: club.id, upTo: 12)
        wait("the topic is read") {
            var read: Int32 = 0
            change { read = $0.getMessageHistoryThreadInfo(peerId: club.id, threadId: 7)?.data.get(MessageHistoryThreadData.self)?.maxIncomingReadId ?? 0 }
            return read == 12
        }
        wait("removed") { center.removed == ["topic 7"] && topics == 1 }
        server.readTopic(8, in: club.id, upTo: 13)
        wait("all topic observers released") { center.removed == ["topic 7", "topic 8"] && topics == 0 }
    }

    func testOpeningAndAnUnknownAccountStayWithTheApp() {
        let message = store(1, in: ann)
        respond(.opened, to: message)
        XCTAssertEqual(opened.count, 1)
        respond(.replied("Lost"), to: message, account: 99)
        respond(.dismissedWithButton, to: message, account: 99)
        XCTAssertEqual(sent(to: ann).count, 0)
        XCTAssertEqual(unread(ann), 1)
    }

    private func unread(_ chat: Peer) -> Int32 {
        var count: Int32 = 0
        change { count = $0.getCombinedPeerReadState(chat.id)?.count ?? 0 }
        return count
    }
}
