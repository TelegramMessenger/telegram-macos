import Cocoa
import TGUIKit
import SwiftSignalKit
import TelegramCore
import InAppSettings
import Localization
import TelegramContext
import TelegramUtils
import TelegramTheme
import FoundationUtils
import AlertsUI
import SoundEffects
import TelegramMediaUtils
import Postbox
import AppAnalytics
import LoomCore
import LoomTelegram

func uploadNotificationTone(context: any AccountContextProtocol, completion: @escaping(PeerMessageSound)->Void) {
    SettingsHooks.shared.openFilePanel(["m4a"], false, false, context.window) { files in
        if let files = files {
            let settings = NotificationSoundSettings.extract(from: context.appConfiguration)
            var signals:[Signal<NotificationSoundList.NotificationSound, UploadNotificationSoundError>] = []
            for file in files {
                if let data = try? Data(contentsOf: URL(fileURLWithPath: file)) {
                    if data.count < settings.maxSize {
                        signals.append(context.engine.peers.uploadNotificationSound(title: file.nsstring.lastPathComponent, data: data))
                    } else {
                        alert(for: context.window, info: L.notificationSound.tonesSizeError(String.prettySized(with: settings.maxSize)))
                    }
                }
            }
            if !signals.isEmpty {
                _ = showModalProgress(signal: combineLatest(signals), for: context.window).start(next: { values in
                    if let value = values.first {
                        completion(.cloud(fileId: value.file.fileId.id))
                    }
                }, error: { error in
                    alert(for: context.window, info: L.unscoped.unknownError)
                })
            }
        }
    }
}
func playNotificationTone(context: any AccountContextProtocol, sound: PeerMessageSound, list: [NotificationSoundList.NotificationSound]?) {
    guard sound != .default, sound != .none else {
        return
    }
    _ = fileNameForNotificationSound(postbox: context.account.postbox, sound: sound, defaultSound: nil, list: list).start(next: { resource in
        if let resource = resource {
            SoundEffectPlay.play(postbox: context.account.postbox, resource: resource)
        }
    })
}

public enum NotificationSoundLoomLibrary {
    struct Sounds {
        let tone: PeerMessageSound
        let cloud: [NotificationSoundList.NotificationSound]?
        let maxSavedCount: Int
    }

    public static func id(_ sound: PeerMessageSound) -> String {
        switch sound {
        case .none:
            return "none"
        case .`default`:
            return "default"
        case let .bundledClassic(id):
            return "classic.\(id)"
        case let .bundledModern(id):
            return "modern.\(id)"
        case let .cloud(id):
            return "cloud.\(id)"
        }
    }

    static func sound(_ id: String) -> PeerMessageSound? {
        let parts = id.split(separator: ".", maxSplits: 1).map(String.init)
        switch (parts.first, parts.count > 1 ? parts[1] : nil) {
        case ("default"?, nil):
            return .default
        case ("none"?, nil):
            return PeerMessageSound.none
        case ("modern"?, let value?):
            return Int32(value).map { .bundledModern(id: $0) }
        case ("classic"?, let value?):
            return Int32(value).map { .bundledClassic(id: $0) }
        case ("cloud"?, let value?):
            return Int64(value).map { .cloud(fileId: $0) }
        default:
            return nil
        }
    }

    static func make(context: any AccountContextProtocol, tone: Signal<PeerMessageSound, NoError>?, updateTone: ((PeerMessageSound) -> Void)?) -> LoomLibraries {
        final class Store {
            var tone: PeerMessageSound = .default
            var list: [NotificationSoundList.NotificationSound]?
        }
        let store = Store()
        let maxSavedCount = NotificationSoundSettings.extract(from: context.appConfiguration).maxSavedCount
        let toneSignal: Signal<PeerMessageSound, NoError> = tone ?? (appNotificationSettings(accountManager: context.sharedContext.accountManager) |> map { $0.tone })
        let sounds = combineLatest(queue: .mainQueue(), toneSignal, context.engine.peers.notificationSoundList()) |> map { tone, list -> Sounds in
            store.tone = tone
            store.list = list?.sounds
            return Sounds(tone: tone, cloud: list?.sounds, maxSavedCount: maxSavedCount)
        }
        let select: (PeerMessageSound) -> Void = { tone in
            playNotificationTone(context: context, sound: tone, list: store.list)
            let wasDisabled = store.tone == .none
            if wasDisabled != (tone == .none) {
                Analytics.shared.send(AnalyticsEvents.settingsChange(.notificationsSound(tone == .none ? .disabled : .enabled)))
            }
            if let updateTone = updateTone {
                updateTone(tone)
            } else {
                _ = updateInAppNotificationSettingsInteractively(accountManager: context.sharedContext.accountManager, { $0.withUpdatedTone(tone) }).start()
            }
        }
        return make(sounds: sounds, setTone: { value in
            sound(value).map(select)
        }, uploadTone: { reply in
            uploadNotificationTone(context: context, completion: { reply(id($0)) })
        }, removeTone: { value in
            guard let file = store.list?.first(where: { id(.cloud(fileId: $0.file.fileId.id)) == value })?.file else {
                return
            }
            _ = showModalProgress(signal: context.engine.peers.removeNotificationSound(file: .standalone(media: file)), for: context.window).start()
        })
    }

    static func make(sounds: Signal<Sounds, NoError>, setTone: @escaping (String) -> Void, uploadTone: @escaping (@escaping (String) -> Void) -> Void, removeTone: @escaping (String) -> Void) -> LoomLibraries {
        let libraries = LoomLibraries(LoomTelegramLibraries.declarations)
        libraries.implementSource("notifications.sounds") { _, _, update in
            let initial = Sounds(tone: .default, cloud: nil, maxSavedCount: 0)
            let disposable = (Signal<Sounds, NoError>.single(initial) |> then(sounds)).start(next: { value in
                let cloud: Value = value.cloud.map { sounds in
                    var records: [Int64: Value] = [:]
                    return .list(sounds.map { sound in
                        let file = sound.file
                        let fileId = file.fileId.id
                        if let record = records[fileId] {
                            return record
                        }
                        let name = file.fileName
                        let unnamedVoice = name?.isEmpty != false && file.isVoice
                        var fields: [String: Value] = ["id": .string(id(.cloud(fileId: fileId)))]
                        if unnamedVoice {
                            fields["isVoice"] = .bool(true)
                        } else if let name {
                            fields["fileStem"] = .string((name as NSString).deletingPathExtension)
                        }
                        let record: Value = .record(fields)
                        records[fileId] = record
                        return record
                    })
                } ?? .null
                update(.record([
                    "ready": .bool(true),
                    "tone": .string(id(value.tone)),
                    "maxSavedCount": .int(value.maxSavedCount),
                    "cloud": cloud,
                ]))
            })
            return { disposable.dispose() }
        }
        libraries.implementAction("notifications.setTone") { args, _ in
            setTone(args.first?.text ?? "")
        }
        libraries.implementAction("notifications.uploadTone") { args, call in
            let event = args.first?.text ?? ""
            uploadTone { value in
                call.send(event, [.string(value)])
            }
        }
        libraries.implementAction("notifications.removeTone") { args, _ in
            removeTone(args.first?.text ?? "")
        }
        return libraries
    }
}
