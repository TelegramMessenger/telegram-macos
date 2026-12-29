import Emoji
import Foundation
import LoomCore
import Colors
import PlatformServices
import HiddenChats
import InAppSettings
import ChatModeTypes
import SwiftSignalKit
import TelegramCore
import TelegramTheme
import TelegramUtils
public final class NotificationListener {
    private let accountManager: AccountManager<TelegramAccountManagerTypes>, screenLocked: Signal<Bool, NoError>
    private let isKeyWindow: (AccountRecordId) -> Bool?, post: (PlatformNotificationRequest) -> Void
    private let subscriptions = NotificationSubscriptions<Account>()
    public private(set) var activeAccounts: (primary: Account?, accounts: [(AccountRecordId, Account)]) = (primary: nil, accounts: [])
    public var showNotificationsOutOfFocus = true
    public init(accountManager: AccountManager<TelegramAccountManagerTypes>, screenLocked: Signal<Bool, NoError>,
                isKeyWindow: @escaping (AccountRecordId) -> Bool?, deliver: @escaping (PlatformNotificationRequest) -> Void) {
        (self.accountManager, self.screenLocked) = (accountManager, screenLocked)
        (self.isKeyWindow, post) = (isKeyWindow, deliver)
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
        let reactions: Signal<[NotificationSource], NoError> = account.stateManager.reactionNotifications |> filter { !$0.isEmpty } |> mapToSignal { reactions in
            var fileIds: Set<Int64> = []
            for reaction in reactions {
                if case let .custom(fileId) = reaction.reaction { fileIds.insert(fileId) }
            }
            return engine.stickers.resolveInlineStickers(fileIds: Array(fileIds)) |> mapToSignal { files in
                return engine.account.postbox.transaction { transaction in
                    let global = transaction.getPreferencesEntry(key: PreferencesKeys.globalNotifications)?.get(GlobalNotificationSettings.self)?.effective ?? GlobalNotificationSettingsSet.defaultSettings
                    let reactionSettings = global.reactionSettings, mute = PeerMuteRules.Defaults(global), serverNow = PeerMuteRules.serverNow(timeDifference: account.network.globalTimeDifference)
                    return reactions.compactMap { author, reaction, message, timestamp -> NotificationSource? in
                        switch reactionSettings.messages {
                        case .nobody: return nil
                        case .contacts: if !transaction.isPeerContact(peerId: author.id) { return nil }
                        case .everyone: break
                        }
                        let peerId = message.id.peerId
                        if PeerMuteRules.isMuted(transaction.getPeerNotificationSettings(id: peerId), peer: transaction.getPeer(peerId), defaults: mute, serverNow: serverNow) { return nil }
                        var file: TelegramMediaFile?
                        if case let .custom(fileId) = reaction { file = files[fileId] }
                        let threadId = message.attributes.compactMap { ($0 as? ReplyMessageAttribute)?.threadMessageId }.last
                        let threadData = threadId.flatMap { transaction.getMessageHistoryThreadInfo(peerId: peerId, threadId: Int64($0.id))?.data.get(MessageHistoryThreadData.self) }
                        return .reaction(EngineMessage(message), EnginePeer(author), reaction, timestamp, file, threadData)
                    }
                }
            }
        }
        let notificationMessages = account.stateManager.notificationMessages |> filter { !$0.isEmpty }

        let settings = appNotificationSettings(accountManager: accountManager) |> take(1) |> filter {
            shouldPrepareNotifications(primary: primary, notifyAllAccounts: $0.notifyAllAccounts, enabled: $0.enabled, muteUntil: $0.muteUntil)
        }
        return startNotificationBatches(messages: notificationMessages, reactions: reactions) { batches in
            return (batches |> mergeNotificationBatches { $0 |> mapToSignal { messages, reactions -> Signal<([NotificationSource], InAppNotificationSettings), NoError> in
                return combineLatest(settings, HiddenChatsContext.context(for: account).currentWhenLoaded) |> map { inAppSettings, hiddenChats in
                    let msgs: [NotificationSource] = messages.compactMap { batch, group, notify, thread in
                        guard notify || (batch.first?.wasScheduled ?? true), batch.first.map({ hiddenChats.allowsActivity(from: EngineMessage($0)) }) ?? true else { return nil }
                        return .messages(batch.map(EngineMessage.init), group, thread)
                    }
                    return (msgs + reactions.filter { hiddenChats.allowsActivity(from: $0.messages[0]) }, inAppSettings)
                }
            } |> mapToSignal { sources, inAppSettings -> Signal<([NotificationSource], [EngineMessage.Id: LoomPixelImage], InAppNotificationSettings, Bool), NoError> in
                return notificationPhotos(screenLocked: screenLocked) {
                    var photos: [(EngineMessage.Id, Signal<LoomPixelImage?, NoError>)] = []
                    for source in sources {
                        for message in source.messages {
                            let rawMessage = message._asMessage()
                            var peer = source.sender(of: message)?._asPeer()
                            if let mainPeer = coreMessageMainPeer(rawMessage) {
                                if mainPeer is TelegramChannel || mainPeer is TelegramGroup || source.isScheduledDelivery(message) { peer = mainPeer }
                            }
                            if message.id.peerId == repliesPeerId { peer = rawMessage.chatPeer(account.peerId) }
                            if let peer {
                                let photo: PeerPhoto
                                if let threadData = source.threadData { photo = .topic(threadData.info, message.threadId == 1) } else {
                                    photo = .peer(peer, peer.smallProfileImage, peer.namePeerColor, peerDisplayLetters(peer), rawMessage, nil)
                                }
                                photos.append((message.id, peerAvatarImage(account: account, photo: photo, genCap: false) |> map { $0.0 } |> inTime(or: .single(nil))))
                            }
                        }
                    }
                    return photos
                } |> map { photos, isLocked in (sources, notificationPhotosByKey(photos), inAppSettings, isLocked) }
            }
            |> mapToSignal { sources, images, inAppSettings, screenIsLocked -> Signal<(([NotificationSource], [EngineMessage.Id: LoomPixelImage], InAppNotificationSettings, EnginePeer, [String: NotificationPresentation], [(PeerMessageSound, String?)]), Bool), NoError> in
                if sources.isEmpty { return .complete() }
                return engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: account.peerId)) |> mapToSignal { $0.map(Signal<EnginePeer, NoError>.single) ?? .never() } |> inTime(or: .complete()) |> mapToSignal { accountPeer in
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
                                        peer: message.peers[message.id.peerId].map(EnginePeer.init), globalSettings: globalSettings, peerSettings: peerSettings,
                                        serverNow: PeerMuteRules.serverNow(timeDifference: account.network.globalTimeDifference)
                                    )
                                }
                                result[source.key(for: message)] = presentation
                            }
                        }
                        return result
                    } |> mapToSignal { presentations in
                        let paths = notificationSoundPaths(presentations.values.lazy.map(\.sound), screenLocked: screenIsLocked,
                                                           deviceTone: inAppSettings.tone) { sound in
                            getNotificationToneFile(account: account, sound: sound)
                        }
                        return notificationResources(paths, lockedValue: [], initiallyLocked: screenIsLocked, screenLocked: screenLocked) |> mapToSignal { paths, locked in
                            combineLatest(settings, account.postbox.transaction { transaction in
                                Set(sources.flatMap { source in source.messages.filter { !isReadOrDeleted($0.id, isUnseenReaction: source.isUnseenReaction, transaction: transaction) }.map(source.key) })
                            }) |> map { settings, unread in ((sources, images, settings, accountPeer, presentations.filter { unread.contains($0.key) }, paths), locked) }
                        }
                    }
                }
            } } |> deliverNotificationBatches(screenLocked: screenLocked)).start(next: { [weak self] batch, screenIsLocked in
                guard let self else { return }
                let (sources, images, inAppSettings, accountPeer, presentations, soundPaths) = batch
                let composer = self.composer(account, accountPeer, inAppSettings, soundPaths, screenLocked: screenIsLocked)
                for source in sources {
                    for message in source.messages {
                        let key = source.key(for: message)
                        guard let presentation = presentations[key], !alreadyNotified.contains(key), source.shouldNotify(message, presentation: presentation, accountPeerId: account.peerId) else { continue }
                        alreadyNotified.record(key)
                        if !self.shouldPresent(accountId: account.id, wasScheduled: source.isScheduledDelivery(message)) { continue }
                        let rawMessage = message._asMessage()
                        self.deliver(composer.message(
                            message, of: source, presentation: presentation, image: images[message.id].map { PlatformImage($0) },
                            canSendMessage: { $0._asPeer().canSendMessage($1, threadData: source.threadData) },
                            text: {
                                if case .reaction = source { return pullText(from: rawMessage).string as String }
                                return chatListPreviewText(accountPeerId: account.peerId, for: rawMessage, applyUserName: true, notifications: true).text
                            },
                            reaction: { reactionText(source) }, repliesChatTitle: { rawMessage.chatPeer(account.peerId)?.displayTitle }
                        ))
                    }
                }
            })
        }
    }

    private func composer(_ account: Account, _ accountPeer: EnginePeer, _ settings: InAppNotificationSettings, _ soundPaths: [(PeerMessageSound, String?)],
                          screenLocked: Bool) -> NotificationComposer {
        NotificationComposer(accountId: account.id, accountPeer: accountPeer, repliesPeerId: repliesPeerId, severalAccounts: activeAccounts.accounts.count > 1,
                             displayPreviews: settings.displayPreviews, screenLocked: screenLocked, deviceTone: settings.tone, soundPaths: soundPaths) { $0._asPeer().displayTitle }
    }

    private func deliver(_ notification: PlatformNotificationRequest) {
        var notification = notification
        let accountId = notification.userInfo["accountId"] as? Int64
        if let peerId = notificationPeerId(notification.userInfo), let hidden = HiddenChatsContext.all().first(where: { $0.accountId.int64 == accountId })?.current {
            guard let shown = hiddenChatNotification(notification, allowsActivity: hidden.allowsActivity(from: peerId), hidden: hidden.hiddenPeerIds.contains(peerId)) else { return }
            notification = shown
        }
        post(notification)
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
        let topPeerIds: Signal<Set<EnginePeer.Id>, NoError> = engine.peers.recentPeers() |> take(1) |> map { recentPeers in
            guard case let .peers(peers) = recentPeers else { return Set() }
            return Set(peers.prefix(5).map { $0.id })
        }
        let signal = newStoryPeers |> mapToQueue { peers -> Signal<(([StoryNotification], InAppNotificationSettings, EnginePeer, [EnginePeer.Id: LoomPixelImage], [(PeerMessageSound, String?)]), Bool), NoError> in
            return combineLatest(appNotificationSettings(accountManager: accountManager) |> take(1), topPeerIds, screenLocked |> take(1), engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: account.peerId)) |> mapToSignal { $0.map(Signal<EnginePeer, NoError>.single) ?? .never() } |> take(1)) |> mapToSignal { inAppSettings, topPeerIds, isLocked, accountPeer in
                guard shouldPrepareNotifications(primary: primary, notifyAllAccounts: inAppSettings.notifyAllAccounts,
                                                 enabled: inAppSettings.enabled, muteUntil: inAppSettings.muteUntil) else { return .complete() }
                return engine.data.get(TelegramEngine.EngineData.Item.Configuration.ApplicationSpecificPreference(key: PreferencesKeys.globalNotifications), EngineDataMap(peers.map { TelegramEngine.EngineData.Item.Peer.NotificationSettings(id: $0.id) })) |> map { entry, peerSettings -> [StoryNotification] in
                    let globalSettings = entry?.get(GlobalNotificationSettings.self)?.effective ?? GlobalNotificationSettingsSet.defaultSettings
                    let globalStorySettings = globalSettings.privateChats.storySettings
                    var result: [StoryNotification] = []
                    for peer in peers {
                        let storySettings = peerSettings[peer.id]?._asNotificationSettings().storySettings ?? PeerStoryNotificationSettings.default
                        if let presentation = storyNotificationPresentation(peerSettings: storySettings, globalSettings: globalStorySettings, isTopPeer: topPeerIds.contains(peer.id)) {
                            result.append(StoryNotification(peer: peer, hideSender: presentation.hideSender, sound: presentation.sound))
                        }
                    }
                    return result
                } |> mapToSignal { notifications -> Signal<(([StoryNotification], InAppNotificationSettings, EnginePeer, [EnginePeer.Id: LoomPixelImage], [(PeerMessageSound, String?)]), Bool), NoError> in
                    if notifications.isEmpty { return .complete() }
                    let photos = storyNotificationPhotos(notifications, screenLocked: isLocked) { sender in
                        let peer = sender._asPeer()
                        return peerAvatarImage(account: account, photo: .peer(peer, peer.smallProfileImage, peer.namePeerColor, peerDisplayLetters(peer), nil, nil), genCap: false) |> map { (peer.id, $0.0) } |> inTime(or: .single((peer.id, nil)))
                    }
                    let paths = notificationSoundPaths(notifications.lazy.map(\.sound), screenLocked: isLocked,
                                                       deviceTone: inAppSettings.tone) { sound in getNotificationToneFile(account: account, sound: sound) }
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
        shouldPresentNotification(primary: accountId == activeAccounts.primary?.id, isKeyWindow: isKeyWindow(accountId),
                                  showNotificationsOutOfFocus: showNotificationsOutOfFocus, wasScheduled: wasScheduled)
    }
}

private func reactionText(_ source: NotificationSource) -> String {
    guard case let .reaction(message, _, value, _, file, _) = source else { return "" }
    switch value {
    case let .builtin(emoji): return emoji.normalizedEmoji
    case let .custom(fileId):
        let file = file ?? message.associatedMedia[EngineMedia.Id(namespace: Namespaces.Media.CloudFile, id: fileId)] as? TelegramMediaFile
        return (file?.customEmojiText ?? file?.stickerText ?? "").normalizedEmoji
    case .stars: return "⭐️"
    }
}
