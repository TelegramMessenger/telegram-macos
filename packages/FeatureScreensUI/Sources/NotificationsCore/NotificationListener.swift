import Emoji
import Foundation
import LoomCore
import Colors
import PlatformServices
import HiddenChats
import InAppSettings
import ChatModeTypes
import Postbox
import SwiftSignalKit
import TelegramCore
import TelegramTheme
import TelegramUtils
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
            let listeners = MetaDisposable(), observer = DisposableSet()
            observer.add(DeliveredNotifications.clearRead(of: account))
            let restricted = TelegramEngine(account: account).accountData.simBindState() |> map { $0?.restricted == true } |> distinctUntilChanged
            observer.add((restricted |> deliverOnMainQueue).start(next: { [weak self] blocked in
                guard let self, !blocked else { listeners.set(nil); return }
                let pair = DisposableSet()
                pair.add(self.startNotifyListener(with: account, primary: primary))
                pair.add(self.startStoryNotifyListener(with: account, primary: primary))
                listeners.set(pair)
            }))
            return (observer, listeners)
        }
        for (id, _) in activeAccounts.accounts where !accounts.accounts.contains(where: { $0.0 == id }) { DeliveredNotifications.clear(accountId: id) }
        self.activeAccounts = accounts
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
                    let global = transaction.getPreferencesEntry(key: PreferencesKeys.globalNotifications)?.get(GlobalNotificationSettings.self)?.effective ?? GlobalNotificationSettingsSet.defaultSettings
                    let reactionSettings = global.reactionSettings, mute = PeerMuteRules.Defaults(global), serverNow = PeerMuteRules.serverNow(timeDifference: account.network.globalTimeDifference)
                    var reactions:[ReactionTuple] = reactions.map { .init(reactionAuthor: $0, reaction: $1, message: $2, timestamp: $3) }.filter { reaction in
                        switch reactionSettings.messages {
                        case .nobody: return false
                        case .contacts: if !transaction.isPeerContact(peerId: reaction.reactionAuthor.id) { return false }
                        case .everyone: break
                        }
                        if PeerMuteRules.isMuted(transaction.getPeerNotificationSettings(id: reaction.message.id.peerId), peer: transaction.getPeer(reaction.message.id.peerId), defaults: mute, serverNow: serverNow) {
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
            return (batches |> mapToSignal { messages, reactions -> Signal<([NotificationSource], InAppNotificationSettings), NoError> in
                return combineLatest(appNotificationSettings(accountManager: accountManager) |> take(1), HiddenChatsContext.context(for: account).currentWhenLoaded) |> mapToSignal { inAppSettings, hiddenChats -> Signal<([NotificationSource], InAppNotificationSettings), NoError> in
                    if shouldPrepareNotifications(primary: primary, notifyAllAccounts: inAppSettings.notifyAllAccounts,
                                                  enabled: inAppSettings.enabled, muteUntil: inAppSettings.muteUntil) {
                        let msgs:[NotificationSource] = messages.filter
                        { $0.2 || ($0.0.isEmpty || $0.0[0].wasScheduled) }.filter {
                            $0.0.first.map { hiddenChats.allowsActivity(from: $0) } ?? true
                        }.map { return .messages($0.0, $0.1, $0.3) }
                        let rctns:[NotificationSource] = reactions.filter { hiddenChats.allowsActivity(from: $0.message) }.map {
                            .reaction($0.message, $0.reactionAuthor, $0.reaction, $0.timestamp, $0.file, $0.threadData)
                        }
                        return .single((msgs + rctns, inAppSettings))
                    } else { return .complete() }
                }
            } |> mapToSignal { sources, inAppSettings -> Signal<([NotificationSource], [MessageId: LoomPixelImage], InAppNotificationSettings, Bool), NoError> in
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
            |> mapToSignal { sources, images, inAppSettings, screenIsLocked -> Signal<(([NotificationSource], [MessageId: LoomPixelImage], InAppNotificationSettings, Peer, [String: NotificationPresentation], [(PeerMessageSound, String?)]), Bool), NoError> in
                if sources.isEmpty { return .complete() }
                return account.postbox.loadedPeerWithId(account.peerId) |> mapToSignal { accountPeer in
                    return account.postbox.transaction { transaction -> [String: NotificationPresentation] in
                        let globalSettings = transaction.getPreferencesEntry(key: PreferencesKeys.globalNotifications)?.get(GlobalNotificationSettings.self)?.effective ?? GlobalNotificationSettingsSet.defaultSettings
                        var result: [String: NotificationPresentation] = [:]
                        for source in sources {
                            for message in source.messages {
                                let peerSettings = messageNotificationSettings(message, topic: source.threadData?.notificationSettings) {
                                    transaction.getPeerNotificationSettings(id: $0) as? TelegramPeerNotificationSettings
                                }
                                let presentation: NotificationPresentation
                                switch source {
                                case .reaction: presentation = reactionNotificationPresentation(settings: globalSettings.reactionSettings)
                                case .messages:
                                    presentation = messageNotificationPresentation(
                                        peer: message.peers[message.id.peerId], globalSettings: globalSettings, peerSettings: peerSettings,
                                        serverNow: PeerMuteRules.serverNow(timeDifference: account.network.globalTimeDifference)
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
                let composer = self.composer(account, accountPeer, inAppSettings, soundPaths, screenLocked: screenIsLocked)
                for source in sources {
                    for message in source.messages {
                        let key = source.key(for: message)
                        if alreadyNotified.contains(key) { continue }
                        let presentation = presentations[key] ?? .visible
                        if !source.shouldNotify(message, presentation: presentation, accountPeerId: account.peerId) { continue }
                        alreadyNotified.record(key)
                        if !self.shouldPresent(accountId: account.id, wasScheduled: source.isScheduledDelivery(message)) { continue }
                        self.deliver(composer.message(
                            message, of: source, presentation: presentation, image: images[message.id].map { PlatformImage($0) },
                            canSendMessage: { $0.canSendMessage($1, threadData: source.threadData) },
                            text: {
                                if case .reaction = source { return pullText(from: message).string as String }
                                return chatListPreviewText(accountPeerId: account.peerId, for: message, applyUserName: true, notifications: true).text
                            },
                            reaction: { reactionText(source) }, repliesChatTitle: { message.chatPeer(account.peerId)?.displayTitle }
                        ))
                    }
                }
            })
        }
    }

    private func composer(_ account: Account, _ accountPeer: Peer, _ settings: InAppNotificationSettings, _ soundPaths: [(PeerMessageSound, String?)],
                          screenLocked: Bool) -> NotificationComposer {
        NotificationComposer(accountId: account.id, accountPeer: accountPeer, repliesPeerId: repliesPeerId, severalAccounts: activeAccounts.accounts.count > 1,
                             displayPreviews: settings.displayPreviews, screenLocked: screenLocked, deviceTone: settings.tone, soundPaths: soundPaths) { $0.displayTitle }
    }

    private func deliver(_ notification: PlatformNotificationRequest) {
        var notification = notification
        let userInfo = notification.userInfo
        if let peerId = notificationPeerId(userInfo), let rawAccountId = userInfo["accountId"] as? Int64 {
            let accountId = AccountRecordId(rawValue: rawAccountId)
            if let hidden = HiddenChatsContext.all().first(where: { $0.accountId == accountId }) {
                let visibility = hidden.current
                guard let shown = hiddenChatNotification(notification, allowsActivity: visibility.allowsActivity(from: peerId),
                                                         hidden: visibility.hiddenPeerIds.contains(peerId)) else { return }
                notification = shown
            }
        }
        hooks.deliver(notification)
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
                    let photos = storyNotificationPhotos(notifications, screenLocked: isLocked) { peer in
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
            let composer = self.composer(account, accountPeer, inAppSettings, soundPaths, screenLocked: screenIsLocked)
            for story in notifications {
                self.deliver(composer.story(story, image: images[story.peer.id].map { PlatformImage($0) }))
            }
        })
    }

    private func shouldPresent(accountId: AccountRecordId, wasScheduled: Bool) -> Bool {
        shouldPresentNotification(primary: accountId == activeAccounts.primary?.id, isKeyWindow: hooks.isKeyWindow(accountId),
                                  showNotificationsOutOfFocus: showNotificationsOutOfFocus, wasScheduled: wasScheduled)
    }
}

private func reactionText(_ source: NotificationSource) -> String {
    guard case let .reaction(message, _, value, _, file, _) = source else { return "" }
    switch value {
    case let .builtin(emoji): return emoji.normalizedEmoji
    case let .custom(fileId):
        let file = file ?? message.associatedMedia[MediaId(namespace: Namespaces.Media.CloudFile, id: fileId)] as? TelegramMediaFile
        return (file?.customEmojiText ?? file?.stickerText ?? "").normalizedEmoji
    case .stars: return "⭐️"
    }
}
