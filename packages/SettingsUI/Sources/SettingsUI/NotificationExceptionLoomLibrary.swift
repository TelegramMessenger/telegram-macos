import Cocoa
import TGUIKit
import SwiftSignalKit
import Postbox
import TelegramCore
import InAppSettings
import InputDataUI
import TelegramContext
import TelegramMediaUtils
import LoomCore
import LoomTelegram

enum NotificationExceptionLoomLibrary {
    private final class Store {
        var sounds: [NotificationSoundList.NotificationSound]?
    }

    static func make(context: any AccountContextProtocol, peerId: PeerId, category: NotificationSettingsCategory, exceptionsContext: NotificationExceptionsContext) -> LoomLibraries {
        let libraries = LoomLibraries(LoomTelegramLibraries.declarations)
        let store = Store()
        let isStories = category == .stories

        libraries.implementSource("notifications.exception") { _, _, update in
            let key: PostboxViewKey = .peerNotificationSettings(peerIds: Set([peerId]))
            let peerSettings = context.account.postbox.combinedView(keys: [key]) |> take(1) |> map { view in
                return ((view.views[key] as? PeerNotificationSettingsView)?.notificationSettings[peerId] as? TelegramPeerNotificationSettings) ?? .defaultSettings
            }
            let disposable = combineLatest(queue: .mainQueue(), peerSettings, globalNotificationSettings(postbox: context.account.postbox) |> take(1), appNotificationSettings(accountManager: context.sharedContext.accountManager) |> take(1), context.engine.peers.notificationSoundList()).start(next: { settings, global, inApp, soundList in
                store.sounds = soundList?.sounds
                let maxSaved = NotificationSoundSettings.extract(from: context.appConfiguration).maxSavedCount
                update(record(category: category, settings: settings, global: global, inAppTone: inApp.tone, sounds: soundList?.sounds, maxSaved: maxSaved))
            })
            return { disposable.dispose() }
        }
        libraries.implementAction("notifications.playTone") { args, _ in
            guard let sound = sound(args.first?.text) else { return }
            playNotificationTone(context: context, sound: sound, list: store.sounds)
        }
        libraries.implementAction("notifications.uploadTone") { args, call in
            let event = args.first?.text ?? ""
            uploadNotificationTone(context: context, completion: { sound in
                call.send(event, [.string(id(sound))])
            })
        }
        libraries.implementAction("notifications.removeTone") { args, _ in
            guard case let .cloud(fileId)? = sound(args.first?.text), let file = store.sounds?.first(where: { $0.file.fileId.id == fileId })?.file else { return }
            _ = showModalProgress(signal: context.engine.peers.removeNotificationSound(file: .standalone(media: file)), for: context.window).start()
        }
        libraries.implementAction("notifications.saveException") { args, _ in
            let mute = args.first?.text ?? ""
            let previews = args.count > 1 ? args[1].text : ""
            let tone = args.count > 2 ? sound(args[2].text) : nil
            if isStories {
                if !mute.isEmpty {
                    _ = context.engine.peers.updatePeerStoriesMutedSetting(peerId: peerId, mute: mute == "on" ? .unmuted : .muted).start()
                }
                if !previews.isEmpty {
                    _ = context.engine.peers.updatePeerStoriesHideSenderSetting(peerId: peerId, hideSender: previews == "on" ? .show : .hide).start()
                }
                if let tone {
                    _ = context.engine.peers.updatePeerStorySoundInteractive(peerId: peerId, sound: tone).start()
                }
            } else {
                if !mute.isEmpty {
                    _ = context.engine.peers.updatePeerMuteSetting(peerId: peerId, threadId: nil, muteInterval: mute == "on" ? 0 : Int32.max).start()
                }
                if !previews.isEmpty {
                    _ = context.engine.peers.updatePeerDisplayPreviewsSetting(peerId: peerId, threadId: nil, displayPreviews: previews == "on" ? .show : .hide).start()
                }
                if let tone {
                    _ = context.engine.peers.updatePeerNotificationSoundInteractive(peerId: peerId, threadId: nil, sound: tone).start()
                }
            }
            if !mute.isEmpty || !previews.isEmpty || tone != nil {
                exceptionsContext.add(peerId)
            }
        }
        libraries.implementAction("notifications.removeExceptions") { args, _ in
            let ids = (args.first?.asList ?? []).compactMap { Int64($0.text).map { PeerId($0) } }
            guard !ids.isEmpty else { return }
            removeNotificationExceptions(context: context, category: category, peerIds: ids)
        }
        return libraries
    }

    static func id(_ sound: PeerMessageSound) -> String {
        switch sound {
        case .none:
            return "none"
        case .`default`:
            return "default"
        case let .bundledModern(id):
            return "modern.\(id)"
        case let .bundledClassic(id):
            return "classic.\(id)"
        case let .cloud(fileId):
            return "cloud.\(fileId)"
        }
    }

    static func sound(_ id: String?) -> PeerMessageSound? {
        guard let id, !id.isEmpty else { return nil }
        switch id {
        case "none":
            return PeerMessageSound.none
        case "default":
            return .default
        default:
            let parts = id.split(separator: ".", maxSplits: 1)
            guard parts.count == 2 else { return nil }
            switch parts[0] {
            case "modern":
                return Int32(parts[1]).map { .bundledModern(id: $0) }
            case "classic":
                return Int32(parts[1]).map { .bundledClassic(id: $0) }
            case "cloud":
                return Int64(parts[1]).map { .cloud(fileId: $0) }
            default:
                return nil
            }
        }
    }

    private static func record(category: NotificationSettingsCategory, settings: TelegramPeerNotificationSettings, global: GlobalNotificationSettingsSet, inAppTone: PeerMessageSound, sounds: [NotificationSoundList.NotificationSound]?, maxSaved: Int) -> Value {
        let categorySettings = category.messageSettings(global)
        let mute: String
        let categoryMute: String
        let previews: String
        let categoryPreviews: Bool
        let current: PeerMessageSound
        let categorySound: PeerMessageSound
        if category == .stories {
            let story = categorySettings.storySettings
            mute = name(settings.storySettings.mute)
            categoryMute = name(story.mute)
            switch settings.storySettings.hideSender {
            case .default:
                previews = "default"
            case .show:
                previews = "on"
            case .hide:
                previews = "off"
            }
            categoryPreviews = story.hideSender != .hide
            current = settings.storySettings.sound
            categorySound = effectiveCategorySound(story.sound)
        } else {
            switch settings.muteState {
            case .default:
                mute = "default"
            case .unmuted:
                mute = "on"
            case let .muted(until):
                mute = until > Int32(Date().timeIntervalSince1970) ? "off" : "on"
            }
            categoryMute = categorySettings.enabled ? "on" : "off"
            switch settings.displayPreviews {
            case .default:
                previews = "default"
            case .show:
                previews = "on"
            case .hide:
                previews = "off"
            }
            categoryPreviews = categorySettings.displayPreviews
            current = settings.messageSound
            categorySound = effectiveCategorySound(categorySettings.sound)
        }
        let defaultSound = categorySound == .default ? inAppTone : categorySound
        func tone(_ sound: PeerMessageSound) -> Value {
            .record(["id": .string(id(sound)), "title": .string(localizedPeerNotificationSoundString(sound: sound, default: sound == .default ? defaultSound : nil, list: sounds))])
        }
        let modern: [PeerMessageSound] = [.default, .none] + (0 ..< 12).map { .bundledModern(id: Int32($0)) }
        let classic: [PeerMessageSound] = (0 ..< 8).map { .bundledClassic(id: Int32($0)) }
        return .record([
            "ready": .bool(true),
            "mute": .string(mute),
            "categoryMute": .string(categoryMute),
            "previews": .string(previews),
            "categoryPreviews": .bool(categoryPreviews),
            "sound": .string(id(current)),
            "soundsLoaded": .bool(sounds != nil),
            "canAdd": .bool((sounds?.count ?? 0) < maxSaved),
            "cloud": .list((sounds ?? []).map { tone(.cloud(fileId: $0.file.fileId.id)) }),
            "modern": .list(modern.map(tone)),
            "classic": .list(classic.map(tone)),
        ])
    }

    private static func name(_ mute: PeerStoryNotificationSettings.Mute) -> String {
        switch mute {
        case .default:
            return "default"
        case .unmuted:
            return "on"
        case .muted:
            return "off"
        }
    }
}
