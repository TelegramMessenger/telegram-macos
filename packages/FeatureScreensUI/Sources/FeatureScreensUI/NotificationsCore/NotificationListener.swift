import Emoji
import Foundation
import LoomCore
import FoundationUtils
import PlatformMac
import HiddenChats
import InAppSettings
import ChatModeTypes
import Postbox
import SwiftSignalKit
import TelegramCore
import TelegramTheme
import TelegramUtils

func startNotificationBatches<Message, Reaction>(messages: Signal<[Message], NoError>, reactions: Signal<[Reaction], NoError>,
                                                  start: (Signal<([Message], [Reaction]), NoError>) -> Disposable) -> Disposable {
    let subscriptions = DisposableSet()
    subscriptions.add(start(messages |> map { ($0, []) }))
    subscriptions.add(start(reactions |> map { ([], $0) }))
    return subscriptions
}

func deliverNotificationBatches<Batch>(screenLocked: Signal<Bool, NoError>) -> (Signal<(Batch, Bool), NoError>) -> Signal<(Batch, Bool), NoError> {
    { batches in
        batches |> deliverOnMainQueue |> mapToQueue { batch, wasLocked -> Signal<(Batch, Bool), NoError> in
            if wasLocked { return .single((batch, true)) }
            return screenLocked |> take(1) |> deliverOnMainQueue |> map { (batch, $0) }
        }
    }
}

func shouldPrepareNotifications(primary: Bool, notifyAllAccounts: Bool, enabled: Bool, muteUntil: Int32,
                                now: @autoclosure () -> Int32 = Int32(Date().timeIntervalSince1970)) -> Bool {
    enabled && (primary || notifyAllAccounts) && muteUntil < now()
}

func notificationPhotos<Key, Photo>(screenLocked: Signal<Bool, NoError>,
                                    load: @escaping () -> [(Key, Signal<Photo, NoError>)]) -> Signal<([(Key, Photo)], Bool), NoError> {
    screenLocked |> distinctUntilChanged |> mapToSignal { locked -> Signal<([(Key, Photo)], Bool), NoError> in
        guard !locked else { return .single(([], true)) }
        let photos = load()
        if photos.isEmpty { return .single(([], false)) }
        if photos.count == 1 {
            let (key, photo) = photos[0]
            return photo |> map { ([(key, $0)], false) }
        }
        return combineLatest(photos.map { $0.1 }) |> map { values in (values.indices.map { (photos[$0].0, values[$0]) }, false) }
    } |> take(1)
}

func notificationPhotosByKey<Key: Hashable, Photo>(_ photos: [(Key, Photo?)]) -> [Key: Photo] {
    photos.reduce(into: [:]) { result, photo in
        if let image = photo.1 { result[photo.0] = image }
    }
}

func notificationResources<Resource>(_ resources: Signal<Resource, NoError>, lockedValue: Resource,
                                     initiallyLocked: Bool, screenLocked: Signal<Bool, NoError>) -> Signal<(Resource, Bool), NoError> {
    guard !initiallyLocked else { return .single((lockedValue, true)) }
    return screenLocked |> distinctUntilChanged |> mapToSignal { locked -> Signal<(Resource, Bool), NoError> in
        guard !locked else { return .single((lockedValue, true)) }
        return resources |> map { ($0, false) }
    } |> take(1)
}

func storyNotificationResources<Photo, Path>(photos: Signal<[Photo], NoError>, paths: Signal<[Path], NoError>,
                                              initiallyLocked: Bool, screenLocked: Signal<Bool, NoError>) -> Signal<([Photo], [Path], Bool), NoError> {
    notificationResources(combineLatest(photos, paths), lockedValue: ([], []), initiallyLocked: initiallyLocked, screenLocked: screenLocked)
    |> map { resources, locked in (resources.0, resources.1, locked) }
}

final class NotificationSubscriptions<Instance: AnyObject> {
    private typealias Entry = (account: Instance, primary: Bool, listeners: Disposable)

    private var active: [AccountRecordId: Entry] = [:]

    func update(_ accounts: [(AccountRecordId, Instance)], primary: AccountRecordId?, start: (Instance, Bool) -> (Disposable, Disposable)) {
        for id in active.keys where !accounts.contains(where: { $0.0 == id }) {
            active.removeValue(forKey: id)?.listeners.dispose()
        }
        for (id, account) in accounts {
            let isPrimary = id == primary
            if let entry = active[id], entry.account === account, entry.primary == isPrimary { continue }
            active.removeValue(forKey: id)?.listeners.dispose()
            let (observer, listeners) = start(account, isPrimary)
            active[id] = (account, isPrimary, ActionDisposable { observer.dispose(); listeners.dispose() })
        }
    }

    deinit {
        for entry in active.values { entry.listeners.dispose() }
    }
}

final class StoryNotificationHistory {
    private let knownTimestamps = Atomic<[(PeerId, Int32)]?>(value: nil)

    func update(_ items: [EngineStorySubscriptions.Item], accountId: PeerId, minTimestamp: Int32) -> [EnginePeer]? {
        guard !items.isEmpty else { return knownTimestamps.swap([]) == nil ? nil : [] }
        let current = items.map { ($0.peer.id, $0.lastTimestamp) }
        guard let previous = knownTimestamps.swap(current) else { return nil }
        lazy var timestamps = Dictionary(previous, uniquingKeysWith: { _, last in last })
        var lookups = 0, newPeers: [EnginePeer] = []
        for (index, item) in items.enumerated() where item.hasUnseen && item.lastTimestamp >= minTimestamp {
            let id = current[index].0
            guard id != accountId else { continue }
            lookups += 1
            let last = lookups <= 4 ? previous.last(where: { $0.0 == id })?.1 : timestamps[id]
            if item.lastTimestamp > (last ?? 0) { newPeers.append(item.peer) }
        }
        return newPeers
    }
}

public final class NotificationListener {
    private let accountManager: AccountManager<TelegramAccountManagerTypes>, screenLocked: Signal<Bool, NoError>
    private let hooks: NotificationListenerHooks
    private let subscriptions = NotificationSubscriptions<Account>()
    public private(set) var activeAccounts: (primary: Account?, accounts: [(AccountRecordId, Account)]) = (primary: nil, accounts: [])
    public var showNotificationsOutOfFocus = true
    public init(accountManager: AccountManager<TelegramAccountManagerTypes>, screenLocked: Signal<Bool, NoError>) {
        (self.accountManager, self.screenLocked) = (accountManager, screenLocked)
        self.hooks = NotificationListenerHooks.shared
    }

    public func updateAccounts(_ accounts: (primary: Account?, accounts: [(AccountRecordId, Account)])) {
        subscriptions.update(accounts.accounts, primary: accounts.primary?.id) { account, primary in
            let listeners = MetaDisposable()
            let restricted = TelegramEngine(account: account).accountData.simBindState() |> map { $0?.restricted == true } |> distinctUntilChanged
            let observer = (restricted |> deliverOnMainQueue).start(next: { [weak self] blocked in
                guard let self, !blocked else { listeners.set(nil); return }
                let pair = DisposableSet()
                pair.add(self.startNotifyListener(with: account, primary: primary))
                pair.add(self.startStoryNotifyListener(with: account, primary: primary))
                listeners.set(pair)
            })
            return (observer, listeners)
        }
        self.activeAccounts = accounts
    }

    enum Source {
        case messages([Message], PeerGroupId, MessageHistoryThreadData?)
        case reaction(Message, Peer, MessageReaction.Reaction, Int32, TelegramMediaFile?, MessageHistoryThreadData?)
        var messages:[Message] {
            switch self {
            case let .messages(messages, _, _): return messages
            case let .reaction(message, _, _, _, _, _): return [message]
            }
        }
        var threadData: MessageHistoryThreadData? {
            switch self {
            case let .messages(_, _, threadData): return threadData
            case let .reaction(_, _, _, _, _, threadData): return threadData
            }
        }
        var groupId: PeerGroupId? {
            switch self {
            case let .messages(_, groupId, _): return groupId
            case .reaction: return nil
            }
        }
        func sender(of message: Message) -> Peer? {
            switch self {
            case let .reaction(_, peer, _, _, _, _): return peer
            case .messages: return message.author
            }
        }
        func shouldNotify(_ message: Message, accountPeerId: PeerId) -> Bool {
            return sender(of: message)?.id != accountPeerId || isScheduledDelivery(message)
        }
        func isScheduledDelivery(_ message: Message) -> Bool {
            guard case .messages = self else { return false }
            return message.wasScheduled
        }
        func key(for message: Message) -> String {
            switch self {
            case let .reaction(_, peer, value, timestamp, _, _):
                return NotificationKey.reaction(message.id, author: peer.id, value: value, timestamp: timestamp)
            case .messages: return NotificationKey.message(message.id)
            }
        }
    }

    private func startNotifyListener(with account: Account, primary: Bool) -> Disposable {
        let screenLocked = self.screenLocked, accountManager = self.accountManager
        var alreadyNotified = NotificationHistory()
        let engine = TelegramEngine(account: account)
        struct ReactionTuple {
            var reactionAuthor: Peer, reaction: MessageReaction.Reaction, message: Message, timestamp: Int32
            var file: TelegramMediaFile?, threadData: MessageHistoryThreadData?
        }
        let reactions: Signal<[ReactionTuple], NoError> = account.stateManager.reactionNotifications |> filter { !$0.isEmpty } |> mapToSignal { reactions in
            var fileIds: Set<Int64> = []
            for reaction in reactions {
                if case let .custom(fileId) = reaction.reaction { fileIds.insert(fileId) }
            }
            return engine.stickers.resolveInlineStickers(fileIds: Array(fileIds)) |> mapToSignal { files in
                return engine.account.postbox.transaction { transaction in
                    let reactionSettings = transaction.getPreferencesEntry(key: PreferencesKeys.globalNotifications)?.get(GlobalNotificationSettings.self)?.effective.reactionSettings ?? PeerReactionNotificationSettings.default
                    var reactions:[ReactionTuple] = reactions.map { .init(reactionAuthor: $0, reaction: $1, message: $2, timestamp: $3) }.filter { reaction in
                        switch reactionSettings.messages {
                        case .nobody: return false
                        case .contacts: if !transaction.isPeerContact(peerId: reaction.reactionAuthor.id) { return false }
                        case .everyone: break
                        }
                        if let notifications = transaction.getPeerNotificationSettings(id: reaction.message.id.peerId) as? TelegramPeerNotificationSettings, notifications.isMuted {
                            return false
                        }
                        return true
                    }
                    for (i, reaction) in reactions.enumerated() {
                        if case let .custom(fileId) = reaction.reaction { reactions[i].file = files[fileId] }
                        let message = reaction.message
                        for case let reply as ReplyMessageAttribute in message.attributes {
                            guard let threadId = reply.threadMessageId else { continue }
                            reactions[i].threadData = transaction.getMessageHistoryThreadInfo(peerId: message.id.peerId, threadId: Int64(threadId.id))?.data.get(MessageHistoryThreadData.self)
                        }
                    }
                    return reactions
                }
            }
        }
        let notificationMessages: Signal<[([Message], PeerGroupId, Bool, MessageHistoryThreadData?)], NoError> = account.stateManager.notificationMessages |> filter { !$0.isEmpty }

        return startNotificationBatches(messages: notificationMessages, reactions: reactions) { batches in
            return (batches |> mapToSignal { messages, reactions -> Signal<([Source], InAppNotificationSettings), NoError> in
                return combineLatest(appNotificationSettings(accountManager: accountManager) |> take(1), HiddenChatsContext.context(for: account).currentWhenLoaded) |> mapToSignal { inAppSettings, hiddenChats -> Signal<([Source], InAppNotificationSettings), NoError> in
                    if shouldPrepareNotifications(primary: primary, notifyAllAccounts: inAppSettings.notifyAllAccounts,
                                                  enabled: inAppSettings.enabled, muteUntil: inAppSettings.muteUntil) {
                        let msgs:[Source] = messages.filter
                        { $0.2 || ($0.0.isEmpty || $0.0[0].wasScheduled) }.filter {
                            $0.0.first.map { hiddenChats.allowsActivity(from: $0) } ?? true
                        }.map { return .messages($0.0, $0.1, $0.3) }
                        let rctns:[Source] = reactions.filter { hiddenChats.allowsActivity(from: $0.message) }.map {
                            .reaction($0.message, $0.reactionAuthor, $0.reaction, $0.timestamp, $0.file, $0.threadData)
                        }
                        return .single((msgs + rctns, inAppSettings))
                    } else { return .complete() }
                }
            } |> mapToSignal { sources, inAppSettings -> Signal<([Source], [MessageId: LoomPixelImage], InAppNotificationSettings, Bool), NoError> in
                return notificationPhotos(screenLocked: screenLocked) {
                    var photos: [(MessageId, Signal<LoomPixelImage?, NoError>)] = []
                    for source in sources {
                        for message in source.messages {
                            var peer = source.sender(of: message)
                            if let mainPeer = coreMessageMainPeer(message) {
                                if mainPeer is TelegramChannel || mainPeer is TelegramGroup || source.isScheduledDelivery(message) { peer = mainPeer }
                            }
                            if message.id.peerId == repliesPeerId { peer = message.chatPeer(account.peerId) }
                            if let peer {
                                let photo: PeerPhoto
                                if let threadData = source.threadData { photo = .topic(threadData.info, message.threadId == 1) } else {
                                    photo = .peer(peer, peer.smallProfileImage, peer.namePeerColor, peerDisplayLetters(peer), message, nil)
                                }
                                photos.append((message.id, peerAvatarImage(account: account, photo: photo, genCap: false) |> map { $0.0 }))
                            }
                        }
                    }
                    return photos
                } |> map { photos, isLocked in (sources, notificationPhotosByKey(photos), inAppSettings, isLocked) }
            }
            |> mapToSignal { sources, images, inAppSettings, screenIsLocked -> Signal<(([Source], [MessageId: LoomPixelImage], InAppNotificationSettings, Peer, [String: NotificationPresentation], [(PeerMessageSound, String?)]), Bool), NoError> in
                if sources.isEmpty { return .complete() }
                return account.postbox.loadedPeerWithId(account.peerId) |> mapToSignal { accountPeer in
                    return account.postbox.transaction { transaction -> [String: NotificationPresentation] in
                        let globalSettings = transaction.getPreferencesEntry(key: PreferencesKeys.globalNotifications)?.get(GlobalNotificationSettings.self)?.effective ?? GlobalNotificationSettingsSet.defaultSettings
                        var result: [String: NotificationPresentation] = [:]
                        for source in sources {
                            for message in source.messages {
                                let peerSettings = transaction.getPeerNotificationSettings(id: message.id.peerId) as? TelegramPeerNotificationSettings
                                let presentation: NotificationPresentation
                                switch source {
                                case .reaction: presentation = reactionNotificationPresentation(settings: globalSettings.reactionSettings)
                                case .messages:
                                    presentation = messageNotificationPresentation(
                                        peer: message.peers[message.id.peerId], globalSettings: globalSettings, peerSettings: peerSettings
                                    )
                                }
                                result[source.key(for: message)] = presentation
                            }
                        }
                        return result
                    } |> mapToSignal { presentations in
                        let paths = notificationSoundPaths(presentations.values.lazy.map(\.sound), screenLocked: screenIsLocked,
                                                           deviceTone: inAppSettings.tone, story: false) { sound in
                            getNotificationToneFile(account: account, sound: sound)
                        }
                        return notificationResources(paths, lockedValue: [], initiallyLocked: screenIsLocked, screenLocked: screenLocked)
                        |> map { paths, locked in return ((sources, images, inAppSettings, accountPeer, presentations, paths), locked) }
                    }
                }
            } |> deliverNotificationBatches(screenLocked: screenLocked)).start(next: { [weak self] batch, screenIsLocked in
                guard let self else { return }
                let (sources, images, inAppSettings, accountPeer, presentations, soundPaths) = batch
                for source in sources {
                    for message in source.messages {
                        let key = source.key(for: message)
                        if alreadyNotified.contains(key) { continue }
                        if message.isImported { continue }
                        let presentation = presentations[key] ?? NotificationPresentation(muted: false, sound: .default, showPreview: true, hideSender: false)
                        if presentation.muted { if message.consumableMention == nil { continue } }
                        if let thread = source.threadData, thread.notificationSettings.isMuted { if message.consumableMention == nil { continue } }
                        if source.shouldNotify(message, accountPeerId: account.peerId) {
                            if !self.shouldPresent(accountId: account.id, wasScheduled: source.isScheduledDelivery(message)) {
                                alreadyNotified.record(key)
                                continue
                            }
                            var title:String = message.author?.displayTitle ?? ""
                            var hasReplyButton:Bool = !screenIsLocked
                            if let peer = message.peers[message.id.peerId] {
                                if peer.isSupergroup || peer.isGroup {
                                    title = peer.displayTitle
                                    hasReplyButton = peer.canSendMessage(false, threadData: source.threadData)
                                } else if message.id.peerId == repliesPeerId {
                                    if let peerId = message.sourceReference?.messageId.peerId, let sourcePeer = message.peers[peerId] {
                                        hasReplyButton = sourcePeer.canSendMessage(true, threadData: source.threadData)
                                    }
                                } else if peer.isChannel { hasReplyButton = false }
                            }
                            if source.isScheduledDelivery(message) || screenIsLocked { hasReplyButton = false }

                            if screenIsLocked { title = appName }
                            let kind: NotificationPresentation.Preview
                            switch source {
                            case .reaction:
                                title = message.peers[message.id.peerId]?.displayTitle ?? ""
                                kind = .reaction
                            case .messages: kind = .message(secret: message.peers[message.id.peerId] is TelegramSecretChat)
                            }
                            if source.isScheduledDelivery(message) { if message.id.peerId == account.peerId { title = L.notification.reminder } else { title = "📆 \(title)" } }
                            if case .reaction = kind { title = presentation.reactionTitle(title, screenLocked: screenIsLocked) }
                            let (text, subText) = presentation.preview(kind, displayPreviews: inAppSettings.displayPreviews, screenLocked: screenIsLocked) {
                                var text: String, subText: String?
                                switch source {
                                case let .reaction(message, peer, value, _, file, _):
                                    let reactionText: String
                                    switch value {
                                    case let .builtin(emoji): reactionText = emoji.normalizedEmoji
                                    case let .custom(fileId):
                                        let mediaId = MediaId(namespace: Namespaces.Media.CloudFile, id: fileId)
                                        let file = file ?? message.associatedMedia[mediaId] as? TelegramMediaFile
                                        reactionText = (file?.customEmojiText ?? file?.stickerText ?? "").normalizedEmoji
                                    case .stars: reactionText = "⭐️"
                                    }
                                    let msg = pullText(from: message).string as String
                                    if message.id.peerId.namespace == Namespaces.Peer.CloudUser { text = L.notification.contactReacted(reactionText.fixed, msg) } else {
                                        text = L.notification.groupReacted(peer.displayTitle, reactionText.fixed, msg)
                                    }
                                case .messages:
                                    let preview = chatListPreviewText(account: account, for: message, applyUserName: true, notifications: true).text
                                    (text, subText) = splitMessageNotificationText(preview)
                                }
                                if source.isScheduledDelivery(message) { subText = nil }
                                if message.id.peerId == repliesPeerId { subText = message.chatPeer(account.peerId)?.displayTitle }
                                if let threadData = source.threadData, let txt = subText { subText = "\(txt) → \(threadData.info.title)" }
                                return (text, subText)
                            }
                            var notification = PlatformNotificationRequest(identifier: NotificationKey.deliveredMessage(message.id, accountId: account.id), title: "", body: "")

                            let soundPath = soundPaths.first(where: { $0.0 == presentation.sound })?.1
                            if #available(macOS 10.14, *) {
                                switch inAppSettings.tone {
                                case .none: notification.soundName = nil
                                default: notification.soundName = soundPath
                                }
                            } else {
                                switch inAppSettings.tone {
                                case .none: notification.soundName = nil
                                default: break
                                }
                            }
                            if case .messages = source, message.muted {
                                notification.soundName = nil
                                title += " 🔕"
                            }
                            if screenIsLocked { notification.soundName = nil }

                            if self.activeAccounts.accounts.count > 1 && !screenIsLocked { title += " → \(accountPeer.addressName ?? accountPeer.displayTitle)" }
                            notification.title = title
                            notification.body = text as String
                            notification.subtitle = subText
                            notification.image = presentation.photo(images[message.id], screenLocked: screenIsLocked).map { PlatformImage($0) }
                            notification.categoryIdentifier = hasReplyButton ? "reply" : nil
                            notification.hasActionButton = !source.isScheduledDelivery(message)
                            notification.dismissButtonTitle = L.notification.markAsRead
                            var dict: [String : Any] = [:]

                            if source.isScheduledDelivery(message) { dict["wasScheduled"] = true }
                            if let sourceReference = message.sourceReference, message.id.peerId == repliesPeerId {
                                setNotificationMessageId(sourceReference.messageId, for: "source", in: &dict)
                            }
                            if message.sourceReference != nil || source.threadData != nil { dict["is_thread"] = true }
                            if let threadId = message.replyAttribute?.threadMessageId {
                                setNotificationMessageId(threadId, for: "thread", in: &dict)
                            } else if message.threadId == 1 {
                                dict["thread.message.id"] = 1
                                dict["thread.message.namespace"] = message.id.namespace
                                dict["thread.peer.id"] = message.id.peerId.id._internalGetInt64Value()
                                dict["thread.peer.namespace"] = message.id.peerId.namespace._internalGetInt32Value()
                            }
                            if let threadData = source.threadData, let data = CodableEntry(threadData)?.data { dict["thread_data"] = data }
                            setNotificationMessageId(message.id, for: "reply", in: &dict)

                            if let groupId = source.groupId { dict["groupId"] = groupId.rawValue }
                            dict["accountId"] = account.id.int64
                            dict["timestamp"] = Int32(Date().timeIntervalSince1970)
                            alreadyNotified.record(key)

                            notification.userInfo = dict
                            self.deliver(notification)
                        }
                    }
                }
            })
        }
    }

    private func deliver(_ notification: PlatformNotificationRequest) {
        var notification = notification
        let userInfo = notification.userInfo
        if let peerId = notificationPeerId(userInfo), let rawAccountId = userInfo["accountId"] as? Int64 {
            let accountId = AccountRecordId(rawValue: rawAccountId)
            if let hidden = HiddenChatsContext.all().first(where: { $0.accountId == accountId }) {
                let visibility = hidden.current
                if !visibility.allowsActivity(from: peerId) { return }
                if visibility.hiddenPeerIds.contains(peerId) {
                    notification.title = appName
                    notification.subtitle = nil
                    notification.body = L.notification.lockedPreview
                    (notification.image, notification.categoryIdentifier) = (nil, nil)
                }
            }
        }
        hooks.deliver(notification)
    }

    struct StoryNotification { let peer: EnginePeer, hideSender: Bool, sound: PeerMessageSound }
    static func storyPhotos(_ notifications: [StoryNotification], screenLocked: Bool,
                            load: (Peer) -> Signal<(PeerId, LoomPixelImage?), NoError>) -> Signal<[(PeerId, LoomPixelImage?)], NoError> {
        guard !screenLocked else { return .single([]) }
        var photos: [Signal<(PeerId, LoomPixelImage?), NoError>] = []
        for notification in notifications where !notification.hideSender {
            if photos.isEmpty { photos.reserveCapacity(notifications.count) }
            photos.append(load(notification.peer._asPeer()))
        }
        if photos.count == 1 { return photos[0] |> map { [$0] } }
        return combineLatest(photos)
    }

    private func startStoryNotifyListener(with account: Account, primary: Bool) -> Disposable {
        let engine = TelegramEngine(account: account)
        let screenLocked = self.screenLocked, accountManager = self.accountManager
        let history = StoryNotificationHistory()
        let newStoryPeers: Signal<[EnginePeer], NoError> = engine.messages.storySubscriptions(isHidden: false) |> map { subscriptions -> [EnginePeer] in
            let minTimestamp = Int32(Date().timeIntervalSince1970) - 60
            guard let peers = history.update(subscriptions.items, accountId: account.peerId, minTimestamp: minTimestamp) else { return [] }
            let context = HiddenChatsContext.context(for: account)
            guard !peers.isEmpty else { return [] }
            let visibility = context.current
            return peers.filter { visibility.allowsActivity(from: $0.id) }
        } |> filter { !$0.isEmpty }
        let topPeerIds: Signal<Set<PeerId>, NoError> = engine.peers.recentPeers() |> take(1) |> map { recentPeers in
            guard case let .peers(peers) = recentPeers else { return Set() }
            return Set(peers.prefix(5).map { $0.id })
        }
        let signal = newStoryPeers |> mapToQueue { peers -> Signal<(([StoryNotification], InAppNotificationSettings, Peer, [PeerId: LoomPixelImage], [(PeerMessageSound, String?)]), Bool), NoError> in
            return combineLatest(appNotificationSettings(accountManager: accountManager) |> take(1), topPeerIds, screenLocked |> take(1), account.postbox.loadedPeerWithId(account.peerId) |> take(1)) |> mapToSignal { inAppSettings, topPeerIds, isLocked, accountPeer in
                guard shouldPrepareNotifications(primary: primary, notifyAllAccounts: inAppSettings.notifyAllAccounts,
                                                 enabled: inAppSettings.enabled, muteUntil: inAppSettings.muteUntil) else { return .complete() }
                return account.postbox.transaction { transaction -> [StoryNotification] in
                    let globalSettings = transaction.getPreferencesEntry(key: PreferencesKeys.globalNotifications)?.get(GlobalNotificationSettings.self)?.effective ?? GlobalNotificationSettingsSet.defaultSettings
                    let globalStorySettings = globalSettings.privateChats.storySettings
                    var result: [StoryNotification] = []
                    for peer in peers {
                        let storySettings = (transaction.getPeerNotificationSettings(id: peer.id) as? TelegramPeerNotificationSettings)?.storySettings ?? PeerStoryNotificationSettings.default
                        if let presentation = storyNotificationPresentation(peerSettings: storySettings, globalSettings: globalStorySettings, isTopPeer: topPeerIds.contains(peer.id)) {
                            result.append(StoryNotification(peer: peer, hideSender: presentation.hideSender, sound: presentation.sound))
                        }
                    }
                    return result
                } |> mapToSignal { notifications -> Signal<(([StoryNotification], InAppNotificationSettings, Peer, [PeerId: LoomPixelImage], [(PeerMessageSound, String?)]), Bool), NoError> in
                    if notifications.isEmpty { return .complete() }
                    let photos = NotificationListener.storyPhotos(notifications, screenLocked: isLocked) { peer in
                        return peerAvatarImage(account: account, photo: .peer(peer, peer.smallProfileImage, peer.namePeerColor, peerDisplayLetters(peer), nil, nil), genCap: false) |> take(1) |> map { (peer.id, $0.0) }
                    }
                    let paths = notificationSoundPaths(notifications.lazy.map(\.sound), screenLocked: isLocked,
                                                       deviceTone: inAppSettings.tone, story: true) { sound in getNotificationToneFile(account: account, sound: sound) }
                    return storyNotificationResources(photos: photos, paths: paths, initiallyLocked: isLocked, screenLocked: screenLocked)
                    |> map { photos, paths, locked in ((notifications, inAppSettings, accountPeer, notificationPhotosByKey(photos), paths), locked) }
                }
            }
        }
        return (signal |> deliverNotificationBatches(screenLocked: screenLocked)).start(next: { [weak self] batch, screenIsLocked in
            let (notifications, inAppSettings, accountPeer, images, soundPaths) = batch
            guard let self else { return }
            if !self.shouldPresent(accountId: account.id, wasScheduled: false) { return }
            for story in notifications {
                let hidden = story.hideSender || screenIsLocked
                var title = hidden ? appName : story.peer._asPeer().displayTitle
                if self.activeAccounts.accounts.count > 1 && !screenIsLocked { title += " → \(accountPeer.addressName ?? accountPeer.displayTitle)" }
                var notification = PlatformNotificationRequest(identifier: NotificationKey.deliveredStory(story.peer.id, accountId: account.id), title: title,
                                                               body: hidden ? L.notification.storyHidden : L.notification.storyPosted,
                                                               image: hidden ? nil : images[story.peer.id].map { PlatformImage($0) }, hasActionButton: false)
                if #available(macOS 10.14, *), !screenIsLocked {
                    switch inAppSettings.tone {
                    case .none: notification.soundName = nil
                    default: notification.soundName = soundPaths.first(where: { $0.0 == story.sound })?.1
                    }
                }
                notification.userInfo = [
                    "story.peer.id": story.peer.id.id._internalGetInt64Value(),
                    "story.peer.namespace": story.peer.id.namespace._internalGetInt32Value(), "accountId": account.id.int64,
                    "timestamp": Int32(Date().timeIntervalSince1970)
                ]
                self.deliver(notification)
            }
        })
    }
    private func shouldPresent(accountId: AccountRecordId, wasScheduled: Bool) -> Bool {
        if accountId != self.activeAccounts.primary?.id { return true }
        guard let isKeyWindow = hooks.isKeyWindow(accountId) else { return false }
        return !showNotificationsOutOfFocus || !isKeyWindow || wasScheduled
    }
}
