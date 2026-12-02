import Localization
import Foundation
import Postbox
import SwiftSignalKit
import TelegramCore
import TelegramContext

public struct LocalAgentNotificationSound: Equatable {
    public let id: Int64
    public let title: String
    public let duration: Int?

    public init(id: Int64, title: String, duration: Int?) {
        self.id = id
        self.title = title
        self.duration = duration
    }

    var json: [String: Any] {
        var object: [String: Any] = ["id": "\(id)", "title": title]
        if let duration {
            object["seconds"] = duration
        }
        return object
    }
}

public enum LocalAgentContactPhotoMode: String {
    case set
    case suggest
    case reset
}

public protocol LocalAgentSoundsEnvironment: AnyObject {
    func notificationSounds() -> [LocalAgentNotificationSound]?
    func saveNotificationSound(from messageId: Int32, in chat: LocalAgentChat) -> String?
    func uploadNotificationSound(_ file: LocalAgentFile) -> Result<LocalAgentNotificationSound, LocalAgentActionError>
    func deleteNotificationSound(_ id: Int64) -> String?
    func useNotificationSound(_ id: Int64, in chat: LocalAgentChat) -> String?
    func setContactPhoto(_ chat: LocalAgentChat, file: LocalAgentFile?, mode: LocalAgentContactPhotoMode) -> String?
}

public extension LocalAgentSoundsEnvironment {
    func notificationSounds() -> [LocalAgentNotificationSound]? {
        return nil
    }

    func saveNotificationSound(from messageId: Int32, in chat: LocalAgentChat) -> String? {
        return "notification sounds are not supported here"
    }

    func uploadNotificationSound(_ file: LocalAgentFile) -> Result<LocalAgentNotificationSound, LocalAgentActionError> {
        return .failure(.failed("notification sounds are not supported here"))
    }

    func deleteNotificationSound(_ id: Int64) -> String? {
        return "notification sounds are not supported here"
    }

    func useNotificationSound(_ id: Int64, in chat: LocalAgentChat) -> String? {
        return "notification sounds are not supported here"
    }

    func setContactPhoto(_ chat: LocalAgentChat, file: LocalAgentFile?, mode: LocalAgentContactPhotoMode) -> String? {
        return "contact photos are not supported here"
    }
}

extension LocalAgentActionDispatcher {
    func performSounds(action: String, params: [String: Any], rule: LocalAgentRule, permissions: LocalAgentPermissions) -> Result<Any, LocalAgentActionError>? {
        switch action {
        case "notification_sounds":
            let operation = LocalAgentActionDispatcher.string(params["action"])?.lowercased() ?? "list"
            guard ["list", "save", "upload", "delete", "use"].contains(operation) else {
                return .failure(.invalid("action is list, save, upload, delete or use"))
            }
            guard let sounds = environment.notificationSounds() else {
                return .failure(.failed(L.soundsActions.soundsLoadFailed))
            }
            func sound() -> Result<LocalAgentNotificationSound, LocalAgentActionError> {
                let wanted = LocalAgentActionDispatcher.string(params["sound"]).map { "\($0)".lowercased() } ?? ""
                guard let found = sounds.first(where: { "\($0.id)" == wanted || $0.title.lowercased() == wanted }) else {
                    return .failure(.invalid("sound is an id or title of: " + (sounds.isEmpty ? "none saved yet" : sounds.map(\.title).joined(separator: ", "))))
                }
                return .success(found)
            }
            switch operation {
            case "list":
                return confirmIfNeeded(rule, request(L.soundsActions.viewSounds)).flatMap { () -> Result<Any, LocalAgentActionError> in
                    .success(["sounds": sounds.map(\.json), "note": "use sets one for a chat; chat_settings notify_sound sets default or none. Save a short audio message with save, or upload a file from the VM."])
                }
            case "save":
                return chat(params, permissions: permissions).flatMap { chat in
                    self.messageId(params).flatMap { id -> Result<Any, LocalAgentActionError> in
                        self.confirmIfNeeded(rule, LocalAgentConfirmation(title: L.soundsActions.saveNotificationSoundTitle, text: L.soundsActions.saveSoundConfirmation(String(id), chat.title), actionTitle: L.soundsActions.save)).flatMap { () -> Result<Any, LocalAgentActionError> in
                            if let error = self.environment.saveNotificationSound(from: id, in: chat) {
                                return .failure(.failed(error))
                            }
                            return .success(["saved": true, "sounds": (self.environment.notificationSounds() ?? []).map(\.json)])
                        }
                    }
                }
            case "upload":
                guard let data = LocalAgentFileTransfer.bytes(params["data"]), !data.isEmpty else {
                    return .failure(.invalid("pass path to an MP3 or OGG file in your VM"))
                }
                guard data.count <= 1024 * 1024 else {
                    return .failure(.invalid("notification sounds are short; the file is at most 1 MB"))
                }
                let name = LocalAgentActionDispatcher.fileName(params["name"] ?? params["path"])
                let title = LocalAgentActionDispatcher.string(params["title"]) ?? (name as NSString).deletingPathExtension
                return confirmIfNeeded(rule, LocalAgentConfirmation(title: L.soundsActions.addNotificationSoundTitle, text: L.soundsActions.addSoundConfirmation(name, title), actionTitle: L.soundsActions.add)).flatMap { () -> Result<Any, LocalAgentActionError> in
                    self.environment.uploadNotificationSound(LocalAgentFile(name: title, data: data, kind: .audio)).map { ["sound": $0.json] as Any }
                }
            case "delete":
                return sound().flatMap { found in
                    self.confirmIfNeeded(rule, LocalAgentConfirmation(title: L.soundsActions.deleteNotificationSoundTitle, text: L.soundsActions.deleteSoundConfirmation(found.title), actionTitle: L.soundsActions.delete)).flatMap { () -> Result<Any, LocalAgentActionError> in
                        if let error = self.environment.deleteNotificationSound(found.id) {
                            return .failure(.failed(error))
                        }
                        return .success(["deleted": found.json])
                    }
                }
            default:
                return chat(params, permissions: permissions).flatMap { chat in
                    sound().flatMap { found in
                        self.confirmIfNeeded(rule, LocalAgentConfirmation(title: L.soundsActions.changeSoundTitle, text: L.soundsActions.changeSoundConfirmation(chat.title, found.title), actionTitle: L.soundsActions.change)).flatMap { () -> Result<Any, LocalAgentActionError> in
                            if let error = self.environment.useNotificationSound(found.id, in: chat) {
                                return .failure(.failed(error))
                            }
                            return .success(["chat": chat.json, "sound": found.json])
                        }
                    }
                }
            }
        case "contact_photo":
            return chat(params, permissions: permissions).flatMap { chat -> Result<Any, LocalAgentActionError> in
                guard chat.kind == .user else {
                    return .failure(.invalid("contact photos are for people"))
                }
                guard let mode = LocalAgentContactPhotoMode(rawValue: LocalAgentActionDispatcher.string(params["action"])?.lowercased() ?? "set") else {
                    return .failure(.invalid("action is set (only you see it), suggest (they can make it their photo) or reset"))
                }
                var file: LocalAgentFile?
                if mode != .reset {
                    guard let data = LocalAgentFileTransfer.bytes(params["data"]), !data.isEmpty else {
                        return .failure(.invalid("pass path to a JPEG or PNG in your VM"))
                    }
                    let name = LocalAgentActionDispatcher.fileName(params["name"] ?? params["path"])
                    guard LocalAgentFile.kind(for: name) == .photo, data.count <= 10 * 1024 * 1024 else {
                        return .failure(.invalid("a JPEG or PNG image up to 10 MB"))
                    }
                    file = LocalAgentFile(name: name, data: data, kind: .photo)
                }
                let text: String
                switch mode {
                case .set:
                    text = L.soundsActions.setContactPhoto(file!.name, chat.title)
                case .suggest:
                    text = L.soundsActions.suggestContactPhoto(file!.name, chat.title)
                case .reset:
                    text = L.soundsActions.removeContactPhoto(chat.title)
                }
                return self.confirmIfNeeded(rule, LocalAgentConfirmation(title: mode == .suggest ? L.soundsActions.suggestPhotoTitle : L.soundsActions.changeContactPhotoTitle, text: text, actionTitle: mode == .reset ? L.soundsActions.remove : (mode == .suggest ? L.soundsActions.suggest : L.soundsActions.`set`))).flatMap { () -> Result<Any, LocalAgentActionError> in
                    if let error = self.environment.setContactPhoto(chat, file: file, mode: mode) {
                        return .failure(.failed(error))
                    }
                    return .success(["chat": chat.json, "done": mode.rawValue])
                }
            }
        default:
            return nil
        }
    }
}

extension TelegramAgentEnvironment {
    func notificationSounds() -> [LocalAgentNotificationSound]? {
        guard let list = wait(context.engine.peers.notificationSoundList() |> filter { $0 != nil } |> take(1), timeout: 15).flatMap({ $0 }) else {
            return nil
        }
        return list.sounds.map { sound in
            let title = sound.file.fileName.map { ($0 as NSString).deletingPathExtension } ?? "Sound"
            return LocalAgentNotificationSound(id: sound.file.fileId.id, title: title, duration: sound.file.duration.map { Int($0) })
        }
    }

    func saveNotificationSound(from messageId: Int32, in chat: LocalAgentChat) -> String? {
        guard let peerId = peerId(chat), let message = wait(context.account.postbox.transaction { $0.getMessage(self.messageId(messageId, in: peerId)) }).flatMap({ $0 }) else {
            return L.soundsActions.messageNotFound(Int(messageId))
        }
        guard let file = message.media.compactMap({ $0 as? TelegramMediaFile }).first(where: { $0.isMusic || $0.isVoice || $0.mimeType.hasPrefix("audio/") }) else {
            return L.soundsActions.noAudio(Int(messageId))
        }
        switch finish(context.engine.peers.saveNotificationSound(file: .message(message: MessageReference(message), media: file)), timeout: 20) {
        case .some(.none):
            return nil
        case .some(.some):
            return L.soundsActions.soundRejected
        case .none:
            return L.soundsActions.responseTimeout
        }
    }

    func uploadNotificationSound(_ file: LocalAgentFile) -> Result<LocalAgentNotificationSound, LocalAgentActionError> {
        var uploaded: NotificationSoundList.NotificationSound?
        let signal = context.engine.peers.uploadNotificationSound(title: file.name, data: file.data) |> map { sound -> Void in
            uploaded = sound
        }
        switch finish(signal, timeout: 60) {
        case .some(.none):
            guard let sound = uploaded else {
                return .failure(.failed(L.soundsActions.soundNotReturned))
            }
            return .success(LocalAgentNotificationSound(id: sound.file.fileId.id, title: file.name, duration: sound.file.duration.map { Int($0) }))
        case .some(.some):
            return .failure(.failed(L.soundsActions.soundFileRejected))
        case .none:
            return .failure(.failed(L.soundsActions.uploadTimeout))
        }
    }

    func deleteNotificationSound(_ id: Int64) -> String? {
        switch finish(context.engine.peers.deleteNotificationSound(fileId: id), timeout: 20) {
        case .some(.none):
            return nil
        case .some(.some):
            return L.soundsActions.deleteFailed
        case .none:
            return L.soundsActions.responseTimeout
        }
    }

    func useNotificationSound(_ id: Int64, in chat: LocalAgentChat) -> String? {
        guard let peerId = peerId(chat) else {
            return L.soundsActions.chatUnavailable
        }
        return wait(context.engine.peers.updatePeerNotificationSoundInteractive(peerId: peerId, threadId: nil, sound: .cloud(fileId: id)) |> take(1), timeout: 15) == nil ? L.soundsActions.timeout : nil
    }

    func setContactPhoto(_ chat: LocalAgentChat, file: LocalAgentFile?, mode: LocalAgentContactPhotoMode) -> String? {
        guard AppActions.isRegistered(.localAgentSetContactPhoto) else {
            return L.soundsActions.contactPhotosUnavailable
        }
        guard let peerId = peerId(chat) else {
            return L.soundsActions.chatUnavailable
        }
        var path: String?
        if let file {
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent("agent-files/\(UUID().uuidString)", isDirectory: true)
            let url = folder.appendingPathComponent(file.name)
            do {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                try file.data.write(to: url)
            } catch {
                return L.soundsActions.stageImageFailed
            }
            DispatchQueue.global().asyncAfter(deadline: .now() + 600) {
                try? FileManager.default.removeItem(at: folder)
            }
            path = url.path
        }
        guard let signal = AppActions.perform(.localAgentSetContactPhoto, context, (peerId, path, mode == .suggest)) else {
            return L.soundsActions.contactPhotosUnavailable
        }
        switch wait(signal, timeout: 90) {
        case .some(true):
            return nil
        case .some(false):
            return L.soundsActions.photoChangeFailed
        case .none:
            return L.soundsActions.photoUploadTimeout
        }
    }
}
