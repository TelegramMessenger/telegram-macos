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
import FilePanels
import TelegramMediaUtils
import Postbox
import AppAnalytics
import LoomCore
import LoomTelegram

func uploadNotificationTone(context: any AccountContextProtocol, completion: @escaping(PeerMessageSound)->Void) {
    filePanel(with: ["m4a"], allowMultiple: false, for: context.window, completion: { files in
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
    })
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
    public struct Sound: Equatable {
        public let id: String
        public let title: String

        public init(id: String, title: String) {
            self.id = id
            self.title = title
        }
    }

    public struct Sounds: Equatable {
        public let tone: String
        public let cloud: [Sound]?
        public let canAdd: Bool

        public init(tone: String, cloud: [Sound]?, canAdd: Bool) {
            self.tone = tone
            self.cloud = cloud
            self.canAdd = canAdd
        }
    }

    private static let builtIn: [PeerMessageSound] = [.default, .none] + (0 ..< 12).map { .bundledModern(id: Int32($0)) } + (0 ..< 8).map { .bundledClassic(id: Int32($0)) }

    public static func id(_ sound: PeerMessageSound) -> String {
        switch sound.resolvingBuiltinCloudSound {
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

    public static func builtInTones() -> [Sound] {
        return builtIn.map { Sound(id: id($0), title: localizedPeerNotificationSoundString(sound: $0, default: nil)) }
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
            let cloud = list?.sounds.map { sound -> Sound in
                let value: PeerMessageSound = .cloud(fileId: sound.file.fileId.id)
                return Sound(id: id(value), title: localizedPeerNotificationSoundString(sound: value, default: nil, list: list?.sounds))
            }
            return Sounds(tone: id(tone), cloud: cloud, canAdd: list.map { $0.sounds.count < maxSavedCount } ?? true)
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

    public static func make(sounds: Signal<Sounds, NoError>, setTone: @escaping (String) -> Void, uploadTone: @escaping (@escaping (String) -> Void) -> Void, removeTone: @escaping (String) -> Void) -> LoomLibraries {
        let libraries = LoomLibraries(LoomTelegramLibraries.declarations)
        let tones = builtInTones().map { Value.record(["id": .string($0.id), "title": .string($0.title)]) }
        libraries.implementSource("notifications.sounds") { _, _, update in
            let initial = Sounds(tone: id(.default), cloud: nil, canAdd: true)
            let disposable = (Signal<Sounds, NoError>.single(initial) |> then(sounds)).start(next: { value in
                update(.record([
                    "ready": .bool(true),
                    "tone": .string(value.tone),
                    "listed": .bool(value.cloud != nil),
                    "canAdd": .bool(value.canAdd),
                    "cloud": .list((value.cloud ?? []).map { .record(["id": .string($0.id), "title": .string($0.title)]) }),
                    "tones": .list(tones),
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
