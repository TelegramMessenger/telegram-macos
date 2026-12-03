import Cocoa
import TGUIKit
import SwiftSignalKit
import Postbox
import TelegramCore
import InAppSettings
import InputDataUI
import Localization
import TelegramContext
import TelegramUtils
import TelegramMediaUtils
import ShortPeerRow
import SelectPeersUI
import HiddenChats
import LoomCore
import LoomTelegram

enum NotificationCategoryLoomLibrary {
    private final class Store {
        var settings: GlobalNotificationSettingsSet = .defaultSettings
        var exceptions: [PeerId] = []
        var automatic: [PeerId] = []
        var peers: [PeerId: EnginePeer] = [:]
    }

    static func make(context: any AccountContextProtocol, category: NotificationSettingsCategory, exceptionsContext: NotificationExceptionsContext) -> LoomLibraries {
        let libraries = LoomLibraries(LoomTelegramLibraries.declarations)
        let store = Store()

        func peerId(_ value: Value?) -> PeerId? {
            guard let value else { return nil }
            return (value.asInt.map { Int64($0) } ?? Int64(value.text)).map { PeerId($0) }
        }

        func updateSettings(_ f: @escaping (inout MessageNotificationSettings) -> Void) {
            _ = updateGlobalNotificationSettingsInteractively(postbox: context.account.postbox, { settings in
                var settings = settings
                category.updateMessageSettings(&settings, f)
                return settings
            }).start()
        }

        func pushSound(tone: Signal<PeerMessageSound, NoError>, update: @escaping (PeerMessageSound) -> Void) {
            LoomScreens.open("settings.notificationsound", context: context, native: ["tone": tone, "updateTone": update], presentation: .push)
        }

        func showException(_ peer: EnginePeer, isNew: Bool, isAutomatic: Bool) {
            let state: [String: Value] = [
                "peer": .string(String(peer.id.toInt64())),
                "stories": .bool(category == .stories),
                "isNew": .bool(isNew),
                "automatic": .bool(isAutomatic),
            ]
            if let modal = LoomScreens.modal(
                "settings.notificationexception",
                context: context,
                state: state,
                native: ["peerId": peer.id, "category": category, "exceptionsContext": exceptionsContext]
            ) as? LoomModalController {
                modal.screen.titleText = peer._asPeer().displayTitle
                showModal(with: modal, for: context.window)
            }
        }

        libraries.implementSource("notifications.category") { _, call, update in
            let avatars = (call.origin as? NSView).flatMap { LoomScreenController.owner(of: $0) }.map { screen -> LoomPeerAvatars in
                if let avatars = screen.images as? LoomPeerAvatars { return avatars }
                let avatars = LoomPeerAvatars(account: context.account, fallback: screen.images)
                screen.images = avatars
                return avatars
            }
            let automaticPeers: Signal<[EnginePeer], NoError>
            if category == .stories {
                automaticPeers = combineLatest(context.engine.peers.recentPeers(), HiddenChatsContext.context(for: context.account).visibility) |> map { recentPeers, visibility in
                    guard case let .peers(peers) = recentPeers else {
                        return []
                    }
                    return peers.prefix(5).map(EnginePeer.init).filter { visibility.isVisible($0.id) }
                }
            } else {
                automaticPeers = .single([])
            }
            let disposable = combineLatest(queue: .mainQueue(), globalNotificationSettings(postbox: context.account.postbox), appNotificationSettings(accountManager: context.sharedContext.accountManager), context.engine.peers.notificationSoundList(), exceptionsContext.exceptions(for: category), exceptionsContext.loaded, automaticPeers).start(next: { settings, inApp, soundList, exceptions, loaded, automatic in
                store.settings = settings
                store.exceptions = exceptions.map { $0.peer.id }
                store.automatic = automatic.map { $0.id }
                var peers: [PeerId: EnginePeer] = [:]
                for exception in exceptions {
                    peers[exception.peer.id] = exception.peer
                }
                for peer in automatic {
                    peers[peer.id] = peer
                }
                store.peers = peers
                avatars?.update(peers.values.map { $0._asPeer() })
                update(record(category: category, settings: settings, inAppTone: inApp.tone, soundList: soundList, exceptions: exceptions, loaded: loaded, automatic: automatic))
            })
            return { disposable.dispose() }
        }
        libraries.implementAction("notifications.toggleCategory") { _, _ in
            updateSettings { settings in
                if category == .stories {
                    settings.storySettings.mute = settings.storySettings.mute == .unmuted ? .default : .unmuted
                } else {
                    settings.enabled = !settings.enabled
                }
            }
        }
        libraries.implementAction("notifications.toggleImportant") { _, _ in
            updateSettings { settings in
                settings.storySettings.mute = settings.storySettings.mute == .muted ? .default : .muted
            }
        }
        libraries.implementAction("notifications.toggleCategoryPreviews") { _, _ in
            updateSettings { settings in
                if category == .stories {
                    settings.storySettings.hideSender = settings.storySettings.hideSender == .hide ? .show : .hide
                } else {
                    settings.displayPreviews = !settings.displayPreviews
                }
            }
        }
        libraries.implementAction("notifications.categorySound") { _, _ in
            let tone: Signal<PeerMessageSound, NoError> = globalNotificationSettings(postbox: context.account.postbox) |> map { settings in
                let messageSettings = category.messageSettings(settings)
                return effectiveCategorySound(category == .stories ? messageSettings.storySettings.sound : messageSettings.sound)
            }
            pushSound(tone: tone, update: { sound in
                updateSettings { settings in
                    if category == .stories {
                        settings.storySettings.sound = sound
                    } else {
                        settings.sound = sound
                    }
                }
            })
        }
        libraries.implementAction("notifications.addException") { _, _ in
            let behavior = SelectChatsBehavior(settings: category.selectSettings, excludePeerIds: store.exceptions, limit: 1)
            _ = (selectModalPeers(window: context.window, context: context, title: L.notificationSettings.exceptionsAdd, behavior: behavior) |> deliverOnMainQueue).start(next: { peerIds in
                guard let peerId = peerIds.first else {
                    return
                }
                _ = (context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: peerId)) |> deliverOnMainQueue).start(next: { peer in
                    if let peer = peer {
                        showException(peer, isNew: true, isAutomatic: store.automatic.contains(peerId))
                    }
                })
            })
        }
        libraries.implementAction("notifications.editException") { args, _ in
            guard let id = peerId(args.first), let peer = store.peers[id] else { return }
            showException(peer, isNew: false, isAutomatic: args.count > 1 && args[1].isTruthy)
        }
        libraries.implementAction("notifications.muteException") { args, _ in
            guard let id = peerId(args.first), args.count > 1, let seconds = args[1].asInt else { return }
            _ = context.engine.peers.updatePeerMuteSetting(peerId: id, threadId: nil, muteInterval: Int32(clamping: seconds)).start()
        }
        libraries.implementAction("notifications.muteExceptionUntil") { args, _ in
            guard let id = peerId(args.first), args.count > 1, let timestamp = args[1].asInt else { return }
            let interval = Int32(clamping: timestamp - Int(Date().timeIntervalSince1970))
            if interval > 0 {
                _ = context.engine.peers.updatePeerMuteSetting(peerId: id, threadId: nil, muteInterval: interval).start()
            }
        }
        libraries.implementAction("notifications.setExceptionStories") { args, _ in
            guard let id = peerId(args.first), args.count > 1 else { return }
            exceptionsContext.add(id)
            _ = context.engine.peers.updatePeerStoriesMutedSetting(peerId: id, mute: args[1].isTruthy ? .muted : .unmuted).start()
        }
        libraries.implementAction("notifications.setExceptionSender") { args, _ in
            guard let id = peerId(args.first), args.count > 1 else { return }
            exceptionsContext.add(id)
            _ = context.engine.peers.updatePeerStoriesHideSenderSetting(peerId: id, hideSender: args[1].isTruthy ? .hide : .show).start()
        }
        libraries.implementAction("notifications.setExceptionPreviews") { args, _ in
            guard let id = peerId(args.first), args.count > 1 else { return }
            _ = context.engine.peers.updatePeerDisplayPreviewsSetting(peerId: id, threadId: nil, displayPreviews: args[1].isTruthy ? .show : .hide).start()
        }
        libraries.implementAction("notifications.exceptionSound") { args, _ in
            guard let id = peerId(args.first) else { return }
            exceptionsContext.add(id)
            let key: PostboxViewKey = .peerNotificationSettings(peerIds: Set([id]))
            let tone: Signal<PeerMessageSound, NoError> = context.account.postbox.combinedView(keys: [key]) |> map { view in
                let settings = ((view.views[key] as? PeerNotificationSettingsView)?.notificationSettings[id] as? TelegramPeerNotificationSettings) ?? .defaultSettings
                return category == .stories ? settings.storySettings.sound : settings.messageSound
            }
            pushSound(tone: tone, update: { sound in
                if category == .stories {
                    _ = context.engine.peers.updatePeerStorySoundInteractive(peerId: id, sound: sound).start()
                } else {
                    _ = context.engine.peers.updatePeerNotificationSoundInteractive(peerId: id, threadId: nil, sound: sound).start()
                }
            })
        }
        libraries.implementAction("notifications.removeExceptions") { args, _ in
            let ids = (args.first?.asList ?? []).compactMap { peerId($0) }
            guard !ids.isEmpty else { return }
            removeNotificationExceptions(context: context, category: category, peerIds: ids)
        }
        return libraries
    }

    private static func record(category: NotificationSettingsCategory, settings: GlobalNotificationSettingsSet, inAppTone: PeerMessageSound, soundList: NotificationSoundList?, exceptions: [NotificationException], loaded: Bool, automatic: [EnginePeer]) -> Value {
        let messageSettings = category.messageSettings(settings)
        let story = messageSettings.storySettings
        let previews = category == .stories ? story.hideSender != .hide : messageSettings.displayPreviews
        let sound = effectiveCategorySound(category == .stories ? story.sound : messageSettings.sound)
        let now = Int32(Date().timeIntervalSince1970)
        return .record([
            "ready": .bool(true),
            "loaded": .bool(loaded),
            "enabled": .bool(messageSettings.enabled),
            "storyMute": .string(name(story.mute)),
            "previews": .bool(previews),
            "sound": .string(localizedPeerNotificationSoundString(sound: sound, default: inAppTone, list: soundList?.sounds)),
            "exceptions": .list(exceptions.map { peerRecord($0.peer, settings: $0.settings, automatic: false, now: now) }),
            "automatic": .list(automatic.map { peerRecord($0, settings: .defaultSettings, automatic: true, now: now) }),
        ])
    }

    private static func peerRecord(_ peer: EnginePeer, settings: TelegramPeerNotificationSettings, automatic: Bool, now: Int32) -> Value {
        var mute = "default"
        var until: Int32 = 0
        switch settings.muteState {
        case .default:
            break
        case .unmuted:
            mute = "unmuted"
        case let .muted(value):
            mute = "muted"
            until = value
        }
        return .record([
            "id": .string(String(peer.id.toInt64())),
            "title": .string(peer._asPeer().displayTitle),
            "avatar": .string(LoomPeerAvatars.name(peer.id)),
            "automatic": .bool(automatic),
            "mute": .string(mute),
            "forever": .bool(mute == "muted" && until >= Int32.max - 1),
            "mutedNow": .bool(mute == "muted" && until > now),
            "until": .string(mute == "muted" && until > now ? stringForMediumDate(timestamp: until) : ""),
            "sound": .bool(settings.messageSound != .default),
            "previews": .string(name(settings.displayPreviews)),
            "hideSender": .string(name(settings.storySettings.hideSender)),
            "storyMute": .string(name(settings.storySettings.mute)),
        ])
    }

    private static func name(_ mute: PeerStoryNotificationSettings.Mute) -> String {
        switch mute {
        case .default:
            return "default"
        case .muted:
            return "muted"
        case .unmuted:
            return "unmuted"
        }
    }

    private static func name(_ previews: PeerNotificationDisplayPreviews) -> String {
        switch previews {
        case .default:
            return "default"
        case .show:
            return "show"
        case .hide:
            return "hide"
        }
    }

    private static func name(_ hideSender: PeerStoryNotificationSettings.HideSender) -> String {
        switch hideSender {
        case .default:
            return "default"
        case .show:
            return "show"
        case .hide:
            return "hide"
        }
    }
}
