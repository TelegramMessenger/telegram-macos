import Cocoa
import TGUIKit
import SwiftSignalKit
import Postbox
import TelegramCore
import Localization
import HiddenChatHooks
import InputDataUI
import TelegramContext
import TelegramTheme
import TelegramUtils
import ShortPeerRow
import LoomCore
import LoomTelegram

enum StorageExceptionsLoomLibrary {
    private final class Store {
        var exceptions: [StorageCacheException] = []
    }

    static func make(context: any AccountContextProtocol, category: CacheStorageSettings.PeerStorageCategory) -> LoomLibraries {
        let libraries = LoomLibraries(LoomTelegramLibraries.declarations)
        let store = Store()

        func peerId(_ value: Value) -> PeerId? {
            (value.asInt.map { Int64($0) } ?? Int64(value.text)).map { PeerId($0) }
        }

        func update(_ f: @escaping (inout AccountSpecificCacheStorageSettings) -> Void) {
            _ = updateAccountSpecificCacheStorageSettingsInteractively(postbox: context.account.postbox, { settings in
                var settings = settings
                f(&settings)
                return settings
            }).start()
        }

        libraries.implementSource("storageExceptions.list") { _, call, update in
            let avatars = (call.origin as? NSView).flatMap { LoomScreenController.owner(of: $0) }.map { screen -> LoomPeerAvatars in
                if let avatars = screen.images as? LoomPeerAvatars { return avatars }
                let avatars = LoomPeerAvatars(account: context.account, fallback: screen.images)
                screen.images = avatars
                return avatars
            }
            let disposable = combineLatest(queue: .mainQueue(), exceptions(context: context), FeatureHiddenChatsHooks.context(for: context.account).visibility).start(next: { exceptions, visibility in
                let visible = exceptions.filter { visibility.isVisible($0.peer.peer.id) }
                store.exceptions = visible
                avatars?.update(visible.map { $0.peer.peer })
                update(.record(["ready": .bool(true), "items": .list(visible.map(record))]))
            })
            return { disposable.dispose() }
        }
        libraries.implementAction("storageExceptions.setTimeout") { args, _ in
            guard args.count > 1, let id = peerId(args[0]), let seconds = args[1].asInt else { return }
            let timeout = Int32(clamping: seconds)
            update { settings in
                if let index = settings.peerStorageTimeoutExceptions.firstIndex(where: { $0.key == id }) {
                    settings.peerStorageTimeoutExceptions[index] = .init(key: id, value: timeout)
                }
            }
        }
        libraries.implementAction("storageExceptions.remove") { args, _ in
            let ids = Set((args.first?.asList ?? []).compactMap(peerId))
            guard !ids.isEmpty else { return }
            update { settings in
                settings.peerStorageTimeoutExceptions.removeAll(where: { ids.contains($0.key) })
            }
        }
        libraries.implementAction("storageExceptions.add") { _, _ in
            if let modal = AppActions.perform(.dataUsageMakeAddExceptionModal, context, (category, store.exceptions, { peerIds in
                return updateAccountSpecificCacheStorageSettingsInteractively(postbox: context.account.postbox, { settings in
                    var settings = settings
                    for peerId in peerIds {
                        if let index = settings.peerStorageTimeoutExceptions.firstIndex(where: { $0.key == peerId }) {
                            settings.peerStorageTimeoutExceptions[index] = .init(key: peerId, value: .max)
                        } else {
                            settings.peerStorageTimeoutExceptions.insert(.init(key: peerId, value: .max), at: 0)
                        }
                    }
                    return settings
                }) |> deliverOnMainQueue |> ignoreValues
            })) ?? nil {
                showModal(with: modal, for: context.window)
            }
        }
        return libraries
    }

    static func exceptions(context: any AccountContextProtocol) -> Signal<[StorageCacheException], NoError> {
        let key: PostboxViewKey = .preferences(keys: Set([PreferencesKeys.accountSpecificCacheStorageSettings]))
        return context.account.postbox.combinedView(keys: [key])
        |> map { views -> AccountSpecificCacheStorageSettings in
            (views.views[key] as? PreferencesView)?.values[PreferencesKeys.accountSpecificCacheStorageSettings]?.get(AccountSpecificCacheStorageSettings.self) ?? .defaultSettings
        }
        |> mapToSignal { settings in
            context.account.postbox.transaction { transaction in
                settings.peerStorageTimeoutExceptions.compactMap { value in
                    transaction.getPeer(value.key).map { StorageCacheException(value: value.value, peer: PeerEquatable($0)) }
                }
            }
        }
    }

    static func record(_ exception: StorageCacheException) -> Value {
        let peer = exception.peer.peer
        return .record([
            "id": .string(String(peer.id.toInt64())),
            "title": .string(peer.displayTitle),
            "avatar": .string(LoomPeerAvatars.name(peer.id)),
            "kind": .string(kind(peer)),
            "timeout": .int(Int(exception.value)),
        ])
    }

    static func kind(_ peer: Peer) -> String {
        if peer.isUser {
            return "user"
        }
        if peer.isGroup || peer.isSupergroup || peer.isGigagroup {
            return "group"
        }
        if peer.isChannel {
            return "channel"
        }
        return ""
    }

    static func title(_ category: CacheStorageSettings.PeerStorageCategory) -> String {
        switch category {
        case .channels:
            return L.storageExceptions.titleChannel
        case .groups:
            return L.storageExceptions.titleGroup
        case .privateChats:
            return L.storageExceptions.titlePrivate
        case .stories:
            return L.storageExceptions.titleStories
        }
    }

    static func categoryName(_ category: CacheStorageSettings.PeerStorageCategory) -> String {
        switch category {
        case .privateChats:
            return "privateChats"
        case .groups:
            return "groups"
        case .channels:
            return "channels"
        case .stories:
            return "stories"
        }
    }
}
