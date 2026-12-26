import PlatformServices
import Postbox
import SwiftSignalKit
import TelegramCore
import XCTest
@testable import NotificationRules

final class NotificationPresentationTests: XCTestCase {
    override class func setUp() {
        super.setUp()
        let logs = NSTemporaryDirectory() + "notification-rules-tests-log", logger = Logger(rootPath: logs, basePath: logs)
        logger.logToFile = false
        logger.logToConsole = false
        Logger.setSharedLogger(logger)
    }

    private func story(_ id: Int64, _ stamp: Int32, _ unseen: Bool = true) -> EngineStorySubscriptions.Item {
        EngineStorySubscriptions.Item(peer: .user(testUser(id, first: "Alice", last: "Smith")), hasUnseen: unseen, hasUnseenCloseFriends: false, hasLiveItems: false, hasPending: false, storyCount: 1, unseenCount: unseen ? 1 : 0, lastTimestamp: stamp)
    }

    private func readFromTestPostbox<Value>(_ read: @escaping (Transaction) -> Value) throws -> Value {
        initializeAccountManagement()
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { Postbox.sharedQueue.sync { try? FileManager.default.removeItem(at: root) } }
        let key = try XCTUnwrap(ValueBoxEncryptionParameters.Key(data: Data(repeating: 7, count: 32)))
        let salt = try XCTUnwrap(ValueBoxEncryptionParameters.Salt(data: Data(repeating: 9, count: 16)))
        let opened = openPostbox(basePath: root.path, seedConfiguration: telegramPostboxSeedConfiguration, encryptionParameters: .init(forceEncryptionIfNoSet: false, key: key, salt: salt), timestampForAbsoluteTimeBasedOperations: 0, isMainProcess: true, isTemporary: true, isReadOnly: false, useCopy: false, useCaches: true, removeDatabaseOnError: true)
        let result = opened |> mapToSignal { opened -> Signal<Value, NoError> in
            guard case let .postbox(postbox) = opened else { return .complete() }
            return postbox.transaction { read($0) } |> mapToSignal { value in postbox.mediaBox.cacheStorageBox.all() |> map { _ in withExtendedLifetime(postbox) { value } } }
        }
        let done = expectation(description: "Read the database")
        var value: Value?
        let request = (result |> take(1) |> deliverOnMainQueue).start(next: { value = $0; done.fulfill() })
        defer { request.dispose() }
        wait(for: [done], timeout: 20)
        return try XCTUnwrap(value)
    }

    func testRemotelyReadNotificationsAreSelectedPerChatAndTopic() throws {
        let chat = testPeerId(Namespaces.Peer.CloudUser, 1), bot = testPeerId(Namespaces.Peer.CloudUser, 2)
        let account = AccountRecordId(rawValue: 1)
        let identifiers = try readFromTestPostbox { transaction -> [String] in
            let messages: [(String, PeerId, Int32, Int64?, StoreMessageFlags)] = [("chat read", chat, 10, nil, [.Incoming]), ("chat unread", chat, 11, nil, [.Incoming]), ("own", chat, 9, nil, []), ("topic read", bot, 120, 100, [.Incoming]), ("other topic unread", bot, 115, 101, [.Incoming])]
            _ = transaction.addMessages(messages.map { _, peerId, id, threadId, flags in
                StoreMessage(id: MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: id), customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: threadId, timestamp: id, flags: flags, tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: peerId, text: "", attributes: [], media: [])
            }, location: .Random)
            transaction.resetIncomingReadStates([chat: [Namespaces.Message.Cloud: .idBased(maxIncomingReadId: 10, maxOutgoingReadId: 0, maxKnownId: 11, count: 1, markedUnread: false)]])
            for (threadId, readId) in [(Int64(100), Int32(120)), (101, 0)] {
                let data = MessageHistoryThreadData(creationDate: 0, isOwnedByMe: false, author: bot, info: .init(title: "Topic", icon: nil, iconColor: 0), incomingUnreadCount: 0, isMarkedUnread: false, maxIncomingReadId: readId, maxKnownMessageId: 120, maxOutgoingReadId: 0, isClosed: false, isHidden: false, notificationSettings: .defaultSettings, isMessageFeeRemoved: false)
                guard let entry = CodableEntry(data) else { continue }
                transaction.setMessageHistoryThreadInfo(peerId: bot, threadId: threadId, info: StoredMessageHistoryThreadInfo(data: entry, summary: .init(totalUnreadCount: 0, isMarkedUnread: false, mutedUntil: nil, maxOutgoingReadId: 0)))
            }
            let delivered: [PlatformDeliveredNotification] = [Int64(1), 2].flatMap { accountId in
                messages.map { name, peerId, id, _, _ in
                    PlatformDeliveredNotification(identifier: "\(accountId) \(name)", userInfo: ["accountId": accountId, "reply.message.id": id, "reply.message.namespace": Namespaces.Message.Cloud, "reply.peer.namespace": peerId.namespace._internalGetInt32Value(), "reply.peer.id": peerId.id._internalGetInt64Value()])
                }
            }
            return readNotificationIdentifiers(delivered, accountId: account, transaction: transaction)
        }
        XCTAssertEqual(identifiers, ["1 chat read", "1 topic read"])
    }

    func testToneAndPreviewFollowTheSameSettingsAsInTheEngine() throws {
        let ann = testUser(2, first: "Ann"), group = testChannel(3, broadcast: false), forum = testChannel(4, broadcast: false, flags: .isForum), news = testChannel(5, broadcast: true)
        let secret = TelegramSecretChat(id: testPeerId(Namespaces.Peer.SecretChat, 6), creationDate: 0, regularPeerId: ann.id, accessHash: 0, role: .participant, embeddedState: .active, messageAutoremoveTimeout: nil)
        let personal = NotificationInfoMessageAttribute(flags: .personal)
        let cases: [(name: String, chat: Peer, topic: Int64?, attributes: [MessageAttribute], levels: [PeerId], unrelated: PeerId?)] = [
            ("private chat", ann, nil, [], [ann.id], nil),
            ("secret chat", secret, nil, [], [ann.id], nil),
            ("group", group, nil, [], [group.id], ann.id),
            ("mention in a group", group, nil, [personal], [ann.id], group.id),
            ("topic", forum, 100, [], [forum.id], ann.id),
            ("mention in a topic", forum, 100, [personal], [ann.id], forum.id),
            ("channel", news, nil, [], [news.id], nil),
        ]
        let tones: [PeerMessageSound] = [.default, .none, .bundledModern(id: 1)], previews: [PeerNotificationDisplayPreviews] = [.default, .show, .hide]
        func settings(_ sound: PeerMessageSound, _ preview: PeerNotificationDisplayPreviews) -> TelegramPeerNotificationSettings {
            TelegramPeerNotificationSettings(muteState: .default, messageSound: sound, displayPreviews: preview, storySettings: .default)
        }
        let compared = try readFromTestPostbox { transaction -> (checked: Int, wrong: [String]) in
            transaction.updatePeersInternal([ann, group, forum, news, secret]) { $1 }
            var checked = 0, wrong: [String] = []
            for (index, item) in cases.enumerated() {
                let namespace = item.chat is TelegramSecretChat ? Namespaces.Message.SecretIncoming : Namespaces.Message.Cloud
                let id = MessageId(peerId: item.chat.id, namespace: namespace, id: Int32(index + 200))
                _ = transaction.addMessages([StoreMessage(id: id, customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: item.topic, timestamp: id.id, flags: [.Incoming], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: ann.id, text: "", attributes: item.attributes, media: [])], location: .Random)
                guard let message = transaction.getMessage(id) else { wrong.append("\(item.name) isn't stored"); continue }
                if let unrelated = item.unrelated { transaction.updateCurrentPeerNotificationSettings([unrelated: settings(.bundledClassic(id: 7), .hide)]) }
                for (tone, preview) in [(0, 0)] + (1 ..< 27).map({ ($0, 0) }) + (1 ..< 18).map({ (0, $0) }) {
                    if item.topic == nil && (tone % 3 != 0 || preview % 3 != 0) { continue }
                    let topicSettings = settings(tones[tone % 3], previews[preview % 3])
                    if let topic = item.topic {
                        let data = MessageHistoryThreadData(creationDate: 0, isOwnedByMe: false, author: ann.id, info: .init(title: "Topic", icon: nil, iconColor: 0), incomingUnreadCount: 0, isMarkedUnread: false, maxIncomingReadId: 0, maxKnownMessageId: 0, maxOutgoingReadId: 0, isClosed: false, isHidden: false, notificationSettings: topicSettings, isMessageFeeRemoved: false)
                        guard let entry = CodableEntry(data) else { continue }
                        transaction.setMessageHistoryThreadInfo(peerId: item.chat.id, threadId: topic, info: StoredMessageHistoryThreadInfo(data: entry, summary: .init(totalUnreadCount: 0, isMarkedUnread: false, mutedUntil: nil, maxOutgoingReadId: 0)))
                    }
                    for level in item.levels { transaction.updateCurrentPeerNotificationSettings([level: settings(tones[tone / 3 % 3], previews[preview / 3 % 3])]) }
                    let category = MessageNotificationSettings(enabled: true, displayPreviews: preview < 9, sound: tones[tone / 9], storySettings: .default)
                    var chosen = GlobalNotificationSettings.defaultSettings.effective
                    (chosen.privateChats, chosen.groupChats, chosen.channels) = (category, category, category)
                    transaction.setPreferencesEntry(key: PreferencesKeys.globalNotifications, value: PreferencesEntry(GlobalNotificationSettings(toBeSynchronized: nil, remote: chosen)))
                    guard let global = transaction.getPreferencesEntry(key: PreferencesKeys.globalNotifications)?.get(GlobalNotificationSettings.self)?.effective else { continue }
                    let engine = messagesForNotification(transaction: transaction, id: id, alwaysReturnMessage: true)
                    let shown = messageNotificationPresentation(peer: message.peers[item.chat.id], globalSettings: global, peerSettings: messageNotificationSettings(message, topic: engine.threadData?.notificationSettings) {
                        transaction.getPeerNotificationSettings(id: $0) as? TelegramPeerNotificationSettings
                    })
                    let sound = shown.sound == .default ? defaultCloudPeerNotificationSound : shown.sound, showPreview = shown.showPreview && !(item.chat is TelegramSecretChat)
                    checked += 1
                    if sound != engine.sound || showPreview != engine.displayContents { wrong.append("\(item.name) \(tone) \(preview): \(sound) \(showPreview), not \(engine.sound) \(engine.displayContents)") }
                }
            }
            return (checked, wrong)
        }
        XCTAssertEqual(compared.checked, 2 * 44 + 5 * 14)
        XCTAssertEqual(compared.wrong, [])
    }

    func testReadingChatSelectsOnlyNotificationsOfTheReadingAccount() {
        let peer = testPeerId(Namespaces.Peer.CloudUser, 1), otherPeer = testPeerId(Namespaces.Peer.CloudUser, 2)
        let reading = AccountRecordId(rawValue: 1)
        let maxId = MessageId(peerId: peer, namespace: Namespaces.Message.Cloud, id: 50)
        let delivered: [(Int64, PeerId, Int32)] = [(1, peer, 40), (1, peer, 51), (1, otherPeer, 40), (2, peer, 40)]
        let selected = delivered.map { accountId, peerId, id in
            var userInfo: [String: Any] = ["accountId": accountId]
            setNotificationMessageId(MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: id), for: "reply", in: &userInfo)
            return notificationIsRead(userInfo, in: peer, upTo: maxId, accountId: reading)
        }
        XCTAssertEqual(selected, [true, false, false, false])
    }

    func testMarkAsReadTargetsTheAccountThatReceivedTheMessage() {
        let message = MessageId(peerId: testPeerId(Namespaces.Peer.CloudUser, 1), namespace: Namespaces.Message.Cloud, id: 7)
        var userInfo: [String: Any] = ["accountId": Int64(2), "timestamp": Int32(100)]
        setNotificationMessageId(message, for: "reply", in: &userInfo)
        let target = notificationReadTarget(userInfo)
        XCTAssertEqual(target?.accountId, AccountRecordId(rawValue: 2))
        XCTAssertEqual(target?.index, MessageIndex(id: message, timestamp: 100))
        userInfo["accountId"] = nil
        XCTAssertNil(notificationReadTarget(userInfo))
    }

    func testBatchPreparationStreamIsolationAndSettings() {
        for primary in [false, true] {
            for notifyAll in [false, true] {
                for enabled in [false, true] {
                    for muteUntil: Int32 in [99, 100, 101] {
                        var reads = 0
                        let allowed = shouldPrepareNotifications(primary: primary, notifyAllAccounts: notifyAll, enabled: enabled, muteUntil: muteUntil, now: { reads += 1; return 100 }())
                        XCTAssertEqual(allowed, enabled && muteUntil < 100 && (primary || notifyAll))
                        XCTAssertEqual(reads, enabled && (primary || notifyAll) ? 1 : 0)
                    }
                }
            }
        }

        let m1 = ValuePipe<[Int]>(), r1 = ValuePipe<[Int]>()
        var enabled = false, delivered: [Int] = [], lookups = 0
        let req1 = startNotificationBatches(messages: m1.signal(), reactions: r1.signal()) { $0.start(next: { m, r in lookups += 1; if enabled { delivered += m + r } }) }
        m1.putNext([1, 2]); enabled = true; r1.putNext([3]); enabled = false; r1.putNext([4]); enabled = true; m1.putNext([5, 6])
        req1.dispose(); m1.putNext([7]); r1.putNext([8])
        XCTAssertEqual(delivered, [3, 5, 6]); XCTAssertEqual(lookups, 4)

        let m2 = ValuePipe<[Int]>(), r2 = ValuePipe<[String]>(), pending = ValuePipe<Int>()
        var work: [Int] = [], stops = 0, out: [Int] = []
        let req2 = startNotificationBatches(messages: m2.signal(), reactions: r2.signal()) { batches in
            (batches |> mapToSignal { m, r -> Signal<Int, NoError> in
                guard !m.isEmpty || !r.isEmpty else { return .complete() }
                work += m
                return r.first == "ready" ? .single(2) : (pending.signal() |> afterDisposed { stops += 1 })
            }).start(next: { out.append($0) })
        }
        m2.putNext([1]); r2.putNext(["ready"]); XCTAssertEqual(out, [2]); XCTAssertEqual(stops, 0)
        pending.putNext(1); XCTAssertEqual(out, [2, 1])
        r2.putNext(["pending"]); req2.dispose(); pending.putNext(3)
        XCTAssertTrue(stops == 2 && work == [1] && out == [2, 1])

        var groupHidden = GlobalNotificationSettingsSet.defaultSettings; groupHidden.groupChats.displayPreviews = false; groupHidden.groupChats.enabled = false
        var groupSilent = GlobalNotificationSettingsSet.defaultSettings; groupSilent.groupChats.displayPreviews = false; groupSilent.groupChats.sound = .none
        var privateSilent = GlobalNotificationSettingsSet.defaultSettings; privateSilent.privateChats.displayPreviews = false; privateSilent.privateChats.sound = .none
        let secret = TelegramSecretChat(id: testPeerId(Namespaces.Peer.SecretChat, 1), creationDate: 0, regularPeerId: testPeerId(Namespaces.Peer.CloudUser, 2), accessHash: 0, role: .participant, embeddedState: .active, messageAutoremoveTimeout: nil)
        let explicitPeer = TelegramPeerNotificationSettings(muteState: .muted(until: .max), messageSound: defaultCloudPeerNotificationSound, displayPreviews: .show, storySettings: .default)
        let expiredPeer = TelegramPeerNotificationSettings(muteState: .muted(until: 1), messageSound: .default, displayPreviews: .hide, storySettings: .default)
        for (peer, global, ps, sound, show, muted) in [
            (nil, groupHidden, nil, PeerMessageSound.default, false, true),
            (nil, groupSilent, explicitPeer, defaultCloudPeerNotificationSound, true, true),
            (secret, privateSilent, nil, .none, false, false),
            (nil, .defaultSettings, expiredPeer, .default, false, false),
        ] as [(Peer?, GlobalNotificationSettingsSet, TelegramPeerNotificationSettings?, PeerMessageSound, Bool, Bool)] {
            let p = messageNotificationPresentation(peer: peer, globalSettings: global, peerSettings: ps)
            XCTAssertTrue(p.sound == sound && p.showPreview == show && p.muted == muted && !p.hideSender)
        }
        var channelsMuted = GlobalNotificationSettingsSet.defaultSettings; channelsMuted.channels.enabled = false
        let broadcast = testChannel(7, broadcast: true), supergroup = testChannel(8, broadcast: false), now: Int32 = 1_800_000_000
        func settings(_ state: PeerMuteState) -> TelegramPeerNotificationSettings { TelegramPeerNotificationSettings(muteState: state, messageSound: .default, displayPreviews: .default, storySettings: .default) }
        for (peer, ps, muted) in [(broadcast, nil, true), (broadcast, settings(.default), true), (broadcast, settings(.unmuted), false), (broadcast, settings(.muted(until: now - 1)), false),
                                  (broadcast, settings(.muted(until: now + 1)), true), (supergroup, nil, false), (supergroup, settings(.muted(until: now + 1)), true)] as [(TelegramChannel, TelegramPeerNotificationSettings?, Bool)] {
            XCTAssertEqual(messageNotificationPresentation(peer: peer, globalSettings: channelsMuted, peerSettings: ps, serverNow: now).muted, muted, "\(peer.id) \(String(describing: ps?.muteState))")
        }
        XCTAssertTrue(messageNotificationPresentation(peer: broadcast, globalSettings: .defaultSettings, peerSettings: settings(.muted(until: now + 30)), serverNow: now).muted)
        XCTAssertFalse(messageNotificationPresentation(peer: broadcast, globalSettings: .defaultSettings, peerSettings: settings(.muted(until: now + 30)), serverNow: now + 60).muted)
        let reaction = reactionNotificationPresentation(settings: PeerReactionNotificationSettings(messages: .contacts, stories: .nobody, hideSender: .hide, sound: defaultCloudPeerNotificationSound))
        XCTAssertTrue(reaction.sound == .default && reaction.showPreview && reaction.hideSender && !reaction.muted)
    }

    func testReactionsToOwnMessagesNotifyAsTheReactor() {
        let me = testUser(1), other = testUser(2)
        func message(from author: TelegramUser, flags: MessageFlags = []) -> Message {
            Message(stableId: 7, stableVersion: 0, id: MessageId(peerId: other.id, namespace: Namespaces.Message.Cloud, id: 7), globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: 0, flags: flags, tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: nil, author: author, text: "", attributes: [], media: [], peers: SimpleDictionary(), associatedMessages: SimpleDictionary(), associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
        }
        let own = message(from: me), incoming = message(from: other, flags: [.Incoming]), scheduled = message(from: me, flags: [.WasScheduled])
        for (source, sender, notifies) in [
            (.reaction(own, other, .builtin("👍"), 0, nil, nil), other.id, true),
            (.reaction(own, me, .builtin("👍"), 0, nil, nil), me.id, false),
            (.messages([own], .root, nil), me.id, false),
            (.messages([incoming], .root, nil), other.id, true),
            (.messages([scheduled], .root, nil), me.id, true),
            (.reaction(scheduled, me, .builtin("👍"), 0, nil, nil), me.id, false),
        ] as [(NotificationSource, PeerId, Bool)] {
            XCTAssertEqual(source.sender(of: source.messages[0])?.id, sender)
            XCTAssertEqual(source.shouldNotify(source.messages[0], accountPeerId: me.id), notifies)
        }
        XCTAssertTrue(NotificationSource.messages([scheduled], .root, nil).isScheduledDelivery(scheduled))
        XCTAssertFalse(NotificationSource.reaction(scheduled, other, .builtin("👍"), 0, nil, nil).isScheduledDelivery(scheduled))
    }

    func testHiddenPreviewsNeverBuildMessageReactionOrThreadText() {
        for locked in [false, true] {
            for previews in [false, true] {
                for (showPreview, hideSender) in [(true, false), (true, true), (false, false), (false, true)] {
                    let p = NotificationPresentation(muted: false, sound: .default, showPreview: showPreview, hideSender: hideSender)
                    for (kind, visible) in [
                        (NotificationPresentation.Preview.message(secret: false), !locked && previews && showPreview),
                        (.message(secret: true), false),
                        (.reaction, !locked && previews && !hideSender),
                    ] {
                        var builds = 0
                        let body = p.preview(kind, displayPreviews: previews, screenLocked: locked) { builds += 1; return ("Body", "Sender → Topic") }
                        XCTAssertTrue(!body.text.isEmpty && (body.text == "Body") == visible && body.subtitle == (visible ? "Sender → Topic" : nil) && builds == (visible ? 1 : 0))
                    }
                }
            }
        }
    }

    func testLockedReactionsNeverRestoreTheChatTitleOrPhoto() {
        let visible = NotificationPresentation(muted: false, sound: .default, showPreview: true, hideSender: false)
        let hidden = NotificationPresentation(muted: false, sound: .default, showPreview: true, hideSender: true)
        for (p, locked, expected) in [(visible, false, "Family"), (visible, true, "Telegram"), (hidden, false, "Telegram"), (hidden, true, "Telegram")] {
            XCTAssertTrue(p.reactionTitle("Family", screenLocked: locked) == expected && p.photo(7, screenLocked: locked) == (expected == "Family" ? 7 : nil))
        }
    }

    func testNotificationBatchesRecheckTheLockAfterLoadingResources() {
        let lock = ValuePromise(false), resources = ValuePipe<Int>()
        let prepared = lock.get() |> take(1) |> mapToSignal { locked in resources.signal() |> map { ($0, locked) } }
        var deliveries: [Int] = [], hidden: [Bool] = []
        let request = (prepared |> deliverNotificationBatches(screenLocked: lock.get())).start(next: { deliveries.append($0); hidden.append($1) })
        resources.putNext(1); lock.set(true); resources.putNext(2); lock.set(false); resources.putNext(3)
        request.dispose(); lock.set(true); resources.putNext(4)
        XCTAssertEqual(deliveries, [1, 2, 3]); XCTAssertEqual(hidden, [false, true, false])
    }

    func testUnlockDoesNotRevealABatchPreparedWhileLocked() {
        var hidden: [Bool] = []
        (Signal<(Int, Bool), NoError>.single((7, true)) |> deliverNotificationBatches(screenLocked: .single(false))).start(next: { hidden.append($1) }).dispose()
        XCTAssertEqual(hidden, [true])
    }

    func testLockedMessagesDoNotWaitForAvatarImages() {
        var loads = 0, deliveries = 0
        notificationPhotos(screenLocked: .single(true)) { () -> [(Int, Signal<Int, NoError>)] in loads += 1; return [(7, .never())] }
            .start(next: { XCTAssertTrue($1 && $0.isEmpty); deliveries += 1 }).dispose()
        XCTAssertEqual(loads, 0); XCTAssertEqual(deliveries, 1)
    }

    func testLockCancelsPendingMessagePhotosAndSuppressesLateImages() {
        let lock = ValuePipe<Bool>(), image = ValuePipe<Int>()
        var starts = 0, cancels = 0, deliveries = 0
        let request = notificationPhotos(screenLocked: lock.signal()) { starts += 1; return [(8, .single(8)), (7, image.signal() |> afterDisposed { cancels += 1 })] }
            .start(next: { XCTAssertTrue($1 && $0.isEmpty); deliveries += 1 })
        lock.putNext(false); lock.putNext(false); XCTAssertTrue(starts == 1 && cancels == 0)
        lock.putNext(true); XCTAssertTrue(cancels == 1 && deliveries == 1)
        image.putNext(7); lock.putNext(false); request.dispose()
        XCTAssertTrue(starts == 1 && deliveries == 1)
    }

    func testUnlockedMessagesKeepTheirOwnPhotosAndStopAfterOneBatch() {
        for (count, missing) in [(0, nil), (1, nil), (1, 0), (2, nil), (2, 0), (2, 1), (5, nil), (5, 3)] as [(Int, Int?)] {
            let lock = ValuePromise(false), image = ValuePipe<Int>()
            var batches: [[Int: Int]] = []
            let request = notificationPhotos(screenLocked: lock.get()) { (0..<count).map { i in (count - i, image.signal() |> map { i == missing ? nil : $0 + i }) } }
                .start(next: { images, locked in XCTAssertFalse(locked); XCTAssertEqual(images.map(\.0), (0..<count).map { count - $0 }); batches.append(notificationPhotosByKey(images)) })
            image.putNext(0); image.putNext(10); lock.set(true); request.dispose()
            XCTAssertEqual(batches, [Dictionary(uniqueKeysWithValues: (0..<count).filter { $0 != missing }.map { (count - $0, $0) })])
        }
    }

    func testSilentNotificationsDoNotWaitForToneFiles() {
        for story in [true, false] {
            for locked in [true, false] {
                var loads = 0, deliveries = 0
                notificationSoundPaths([.default, .cloud(fileId: 42)], screenLocked: locked, deviceTone: locked ? .cloud(fileId: 7) : .none, story: story) { _ in loads += 1; return .never() }
                    .start(next: { XCTAssertTrue($0.isEmpty); deliveries += 1 }).dispose()
                XCTAssertTrue(loads == 0 && deliveries == 1)
            }
        }
    }

    func testLockCancelsThePendingMessageToneAndIgnoresItsLatePath() {
        let lock = ValuePromise(false), paths = ValuePipe<[String]>()
        var cancellations = 0, delivered: [[String]] = [], hidden: [Bool] = []
        let request = notificationResources(paths.signal() |> afterDisposed { cancellations += 1 }, lockedValue: [], initiallyLocked: false, screenLocked: lock.get())
            .start(next: { delivered.append($0); hidden.append($1) })
        lock.set(false); XCTAssertTrue(delivered.isEmpty && cancellations == 0)
        lock.set(true); XCTAssertTrue(cancellations == 1 && hidden == [true])
        lock.set(false); paths.putNext(["late"]); request.dispose()
        XCTAssertTrue(delivered == [[]] && hidden == [true])
    }

    func testLockReleasesPendingStoryResourcesBeforeTheNextNotification() {
        for waitForPhoto in [false, true] {
            let lock = ValuePromise(false), pending = ValuePipe<[Int]>(), batches = ValuePipe<Int>()
            var stops = 0, delivered: [Int] = [], hidden: [Bool] = [], resources: [[Int]] = []
            let waiting = pending.signal() |> afterDisposed { stops += 1 }, ready = Signal<[Int], NoError>.single([7])
            let request = (batches.signal() |> mapToQueue { id in
                storyNotificationResources(photos: id == 1 && waitForPhoto ? waiting : ready, paths: id == 1 && !waitForPhoto ? waiting : ready, initiallyLocked: false, screenLocked: lock.get())
                |> map { ($0 + $1, $2, id) }
            }).start(next: { values, locked, id in delivered.append(id); hidden.append(locked); resources.append(values) })
            batches.putNext(1); lock.set(false); XCTAssertTrue(delivered.isEmpty && stops == 0)
            lock.set(true); XCTAssertTrue(stops == 1 && delivered == [1])
            lock.set(false); batches.putNext(2); pending.putNext([9]); request.dispose()
            XCTAssertTrue(delivered == [1, 2] && hidden == [true, false] && resources == [[], [7, 7]])
        }
    }

    func testStoryResourcesStayHiddenAfterUnlock() {
        let ready = Signal<[Int], NoError>.single([7])
        var deliveries = 0
        storyNotificationResources(photos: ready, paths: ready, initiallyLocked: true, screenLocked: .single(false))
            .start(next: { deliveries += 1; XCTAssertTrue($0.isEmpty && $1.isEmpty && $2) }).dispose()
        XCTAssertEqual(deliveries, 1)
    }

    func testTonesStoryPhotosHistoryAndOverrides() throws {
        if #available(macOS 10.14, *) {
            let custom = PeerMessageSound.cloud(fileId: 42), device = PeerMessageSound.cloud(fileId: 7), disposables = DisposableSet()
            defer { disposables.dispose() }
            for story in [true, false] {
                for sound in [PeerMessageSound.none, .default, custom] {
                    let received = expectation(description: "single sound")
                    disposables.add(notificationSoundPaths([sound, sound], screenLocked: false, deviceTone: device, story: story) { req in
                        if req == custom { return .never() }
                        XCTAssertEqual(req, device); return .single("device")
                    }.start(next: { XCTAssertEqual($0.map(\.0), [sound]); XCTAssertEqual($0.map(\.1), [sound == .none ? nil : "device"]); received.fulfill() }))
                }
                var starts: [PeerMessageSound] = [], deliveries = 0
                notificationSoundPaths([.none, .default, custom, custom, .default], screenLocked: false, deviceTone: device, story: story) { sound in
                    Signal { sub in starts.append(sound); sub.putNext(sound == device ? "device" : "custom"); sub.putCompletion(); return EmptyDisposable }
                }.start(next: { XCTAssertEqual($0.map(\.0), [.none, .default, custom]); XCTAssertEqual($0.map(\.1), [nil, "device", "custom"]); deliveries += 1 }).dispose()
                XCTAssertTrue(starts == [device, custom] && deliveries == 1)
            }
            waitForExpectations(timeout: 8)
        }

        let vis = StoryNotification(peer: story(1, 100).peer, hideSender: false, sound: .default)
        let hid = StoryNotification(peer: story(2, 100).peer, hideSender: true, sound: .default)
        let last = StoryNotification(peer: story(3, 100).peer, hideSender: false, sound: .default)
        for (batch, locked, expected) in [([], false, []), ([hid], false, []), ([vis, hid], false, [vis.peer.id]), ([vis, hid, last], true, []), ([vis, hid, last], false, [vis.peer.id, last.peer.id])] as [([StoryNotification], Bool, [PeerId])] {
            var loads: [PeerId] = [], starts = 0, emissions: [[PeerId]] = []
            let photos = storyNotificationPhotos(batch, screenLocked: locked) { peer -> Signal<(PeerId, Int?), NoError> in
                loads.append(peer.id); return Signal { sub in starts += 1; sub.putNext((peer.id, nil)); return EmptyDisposable }
            }
            (photos |> take(1)).start(next: { emissions.append($0.map(\.0)) }).dispose()
            XCTAssertTrue(loads == expected && starts == expected.count && emissions == [expected])
        }

        let account = story(1, 100), first = story(2, 100), second = story(3, 99), history = StoryNotificationHistory()
        func update(_ items: [EngineStorySubscriptions.Item]) -> [PeerId] { history.update(items, accountId: account.peer.id, minTimestamp: 100)?.map(\.id) ?? [] }
        XCTAssertNil(history.update([first, second], accountId: account.peer.id, minTimestamp: 100))
        XCTAssertEqual(update([second, first]), [])
        XCTAssertEqual(update([story(1, 110), story(2, 101, false), story(3, 100), story(4, 99)]), [second.peer.id])
        XCTAssertEqual(update([story(2, 101), story(3, 100)]), [])
        XCTAssertEqual(update([story(3, 102), story(2, 103)]), [second.peer.id, first.peer.id])
        XCTAssertEqual(update([]), []); XCTAssertEqual(update([first]), [first.peer.id])
        XCTAssertEqual(update([story(2, 102), story(2, 101)]), [first.peer.id, first.peer.id])
        XCTAssertEqual(update([story(2, 102)]), [first.peer.id])
        let batch = (4...23).map { story(Int64($0), 101) }
        XCTAssertEqual(update(batch), batch.map(\.peer.id)); XCTAssertEqual(update(Array(batch.reversed())), [])
        XCTAssertEqual(update(batch + [story(2, 103)]), [first.peer.id]); XCTAssertEqual(update(batch + [story(2, 103)]), [])
        XCTAssertEqual(update(batch + [story(2, 104)]), [first.peer.id])

        XCTAssertNil(storyNotificationPresentation(peerSettings: .default, globalSettings: .default, isTopPeer: false))
        let top = try XCTUnwrap(storyNotificationPresentation(peerSettings: .default, globalSettings: .default, isTopPeer: true))
        XCTAssertTrue(!top.hideSender && top.sound == .default)
        let mutedGlobal = PeerStoryNotificationSettings(mute: .muted, hideSender: .hide, sound: defaultCloudPeerNotificationSound)
        XCTAssertNil(storyNotificationPresentation(peerSettings: .default, globalSettings: mutedGlobal, isTopPeer: true))
        let inh = try XCTUnwrap(storyNotificationPresentation(peerSettings: .init(mute: .unmuted, hideSender: .default, sound: .default), globalSettings: mutedGlobal, isTopPeer: false))
        XCTAssertTrue(inh.hideSender && inh.sound == .default)
        let ovr = try XCTUnwrap(storyNotificationPresentation(peerSettings: .init(mute: .unmuted, hideSender: .show, sound: .none), globalSettings: mutedGlobal, isTopPeer: false))
        XCTAssertTrue(!ovr.hideSender && ovr.sound == .none)
        let enabledGlobal = PeerStoryNotificationSettings(mute: .unmuted, hideSender: .show, sound: .default)
        XCTAssertNil(storyNotificationPresentation(peerSettings: .init(mute: .muted, hideSender: .default, sound: .default), globalSettings: enabledGlobal, isTopPeer: true))
        XCTAssertNotNil(storyNotificationPresentation(peerSettings: .default, globalSettings: enabledGlobal, isTopPeer: false))
    }

    func testSubtitlesSubscriptionsKeysHistoryAndUserInfo() {
        let fields = ["", "sender", "🧑🏽‍💻", "e\u{301}", "\r", "\n", "\r\n", "\u{301}"]
        for a in fields {
            for b in fields {
                for c in fields {
                    let input = a + b + c, parts = input.components(separatedBy: "\r"), res = splitMessageNotificationText(input)
                    XCTAssertTrue(res.subtitle == (parts.count > 1 ? parts[0] : nil) && res.text == (parts.count > 1 ? parts[1] : input), input.debugDescription)
                }
            }
        }
        let unsplit = splitMessageNotificationText("body"), split = splitMessageNotificationText("sender\rbody\rrest")
        XCTAssertTrue(unsplit.text == "body" && unsplit.subtitle == nil && split.text == "body" && split.subtitle == "sender")

        let a = AccountRecordId(rawValue: 1), b = AccountRecordId(rawValue: 2), c = AccountRecordId(rawValue: 3)
        let first = NSObject(), second = NSObject(), third = NSObject(), repl = NSObject()
        var starts: [Bool] = [], messages = 0, stories = 0
        func start(_ account: NSObject, primary: Bool) -> (Disposable, Disposable) { starts.append(primary); return (ActionDisposable { messages += 1 }, ActionDisposable { stories += 1 }) }
        do {
            let l = NotificationSubscriptions<NSObject>()
            l.update([(a, first), (b, second)], primary: a, start: start); l.update([(b, second), (a, first)], primary: a, start: start)
            XCTAssertTrue(starts == [true, false] && messages == 0 && stories == 0)
            l.update([(a, first), (b, second), (c, third)], primary: b, start: start)
            XCTAssertTrue(starts == [true, false, false, true, false] && messages == 2 && stories == 2)
            l.update([(a, repl), (b, second)], primary: b, start: start)
            XCTAssertTrue(starts == [true, false, false, true, false, false] && messages == 4 && stories == 4)
            l.update([(a, repl)], primary: nil, start: start)
            XCTAssertTrue(starts.count == 6 && messages == 5 && stories == 5)
            withExtendedLifetime(l) {}
        }
        XCTAssertTrue(messages == 6 && stories == 6)
        var stops = 0; var single: NotificationSubscriptions<NSObject>? = NotificationSubscriptions()
        single?.update([(a, NSObject())], primary: a) { _, _ in (ActionDisposable { stops += 1 }, ActionDisposable { stops += 1 }) }
        XCTAssertEqual(stops, 0); single = nil; XCTAssertEqual(stops, 2)

        let user = testPeerId(Namespaces.Peer.CloudUser, 99), channel = testPeerId(Namespaces.Peer.CloudChannel, 99)
        let ids = [MessageId(peerId: user, namespace: Namespaces.Message.Cloud, id: 7), MessageId(peerId: channel, namespace: Namespaces.Message.Cloud, id: 7),
                   MessageId(peerId: user, namespace: Namespaces.Message.Local, id: 7), MessageId(peerId: user, namespace: Namespaces.Message.Cloud, id: 8)]
        var kh = NotificationHistory()
        let keys: [String] = ids.map(NotificationKey.message) + ids.map { NotificationKey.reaction($0, author: user, value: .stars, timestamp: 17) } + [
            NotificationKey.reaction(ids[0], author: user, value: .stars, timestamp: 18), NotificationKey.reaction(ids[0], author: channel, value: .stars, timestamp: 17),
            NotificationKey.reaction(ids[0], author: user, value: .builtin("stars"), timestamp: 17), NotificationKey.reaction(ids[0], author: user, value: .builtin("7"), timestamp: 17), NotificationKey.reaction(ids[0], author: user, value: .custom(7), timestamp: 17),
        ]
        for key in keys { XCTAssertFalse(kh.contains(key)); kh.record(key); XCTAssertTrue(kh.contains(key)) }
        let delivered = [a, b].flatMap { acc in ids.map { NotificationKey.deliveredMessage($0, accountId: acc) } + [NotificationKey.deliveredStory(user, accountId: acc), NotificationKey.deliveredStory(channel, accountId: acc)] }
        XCTAssertTrue(Set(delivered).count == delivered.count && NotificationKey.deliveredMessage(ids[0], accountId: a) == delivered[0])

        var evict = NotificationHistory()
        for i in 0..<1000 { evict.record("message_\(i)") }
        evict.record("message_0"); evict.record("reaction_0")
        XCTAssertTrue(!evict.contains("message_0") && evict.contains("message_1") && evict.contains("reaction_0"))

        var wrap = NotificationHistory()
        for i in 0..<3500 {
            wrap.record("message_\(i)")
            if i >= 1000 { let oldest = "message_\(i - 999)"; XCTAssertTrue(!wrap.contains("message_\(i - 1000)") && wrap.contains(oldest)); wrap.record(oldest) }
        }
        var copy = wrap; wrap.record("message_0"); copy.record("reaction_1")
        XCTAssertTrue(wrap.contains("message_0") && !copy.contains("message_0") && !wrap.contains("reaction_1") && copy.contains("reaction_1") && !wrap.contains("message_2500") && !copy.contains("message_2500") && wrap.contains("message_2501"))

        let bigPeer = testPeerId(Namespaces.Peer.CloudChannel, 5_000_000_000)
        let reply = MessageId(peerId: bigPeer, namespace: Namespaces.Message.Cloud, id: 27), source = MessageId(peerId: bigPeer, namespace: Namespaces.Message.Cloud, id: 28)
        var userInfo: [String: Any] = [:]
        setNotificationMessageId(reply, for: "reply", in: &userInfo); setNotificationMessageId(source, for: "source", in: &userInfo)
        XCTAssertTrue(userInfo["reply.peer.id"] as? Int64 == 5_000_000_000 && userInfo["source.message.id"] as? Int32 == 28 && getNotificationMessageId(userInfo: userInfo, for: "reply") == reply && getNotificationMessageId(userInfo: userInfo, for: "source") == source && getNotificationMessageId(userInfo: userInfo, for: "thread") == nil)
        userInfo.removeValue(forKey: "reply.peer.namespace"); XCTAssertNil(getNotificationMessageId(userInfo: userInfo, for: "reply"))

        let storyPeer = testPeerId(Namespaces.Peer.CloudUser, 3), replyPeer = testPeerId(Namespaces.Peer.CloudChannel, 4)
        var peerInfo: [String: Any] = ["story.peer.id": storyPeer.id._internalGetInt64Value(), "story.peer.namespace": storyPeer.namespace._internalGetInt32Value()]
        XCTAssertEqual(notificationPeerId(peerInfo), storyPeer)
        setNotificationMessageId(MessageId(peerId: replyPeer, namespace: Namespaces.Message.Cloud, id: 5), for: "reply", in: &peerInfo)
        XCTAssertEqual(notificationPeerId(peerInfo), replyPeer)

        let owner = AccountRecordId(rawValue: 1), other = AccountRecordId(rawValue: 2)
        XCTAssertFalse(notificationBelongs(peerInfo, to: [replyPeer], accountId: owner))
        peerInfo["accountId"] = owner.int64
        XCTAssertTrue(notificationBelongs(peerInfo, to: [replyPeer], accountId: owner))
        XCTAssertFalse(notificationBelongs(peerInfo, to: [replyPeer], accountId: other))
        XCTAssertFalse(notificationBelongs(peerInfo, to: [storyPeer], accountId: owner))
    }

    func testReplyKeepsBotTopicAndLetsCoreDeriveGroupTopic() {
        let bot = testUser(1, botFlags: [.hasForum]), user = testUser(2), group = testChannel(3, broadcast: false, flags: [.isForum])
        func id(_ peer: Peer, _ id: Int32) -> MessageId { MessageId(peerId: peer.id, namespace: Namespaces.Message.Cloud, id: id) }

        let topic = notificationReplyDestination(for: id(bot, 27), peer: bot, threadId: 5)
        XCTAssertEqual(topic.threadId, 5); XCTAssertEqual(topic.replyTo?.messageId, id(bot, 5))

        for (peer, threadId) in [(bot, nil), (user, nil), (user, user.id.toInt64())] as [(TelegramUser, Int64?)] {
            let plain = notificationReplyDestination(for: id(peer, 27), peer: peer, threadId: threadId)
            XCTAssertNil(plain.threadId); XCTAssertNil(plain.replyTo)
        }

        let forum = notificationReplyDestination(for: id(group, 27), peer: group, threadId: 5)
        XCTAssertNil(forum.threadId); XCTAssertEqual(forum.replyTo?.messageId, id(group, 27))
    }
}
