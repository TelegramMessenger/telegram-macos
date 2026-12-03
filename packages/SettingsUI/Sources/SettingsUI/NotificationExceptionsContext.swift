import Cocoa
import TGUIKit
import SwiftSignalKit
import Postbox
import TelegramCore
import InAppSettings
import InputDataUI
import Localization
import TelegramContext
import TelegramTheme
import TelegramUtils
import TelegramIconsTheme
import TelegramMediaUtils
import SelectPeersUI
import HiddenChats

private let privateChatsIcon = generateSettingsIcon(TelegramThemeHooks.shared.image(.iconSettingsNotifyPrivateChats).precomposed(flipVertical: true))
private let groupChatsIcon = generateSettingsIcon(TelegramThemeHooks.shared.image(.iconSettingsNotifyGroupChats).precomposed(flipVertical: true))
private let channelsIcon = generateSettingsIcon(TelegramThemeHooks.shared.image(.iconSettingsNotifyChannels).precomposed(flipVertical: true))
private let storiesIcon = generateSettingsIcon(TelegramThemeHooks.shared.image(.iconSettingsNotifyStories).precomposed(flipVertical: true))

public enum NotificationSettingsCategory: String {
    case privateChats
    case groupChats
    case channels
    case stories

    public var title: String {
        switch self {
        case .privateChats:
            return L.notificationSettings.privateChats
        case .groupChats:
            return L.notificationSettings.groupChats
        case .channels:
            return L.notificationSettings.channels
        case .stories:
            return L.notificationSettings.stories
        }
    }

    var icon: CGImage {
        switch self {
        case .privateChats:
            return privateChatsIcon
        case .groupChats:
            return groupChatsIcon
        case .channels:
            return channelsIcon
        case .stories:
            return storiesIcon
        }
    }

    var selectSettings: SelectPeerSettings {
        switch self {
        case .privateChats:
            return [.contacts, .remote, .bots]
        case .groupChats:
            return [.groups, .remote]
        case .channels:
            return [.channels, .remote]
        case .stories:
            return [.contacts, .remote]
        }
    }

    func messageSettings(_ settings: GlobalNotificationSettingsSet) -> MessageNotificationSettings {
        switch self {
        case .privateChats, .stories:
            return settings.privateChats
        case .groupChats:
            return settings.groupChats
        case .channels:
            return settings.channels
        }
    }

    func updateMessageSettings(_ settings: inout GlobalNotificationSettingsSet, _ f: (inout MessageNotificationSettings) -> Void) {
        switch self {
        case .privateChats, .stories:
            f(&settings.privateChats)
        case .groupChats:
            f(&settings.groupChats)
        case .channels:
            f(&settings.channels)
        }
    }

    func contains(_ peer: EnginePeer) -> Bool {
        if case .stories = self {
            if case .community = peer {
                return false
            }
            return true
        }
        switch peer {
        case .user, .secretChat:
            return self == .privateChats
        case .legacyGroup:
            return self == .groupChats
        case let .channel(channel):
            if case .broadcast = channel.info {
                return self == .channels
            } else {
                return self == .groupChats
            }
        case .community:
            return false
        }
    }
}

func effectiveCategorySound(_ sound: PeerMessageSound) -> PeerMessageSound {
    if sound == defaultCloudPeerNotificationSound {
        return .default
    }
    return sound
}

func removeNotificationExceptions(context: any AccountContextProtocol, category: NotificationSettingsCategory, peerIds: [PeerId]) {
    if case .stories = category {
        _ = context.engine.peers.removeCustomStoryNotificationSettings(peerIds: peerIds).start()
    } else {
        _ = context.engine.peers.removeCustomNotificationSettings(peerIds: peerIds).start()
    }
}

public struct NotificationException: Equatable {
    public let peer: EnginePeer
    public let settings: TelegramPeerNotificationSettings

    public static func ==(lhs: NotificationException, rhs: NotificationException) -> Bool {
        return lhs.peer == rhs.peer && lhs.settings.isEqual(to: rhs.settings)
    }

    func hasCustomSettings(for category: NotificationSettingsCategory) -> Bool {
        guard category.contains(peer) else {
            return false
        }
        if case .stories = category {
            let story = settings.storySettings
            return story.mute != .default || story.hideSender != .default
        }
        if case .default = settings.muteState {
            return settings.messageSound != .default
        }
        return true
    }
}

private struct CachedNotificationExceptions {
    var list: NotificationExceptionsList?
    var peerIds: [PeerId]
}

private let cachedNotificationExceptions = Atomic<[PeerId: CachedNotificationExceptions]>(value: [:])

public final class NotificationExceptionsContext {
    private let context: any AccountContextProtocol
    private let peerIds = ValuePromise<[PeerId]>([], ignoreRepeated: true)
    private let peerIdsValue = Atomic<[PeerId]>(value: [])
    private let serverList = Promise<NotificationExceptionsList?>(nil)
    private let loadedPromise = ValuePromise<Bool>(false, ignoreRepeated: true)
    private let disposable = MetaDisposable()
    private let accountPeerId: PeerId

    public init(context: any AccountContextProtocol) {
        self.context = context
        self.accountPeerId = context.account.peerId
        if let cached = cachedNotificationExceptions.with({ $0[context.account.peerId] }), let list = cached.list {
            self.serverList.set(.single(list))
            self.updatePeerIds { _ in cached.peerIds }
            self.loadedPromise.set(true)
        }
        self.disposable.set((context.engine.peers.notificationExceptionsList() |> deliverOnMainQueue).start(next: { [weak self] list in
            self?.apply(list)
        }))
    }

    private func apply(_ list: NotificationExceptionsList) {
        let ids = Array(list.settings.keys)
        self.serverList.set(.single(list))
        _ = cachedNotificationExceptions.modify { current in
            var current = current
            current[self.accountPeerId, default: CachedNotificationExceptions(list: nil, peerIds: [])].list = list
            return current
        }
        self.updatePeerIds { current in
            var current = current
            for id in ids where !current.contains(id) {
                current.append(id)
            }
            return current
        }
        self.loadedPromise.set(true)
    }

    deinit {
        disposable.dispose()
    }

    private func updatePeerIds(_ f: ([PeerId]) -> [PeerId]) {
        let peerIds = self.peerIdsValue.modify(f)
        _ = cachedNotificationExceptions.modify { current in
            var current = current
            current[self.accountPeerId, default: CachedNotificationExceptions(list: nil, peerIds: [])].peerIds = peerIds
            return current
        }
        self.peerIds.set(peerIds)
    }

    func add(_ peerId: PeerId) {
        self.updatePeerIds { current in
            return [peerId] + current.filter { $0 != peerId }
        }
    }

    func remove(_ peerIds: [PeerId]) {
        self.updatePeerIds { current in
            return current.filter { !peerIds.contains($0) }
        }
    }

    func removeAll() {
        self.remove(self.peerIdsValue.with { $0 })
    }

    var loaded: Signal<Bool, NoError> {
        return self.loadedPromise.get()
    }

    var exceptions: Signal<[NotificationException], NoError> {
        let engine = self.context.engine
        let postbox = self.context.account.postbox
        let accountPeerId = self.context.account.peerId
        let serverList = self.serverList.get()
        let visibility = HiddenChatsContext.context(for: self.context.account).visibility
        return self.peerIds.get() |> mapToSignal { peerIds -> Signal<[NotificationException], NoError> in
            if peerIds.isEmpty {
                return .single([])
            }
            let key: PostboxViewKey = .peerNotificationSettings(peerIds: Set(peerIds))
            let settings = postbox.combinedView(keys: [key]) |> map { view -> [PeerId: TelegramPeerNotificationSettings] in
                let values = (view.views[key] as? PeerNotificationSettingsView)?.notificationSettings ?? [:]
                var result: [PeerId: TelegramPeerNotificationSettings] = [:]
                for (peerId, value) in values {
                    if let value = value as? TelegramPeerNotificationSettings {
                        result[peerId] = value
                    }
                }
                return result
            }
            let peers = engine.data.subscribe(EngineDataMap(peerIds.map { TelegramEngine.EngineData.Item.Peer.Peer(id: $0) }))
            return combineLatest(settings, peers, serverList, visibility) |> map { settings, peers, serverList, visibility in
                var result: [NotificationException] = []
                for peerId in peerIds where peerId != accountPeerId && visibility.isVisible(peerId) {
                    guard let peer = peers[peerId].flatMap({ $0 }) ?? serverList?.peers[peerId], !peer.isDeleted else {
                        continue
                    }
                    if let value = settings[peerId] ?? serverList?.settings[peerId] {
                        result.append(NotificationException(peer: peer, settings: value))
                    }
                }
                return result
            }
        }
    }

    func exceptions(for category: NotificationSettingsCategory) -> Signal<[NotificationException], NoError> {
        return self.exceptions |> map { exceptions in
            return exceptions.filter { $0.hasCustomSettings(for: category) }.sorted(by: { lhs, rhs in
                return lhs.peer._asPeer().displayTitle.lowercased() < rhs.peer._asPeer().displayTitle.lowercased()
            })
        }
    }
}
