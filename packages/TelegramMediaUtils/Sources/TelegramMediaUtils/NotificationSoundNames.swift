import Foundation
import Postbox
import TelegramCore
import SwiftSignalKit
import Localization
import TGUIKit

private var modernSoundsNamePaths: [String] {
    return [
        L.notificationsSound.note,
        L.notificationsSound.aurora,
        L.notificationsSound.bamboo,
        L.notificationsSound.chord,
        L.notificationsSound.circles,
        L.notificationsSound.complete,
        L.notificationsSound.hello,
        L.notificationsSound.input,
        L.notificationsSound.keys,
        L.notificationsSound.popcorn,
        L.notificationsSound.pulse,
        L.notificationsSound.synth
    ]
}

private var classicSoundNamePaths: [String] {
    return [
        L.notificationsSound.tritone,
        L.notificationsSound.tremolo,
        L.notificationsSound.alert,
        L.notificationsSound.bell,
        L.notificationsSound.calypso,
        L.notificationsSound.chime,
        L.notificationsSound.glass,
        L.notificationsSound.telegraph
    ]
}

private func soundName(sound: PeerMessageSound) -> String {
    switch sound {
        case .none:
            return L.notificationsSound.none
        case .default:
            return ""
        case let .bundledModern(id):
            let names = modernSoundsNamePaths
            if id >= 0 && Int(id) < names.count {
                return names[Int(id)]
            }
            return "Sound \(id)"
        case let .bundledClassic(id):
            let names = classicSoundNamePaths
            if id >= 0 && Int(id) < names.count {
                return names[Int(id)]
            }
            return "Sound \(id)"
    case let .cloud(fileId):
        return "Sound \(fileId)"
    }
}

public func localizedPeerNotificationSoundString(sound: PeerMessageSound, default: PeerMessageSound? = nil, list: [NotificationSoundList.NotificationSound]? = nil) -> String {
    switch sound.resolvingBuiltinCloudSound {
    case .`default`:
        if let defaultSound = `default` {
            let name = soundName(sound: defaultSound)
            let actualName: String
            if name.isEmpty {
                actualName = soundName(sound: .bundledModern(id: 0))
            } else {
                actualName = name
            }
            return L.peerInfo.notificationsDefaultSound(actualName)
        } else {
            return L.peerInfo.notificationsDefault
        }
    case let .cloud(fileId):
        if let list = list, let sound = list.first(where: { $0.file.fileId.id == fileId }) {
            if sound.file.fileName == nil || sound.file.fileName!.isEmpty, sound.file.isVoice {
                return L.notificationSound.toneVoice
            }
            return (sound.file.fileName ?? "#").nsstring.deletingPathExtension
        } else {
            return L.peerInfo.notificationsDefault
        }
    default:
        return soundName(sound: sound)
    }
}

public extension PeerMessageSound {
    /// TelegramCore decodes a stored bundled sound as the iOS cloud copy of it
    /// (`PeerMessageSound.decodeInline` → `getCloudSoundOrDefault`). macOS has no such
    /// cloud file, so turn it back into the bundled sound it stands for.
    var resolvingBuiltinCloudSound: PeerMessageSound {
        guard case let .cloud(fileId) = self, let (id, category) = getCloudLegacySound(id: fileId) else {
            return self
        }
        switch category {
        case .modern where (0 ..< 12).contains(id):
            return .bundledModern(id: id)
        case .classic where (0 ..< 8).contains(id):
            return .bundledClassic(id: id)
        default:
            return self
        }
    }
}

public func fileNameForNotificationSound(postbox: Postbox, sound: PeerMessageSound, defaultSound: PeerMessageSound?, list: [NotificationSoundList.NotificationSound]? = nil) -> Signal<TelegramMediaResource?, NoError> {
    switch sound.resolvingBuiltinCloudSound {
    case .none:
        return .single(nil)
    case .`default`:
        if let defaultSound = defaultSound {
            if case .default = defaultSound {
                return .single(SoundEffectPlay.resource(name: "100", type: "m4a"))
            } else {
                return fileNameForNotificationSound(postbox: postbox, sound: defaultSound, defaultSound: nil, list: list)
            }
        } else {
            return .single(LocalFileReferenceMediaResource(localFilePath: "default", randomId: arc4random64()))
        }
    case let .bundledModern(id):
        return .single(SoundEffectPlay.resource(name: "\(id + 100)", type: "m4a"))
    case let .bundledClassic(id):
        return .single(SoundEffectPlay.resource(name: "\(id + 2)", type: "m4a"))
    case let .cloud(fileId):
        if let list = list {
            if let file = list.first(where: { $0.file.fileId.id == fileId})?.file {
                _ = fetchedMediaResource(mediaBox: postbox.mediaBox, userLocation: .other, userContentType: .other, reference: .standalone(resource: file.resource), ranges: nil, statsCategory: .audio, reportResultStatus: true).start()
                return postbox.mediaBox.resourceData(id: file.resource.id) |> filter { $0.complete } |> take(1) |> map { _ in
                    return file.resource
                }
            }
        }
        return .single(nil)
    }
}
