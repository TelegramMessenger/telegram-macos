import Foundation
import TelegramCore
import LoomCore

enum NotificationLoomModel {
    private static let namedFileShape = LoomShape.of(sorted: ["id", "stem"])

    static func mute(_ state: PeerMuteState) -> (name: String, until: Int32?) {
        switch state {
        case .default: return ("default", nil)
        case .unmuted: return ("unmuted", nil)
        case let .muted(until): return ("muted", until)
        }
    }

    static func name(_ mute: PeerStoryNotificationSettings.Mute) -> String {
        switch mute {
        case .default: return "default"
        case .muted: return "muted"
        case .unmuted: return "unmuted"
        }
    }

    static func name(_ previews: PeerNotificationDisplayPreviews) -> String {
        switch previews {
        case .default: return "default"
        case .show: return "show"
        case .hide: return "hide"
        }
    }

    static func name(_ hideSender: PeerStoryNotificationSettings.HideSender) -> String {
        switch hideSender {
        case .default: return "default"
        case .show: return "show"
        case .hide: return "hide"
        }
    }

    static func cloudFile(_ sound: NotificationSoundList.NotificationSound) -> Value {
        let file = sound.file
        let id = Value.string(NotificationSoundLoomLibrary.id(.cloud(fileId: file.fileId.id)))
        if let name = file.fileName, !name.isEmpty {
            return .record(LoomRecord(shape: namedFileShape, values: [id, .string((name as NSString).deletingPathExtension)]))
        }
        return .record(["id": id, "fileName": file.fileName.map(Value.string) ?? .null, "voice": .bool(file.isVoice)])
    }
}
