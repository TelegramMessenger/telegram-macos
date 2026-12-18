import AppKit
import ChatPermissions
import Emoji
import FoundationUtils
import HiddenChats
import InAppSettings
import MessageTextUtils
import MessageUtils
import Postbox
import SwiftSignalKit
import TelegramCore
import TelegramTheme
import TelegramUtils

public final class NotificationListener {
    private let accountManager: AccountManager<TelegramAccountManagerTypes>
    private let screenLocked: Signal<Bool, NoError>
    private let hooks: NotificationListenerHooks
    private let disposableDict = DisposableDict<AccountRecordId>()
    private let storyDisposableDict = DisposableDict<AccountRecordId>()
    public private(set) var activeAccounts: (primary: Account?, accounts: [(AccountRecordId, Account)]) = (primary: nil, accounts: [])
    public var showNotificationsOutOfFocus = true

    public init(accountManager: AccountManager<TelegramAccountManagerTypes>, screenLocked: Signal<Bool, NoError>) {
        self.accountManager = accountManager
        self.screenLocked = screenLocked
        self.hooks = NotificationListenerHooks.shared
    }

    public func updateAccounts(_ accounts: (primary: Account?, accounts: [(AccountRecordId, Account)])) {
        let activeIds = Set(accounts.accounts.map { $0.0 })
        for (id, _) in self.activeAccounts.accounts where !activeIds.contains(id) {
            self.disposableDict.set(nil, forKey: id)
            self.storyDisposableDict.set(nil, forKey: id)
        }
        for account in accounts.accounts {
            self.startNotifyListener(with: account.1, primary: account.0 == accounts.primary?.id)
        }
        self.activeAccounts = accounts
    }

    private enum Source {
        case messages([Message], PeerGroupId, MessageHistoryThreadData?)
        case reaction(Message, Peer, MessageReaction.Reaction, Int32, TelegramMediaFile?, MessageHistoryThreadData?)

        var messages:[Message] {
            switch self {
            case let .messages(messages, _, _):
                return messages
            case let .reaction(message, _, _, _, _, _):
                return [message]
            }
        }

        var threadData: MessageHistoryThreadData? {
            switch self {
            case let .messages(_, _, threadData):
                return threadData
            case let .reaction(_, _, _, _, _, threadData):
                return threadData
            }
        }

        var groupId: PeerGroupId? {
            switch self {
            case let .messages(_, groupId, _):
                return groupId
            case .reaction:
                return nil
            }
        }
        func key(for message: Message) -> String {
            switch self {
            case let .reaction(_, peer, value, timestamp, _, _):
                return "reaction_\(message.id.string)_\(peer.id.toInt64())_\(value)_\(timestamp)"
            case .messages:
                return "message_\(message.id.string)"
            }
        }
    }

    private func startNotifyListener(with account: Account, primary: Bool) {
        let screenLocked = self.screenLocked
        var alreadyNotified = NotificationHistory()

        let engine = TelegramEngine(account: account)

        struct ReactionTuple {
            var reactionAuthor: Peer
            var reaction: MessageReaction.Reaction
            var message: Message
            var timestamp: Int32
            var file: TelegramMediaFile?
            var threadData: MessageHistoryThreadData?
        }

        let reactions: Signal<[ReactionTuple], NoError> = .single([]) |> then(account.stateManager.reactionNotifications |> filter { !$0.isEmpty } |> mapToSignal { reactions in

            var fileIds: Set<Int64> = Set()
            for reaction in reactions {
                switch reaction.reaction {
                case let .custom(fileId):
                    fileIds.insert(fileId)
                default:
                    break
                }
            }

            return engine.stickers.resolveInlineStickers(fileIds: Array(fileIds)) |> mapToSignal { files in
                return engine.account.postbox.transaction { transaction in
                    let reactionSettings = transaction.getPreferencesEntry(key: PreferencesKeys.globalNotifications)?.get(GlobalNotificationSettings.self)?.effective.reactionSettings ?? PeerReactionNotificationSettings.default

                    var reactions:[ReactionTuple] = reactions.map { .init(reactionAuthor: $0, reaction: $1, message: $2, timestamp: $3) }.filter { reaction in
                        switch reactionSettings.messages {
                        case .nobody:
                            return false
                        case .contacts:
                            if !transaction.isPeerContact(peerId: reaction.reactionAuthor.id) {
                                return false
                            }
                        case .everyone:
                            break
                        }
                        if let notifications = transaction.getPeerNotificationSettings(id: reaction.message.id.peerId) as? TelegramPeerNotificationSettings, notifications.isMuted {
                            return false
                        }
                        return true
                    }

                    for (i, reaction) in reactions.enumerated() {
                        var threadData: MessageHistoryThreadData?
                        let message = reaction.message
                        for attr in message.attributes {
                            if let attribute = attr as? ReplyMessageAttribute {
                                if let threadId = attribute.threadMessageId {
                                    threadData = transaction.getMessageHistoryThreadInfo(peerId: message.id.peerId, threadId: Int64(threadId.id))?.data.get(MessageHistoryThreadData.self)
                                }
                            }
                        }
                        reactions[i].threadData = threadData
                    }

                    for (i, reaction) in reactions.enumerated() {
                        switch reaction.reaction {
                            case let .custom(fileId):
                                reactions[i].file = files[fileId]
                            default:
                                break
                        }
                    }
                    return reactions
                }

            }
        })

        let notificationMessages: Signal<[([Message], PeerGroupId, Bool, MessageHistoryThreadData?)], NoError> = .single([]) |> then(account.stateManager.notificationMessages |> filter { !$0.isEmpty })

        disposableDict.set((combineLatest(notificationMessages, reactions) |> mapToSignal { messages, reactions -> Signal<([Source], InAppNotificationSettings), NoError> in
            return combineLatest(appNotificationSettings(accountManager: self.accountManager) |> take(1), HiddenChatsContext.context(for: account).currentWhenLoaded) |> mapToSignal { inAppSettings, hiddenChats -> Signal<([Source], InAppNotificationSettings), NoError> in
                if inAppSettings.enabled && inAppSettings.muteUntil < Int32(Date().timeIntervalSince1970) {

                    let msgs:[Source] = messages.filter
                    {
                        $0.2 || ($0.0.isEmpty || $0.0[0].wasScheduled)
                    }.filter {
                        $0.0.first.map { hiddenChats.allowsActivity(from: $0) } ?? true
                    }.map {
                        return .messages($0.0, $0.1, $0.3)
                    }
                    let rctns:[Source] = reactions.filter {
                        hiddenChats.allowsActivity(from: $0.message)
                    }.map {
                        .reaction($0.message, $0.reactionAuthor, $0.reaction, $0.timestamp, $0.file, $0.threadData)
                    }

                    return .single((msgs + rctns, inAppSettings))
                } else {
                    return .complete()
                }

            }
        }
        |> mapToSignal { sources, inAppSettings -> Signal<([Source],[MessageId:NSImage], InAppNotificationSettings), NoError> in

                var photos:[Signal<(MessageId, CGImage?),NoError>] = []

                for source in sources {
                    for message in source.messages {
                        var peer = message.author
                        if let mainPeer = coreMessageMainPeer(message) {
                            if mainPeer is TelegramChannel || mainPeer is TelegramGroup || message.wasScheduled {
                                peer = mainPeer
                            }
                        }
                        if message.id.peerId == repliesPeerId {
                            peer = message.chatPeer(account.peerId)
                        }
                        if let peer = peer {
                            if let threadData = source.threadData {
                                photos.append(peerAvatarImage(account: account, photo: .topic(threadData.info, message.threadId == 1), genCap: false) |> map { data in return (message.id, data.0)})
                            } else {
                                photos.append(peerAvatarImage(account: account, photo: .peer(peer, peer.smallProfileImage, peer.namePeerColor, TelegramUtilsHooks.shared.peerLetters(peer), message, nil), genCap: false) |> map { data in return (message.id, data.0)})
                            }
                        }
                    }
                }
                return  combineLatest(photos) |> take(1) |> map { resources in
                    var images:[MessageId:NSImage] = [:]
                    for (messageId,image) in resources {
                        if let image = image {
                            images[messageId] = NSImage(cgImage: image, size: NSMakeSize(50,50))
                        }
                    }
                    return (sources, images, inAppSettings)
                }
            } |> mapToSignal { sources, images, inAppSettings -> Signal<([Source], [MessageId:NSImage], InAppNotificationSettings, Bool), NoError> in
                return screenLocked
                    |> take(1)
                    |> map { isLocked in (sources, images, inAppSettings, isLocked) }
            }
            |> mapToSignal { sources, images, inAppSettings, screenIsLocked -> Signal<([Source], [MessageId:NSImage], InAppNotificationSettings, Bool, Peer, [String: NotificationPresentation], [(PeerMessageSound, String?)]), NoError> in
                if sources.isEmpty {
                    return .complete()
                }
                return account.postbox.loadedPeerWithId(account.peerId) |> mapToSignal { accountPeer in
                    return account.postbox.transaction { transaction -> [String: NotificationPresentation] in
                        let globalSettings = transaction.getPreferencesEntry(key: PreferencesKeys.globalNotifications)?.get(GlobalNotificationSettings.self)?.effective ?? GlobalNotificationSettingsSet.defaultSettings
                        var result: [String: NotificationPresentation] = [:]
                        for source in sources {
                            for message in source.messages {
                                let peerSettings = transaction.getPeerNotificationSettings(id: message.id.peerId) as? TelegramPeerNotificationSettings
                                let presentation: NotificationPresentation
                                switch source {
                                case .reaction:
                                    presentation = reactionNotificationPresentation(settings: globalSettings.reactionSettings)
                                case .messages:
                                    presentation = messageNotificationPresentation(
                                        peer: message.peers[message.id.peerId],
                                        globalSettings: globalSettings,
                                        peerSettings: peerSettings
                                    )
                                }
                                result[source.key(for: message)] = presentation
                            }
                        }
                        return result
                    } |> mapToSignal { presentations in
                        var sounds: [PeerMessageSound] = []
                        for presentation in presentations.values where !sounds.contains(presentation.sound) {
                            sounds.append(presentation.sound)
                        }
                        let paths: [Signal<(PeerMessageSound, String?), NoError>] = sounds.map { sound in
                            switch sound {
                            case .none:
                                return .single((sound, nil))
                            case .default:
                                return getNotificationToneFile(account: account, sound: inAppSettings.tone) |> map { (sound, $0) }
                            default:
                                return getNotificationToneFile(account: account, sound: sound)
                                |> timeout(3.0, queue: Queue.concurrentDefaultQueue(), alternate: getNotificationToneFile(account: account, sound: inAppSettings.tone))
                                |> map { (sound, $0) }
                            }
                        }
                        return combineLatest(paths) |> take(1) |> map { paths in
                            return (sources, images, inAppSettings, screenIsLocked, accountPeer, presentations, paths)
                        }
                    }
                }
            } |> deliverOnMainQueue).start(next: { sources, images, inAppSettings, screenIsLocked, accountPeer, presentations, soundPaths in

                if !primary, !inAppSettings.notifyAllAccounts {
                    return
                }

                for source in sources {
                    for message in source.messages {

                        if alreadyNotified.contains(source.key(for: message)) {
                            continue
                        }

                        if message.isImported {
                            continue
                        }
                        let presentation = presentations[source.key(for: message)] ?? NotificationPresentation(muted: false, sound: .default, showPreview: true, hideSender: false)
                        if presentation.muted {
                            if message.consumableMention == nil {
                                continue
                            }
                        }
                        if let thread = source.threadData, thread.notificationSettings.isMuted {
                            if message.consumableMention == nil {
                                continue
                            }
                        }

                        if message.author?.id != account.peerId || message.wasScheduled {
                            if !self.shouldPresent(accountId: account.id, wasScheduled: message.wasScheduled) {
                                alreadyNotified.record(source.key(for: message))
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
                                } else if peer.isChannel {
                                    hasReplyButton = false
                                }
                            }

                            if message.wasScheduled || screenIsLocked {
                                hasReplyButton = false
                            }

                            if screenIsLocked {
                                title = appName
                            }

                            var text: String
                            var subText:String? = nil
                            switch source {
                            case let .reaction(message, peer, value, _, file, _):

                                let reactionText: String
                                switch value {
                                case let .builtin(emoji):
                                    reactionText = emoji.normalizedEmoji
                                case let .custom(fileId):
                                    let mediaId = MediaId(namespace: Namespaces.Media.CloudFile, id: fileId)
                                    let file = file ?? message.associatedMedia[mediaId] as? TelegramMediaFile
                                    reactionText = (file?.customEmojiText ?? file?.stickerText ?? "").normalizedEmoji
                                case .stars:
                                    reactionText = "⭐️"
                                }

                                let msg = pullText(from: message).string as String
                                title = message.peers[message.id.peerId]?.displayTitle ?? ""
                                if message.id.peerId.namespace == Namespaces.Peer.CloudUser {
                                    text = L.notification.contactReacted(reactionText.fixed, msg)
                                } else {
                                    text = L.notification.groupReacted(peer.displayTitle, reactionText.fixed, msg)
                                }
                            case .messages:
                                let preview = chatListText(account: account, for: message, applyUserName: true, notifications: true).string
                                (text, subText) = splitMessageNotificationText(preview)
                            }

                            if message.wasScheduled {
                                if message.id.peerId == account.peerId {
                                    title = L.notification.reminder
                                } else {
                                    title = "📆 \(title)"
                                }
                                subText = nil
                            }
                            if message.id.peerId == repliesPeerId {
                                subText = message.chatPeer(account.peerId)?.displayTitle
                            }

                            if let threadData = source.threadData, let txt = subText {
                                subText = "\(txt) → \(threadData.info.title)"
                            }

                            switch source {
                            case .reaction:
                                if presentation.hideSender {
                                    title = appName
                                }
                                if presentation.hideSender || !inAppSettings.displayPreviews || screenIsLocked {
                                    text = L.notification.reactionHidden
                                    subText = nil
                                }
                            case .messages:
                                if !inAppSettings.displayPreviews || !presentation.showPreview || message.peers[message.id.peerId] is TelegramSecretChat || screenIsLocked {
                                    text = L.notification.lockedPreview
                                    subText = nil
                                }
                            }

                            let notification = NSUserNotification()

                            notification.identifier = "msg_\(message.id.string)"

                            let soundPath = soundPaths.first(where: { $0.0 == presentation.sound })?.1
                            if #available(macOS 10.14, *) {
                                switch inAppSettings.tone {
                                case .none:
                                    notification.soundName = nil
                                default:
                                    notification.soundName = soundPath
                                }
                            } else {
                                switch inAppSettings.tone {
                                case .none:
                                    notification.soundName = nil
                                default:
                                    break
                                }
                            }

                            if case .messages = source, message.muted {
                                notification.soundName = nil
                                title += " 🔕"
                            }

                            if screenIsLocked {
                                notification.soundName = nil
                            }

                            if self.activeAccounts.accounts.count > 1 && !screenIsLocked {
                                title += " → \(accountPeer.addressName ?? accountPeer.displayTitle)"
                            }

                            notification.title = title
                            notification.informativeText = text as String
                            notification.subtitle = subText
                            notification.contentImage = screenIsLocked || presentation.hideSender ? nil : images[message.id]
                            notification.hasReplyButton = hasReplyButton

                            notification.hasActionButton = !message.wasScheduled
                            notification.otherButtonTitle = L.notification.markAsRead

                            var dict: [String : Any] = [:]

                            if message.wasScheduled {
                                dict["wasScheduled"] = true
                            }

                            if let sourceReference = message.sourceReference, message.id.peerId == repliesPeerId {
                                setNotificationMessageId(sourceReference.messageId, for: "source", in: &dict)
                            }
                            if message.sourceReference != nil || source.threadData != nil {
                                dict["is_thread"] = true
                            }
                            if let threadId = message.replyAttribute?.threadMessageId {
                                setNotificationMessageId(threadId, for: "thread", in: &dict)
                            } else if message.threadId == 1 {
                                dict["thread.message.id"] = 1
                                dict["thread.message.namespace"] = message.id.namespace
                                dict["thread.peer.id"] = message.id.peerId.id._internalGetInt64Value()
                                dict["thread.peer.namespace"] = message.id.peerId.namespace._internalGetInt32Value()
                            }
                            if let threadId = message.threadId {
                                dict["thread.id"] = threadId
                            }
                            if let threadData = source.threadData, let data = CodableEntry(threadData)?.data {
                                dict["thread_data"] = data
                            }

                            setNotificationMessageId(message.id, for: "reply", in: &dict)

                            if let groupId = source.groupId {
                                dict["groupId"] = groupId.rawValue
                            }

                            dict["accountId"] = account.id.int64
                            dict["timestamp"] = Int32(Date().timeIntervalSince1970)

                            alreadyNotified.record(source.key(for: message))

                            notification.userInfo = dict

                            self.deliver(notification)
                        }
                    }
                }
            }), forKey: account.id)

        startStoryNotifyListener(with: account, primary: primary)
    }

    private func deliver(_ notification: NSUserNotification) {
        let userInfo = notification.userInfo ?? [:]
        if let peerId = notificationPeerId(userInfo), let rawAccountId = userInfo["accountId"] as? Int64 {
            let accountId = AccountRecordId(rawValue: rawAccountId)
            if let hidden = HiddenChatsContext.all().first(where: { $0.accountId == accountId }) {
                let visibility = hidden.current
                if !visibility.allowsActivity(from: peerId) {
                    return
                }
                if visibility.hiddenPeerIds.contains(peerId) {
                    notification.title = appName
                    notification.subtitle = nil
                    notification.informativeText = L.notification.lockedPreview
                    notification.contentImage = nil
                    notification.hasReplyButton = false
                }
            }
        }
        hooks.deliver(notification)
    }

    private struct StoryNotification {
        let peer: EnginePeer
        let hideSender: Bool
        let sound: PeerMessageSound
    }

    private func startStoryNotifyListener(with account: Account, primary: Bool) {
        let engine = TelegramEngine(account: account)
        let screenLocked = self.screenLocked
        let accountManager = self.accountManager
        let knownTimestamps = Atomic<[PeerId: Int32]?>(value: nil)

        let newStoryPeers: Signal<[EnginePeer], NoError> = engine.messages.storySubscriptions(isHidden: false) |> map { subscriptions -> [EnginePeer] in
            var current: [PeerId: Int32] = [:]
            for item in subscriptions.items {
                current[item.peer.id] = item.lastTimestamp
            }
            guard let previous = knownTimestamps.swap(current) else {
                return []
            }
            let minTimestamp = Int32(Date().timeIntervalSince1970) - 60
            let visibility = HiddenChatsContext.context(for: account).current
            return subscriptions.items.filter { item in
                return item.peer.id != account.peerId && item.hasUnseen && item.lastTimestamp >= minTimestamp && item.lastTimestamp > (previous[item.peer.id] ?? 0) && visibility.allowsActivity(from: item.peer.id)
            }.map { $0.peer }
        } |> filter { !$0.isEmpty }

        let topPeerIds: Signal<Set<PeerId>, NoError> = engine.peers.recentPeers() |> take(1) |> map { recentPeers in
            guard case let .peers(peers) = recentPeers else {
                return Set()
            }
            return Set(peers.prefix(5).map { $0.id })
        }

        let signal = newStoryPeers |> mapToQueue { peers -> Signal<([StoryNotification], InAppNotificationSettings, Bool, Peer, [PeerId: NSImage], [(PeerMessageSound, String?)]), NoError> in
            return combineLatest(appNotificationSettings(accountManager: accountManager) |> take(1), topPeerIds, screenLocked |> take(1), account.postbox.loadedPeerWithId(account.peerId) |> take(1)) |> mapToSignal { inAppSettings, topPeerIds, isLocked, accountPeer in
                guard inAppSettings.enabled && inAppSettings.muteUntil < Int32(Date().timeIntervalSince1970) else {
                    return .complete()
                }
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
                } |> mapToSignal { notifications -> Signal<([StoryNotification], InAppNotificationSettings, Bool, Peer, [PeerId: NSImage], [(PeerMessageSound, String?)]), NoError> in
                    if notifications.isEmpty {
                        return .complete()
                    }
                    let photos: [Signal<(PeerId, CGImage?), NoError>] = notifications.map { notification in
                        let peer = notification.peer._asPeer()
                        return peerAvatarImage(account: account, photo: .peer(peer, peer.smallProfileImage, peer.namePeerColor, TelegramUtilsHooks.shared.peerLetters(peer), nil, nil), genCap: false) |> take(1) |> map { (peer.id, $0.0) }
                    }
                    var sounds: [PeerMessageSound] = []
                    for notification in notifications where !sounds.contains(notification.sound) {
                        sounds.append(notification.sound)
                    }
                    let deviceTone = getNotificationToneFile(account: account, sound: inAppSettings.tone)
                    |> timeout(3.0, queue: Queue.concurrentDefaultQueue(), alternate: .single("default"))
                    let paths: [Signal<(PeerMessageSound, String?), NoError>] = sounds.map { sound in
                        switch sound {
                        case .none:
                            return .single((sound, nil))
                        case .default:
                            return deviceTone |> map { (sound, $0) }
                        default:
                            return getNotificationToneFile(account: account, sound: sound)
                            |> timeout(3.0, queue: Queue.concurrentDefaultQueue(), alternate: deviceTone)
                            |> map { (sound, $0) }
                        }
                    }
                    return combineLatest(combineLatest(photos), combineLatest(paths)) |> take(1) |> map { photos, paths in
                        var images: [PeerId: NSImage] = [:]
                        for (peerId, image) in photos {
                            if let image = image {
                                images[peerId] = NSImage(cgImage: image, size: NSMakeSize(50, 50))
                            }
                        }
                        return (notifications, inAppSettings, isLocked, accountPeer, images, paths)
                    }
                }
            }
        }

        storyDisposableDict.set((signal |> deliverOnMainQueue).start(next: { [weak self] notifications, inAppSettings, screenIsLocked, accountPeer, images, soundPaths in
            guard let self else {
                return
            }
            if !primary, !inAppSettings.notifyAllAccounts {
                return
            }
            if !self.shouldPresent(accountId: account.id, wasScheduled: false) {
                return
            }
            for story in notifications {
                let hidden = story.hideSender || screenIsLocked
                var title = hidden ? appName : story.peer._asPeer().displayTitle
                if self.activeAccounts.accounts.count > 1 && !screenIsLocked {
                    title += " → \(accountPeer.addressName ?? accountPeer.displayTitle)"
                }
                let notification = NSUserNotification()
                notification.identifier = "story_\(story.peer.id.toInt64())"
                notification.title = title
                notification.informativeText = hidden ? L.notification.storyHidden : L.notification.storyPosted
                notification.contentImage = hidden ? nil : images[story.peer.id]
                notification.hasReplyButton = false
                notification.hasActionButton = false
                if #available(macOS 10.14, *), !screenIsLocked {
                    switch inAppSettings.tone {
                    case .none:
                        notification.soundName = nil
                    default:
                        notification.soundName = soundPaths.first(where: { $0.0 == story.sound })?.1
                    }
                }
                notification.userInfo = [
                    "story.peer.id": story.peer.id.id._internalGetInt64Value(),
                    "story.peer.namespace": story.peer.id.namespace._internalGetInt32Value(),
                    "accountId": account.id.int64,
                    "timestamp": Int32(Date().timeIntervalSince1970)
                ]
                self.deliver(notification)
            }
        }), forKey: account.id)
    }

    private func shouldPresent(accountId: AccountRecordId, wasScheduled: Bool) -> Bool {
        if accountId != self.activeAccounts.primary?.id {
            return true
        }

        guard let isKeyWindow = hooks.isKeyWindow(accountId) else {
            return false
        }
        return !showNotificationsOutOfFocus || !isKeyWindow || wasScheduled
    }
}
