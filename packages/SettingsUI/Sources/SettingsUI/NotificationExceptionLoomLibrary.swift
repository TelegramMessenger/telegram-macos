import Cocoa
import TGUIKit
import SwiftSignalKit
import Postbox
import TelegramCore
import InAppSettings
import InputDataUI
import TelegramContext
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
                call.send(event, [.string(NotificationSoundLoomLibrary.id(sound))])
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
        let mute = NotificationLoomModel.mute(settings.muteState)
        let isStories = category == .stories
        let cloud = sounds.map { sounds in
            var files: [Int64: Value] = [:]
            files.reserveCapacity(sounds.count)
            return Value.list(sounds.map { item in
                let id = item.file.fileId.id
                if let file = files[id] { return file }
                let file = NotificationLoomModel.cloudFile(item)
                files[id] = file
                return file
            })
        }
        return .record([
            "ready": .bool(true),
            "now": .int(Int(Date().timeIntervalSince1970)),
            "mute": .string(mute.name),
            "muteUntil": mute.until.map { .int(Int($0)) } ?? .null,
            "storyMute": .string(NotificationLoomModel.name(settings.storySettings.mute)),
            "enabled": .bool(categorySettings.enabled),
            "categoryStoryMute": .string(NotificationLoomModel.name(categorySettings.storySettings.mute)),
            "displayPreviews": .string(NotificationLoomModel.name(settings.displayPreviews)),
            "hideSender": .string(NotificationLoomModel.name(settings.storySettings.hideSender)),
            "categoryDisplayPreviews": .bool(categorySettings.displayPreviews),
            "categoryHideSender": .string(NotificationLoomModel.name(categorySettings.storySettings.hideSender)),
            "tone": .string(NotificationSoundLoomLibrary.id(isStories ? settings.storySettings.sound : settings.messageSound)),
            "categoryTone": .string(NotificationSoundLoomLibrary.id(isStories ? categorySettings.storySettings.sound : categorySettings.sound)),
            "defaultCloud": .string(NotificationSoundLoomLibrary.id(defaultCloudPeerNotificationSound)),
            "appTone": .string(NotificationSoundLoomLibrary.id(inAppTone)),
            "maxSaved": .int(maxSaved),
            "cloud": cloud ?? .null,
        ])
    }
}
