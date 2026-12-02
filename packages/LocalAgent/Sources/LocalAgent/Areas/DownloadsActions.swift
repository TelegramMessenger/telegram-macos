import Foundation
import Localization
import Postbox
import SwiftSignalKit
import TelegramCore
import TelegramContext

public struct LocalAgentDownload {
    public var chat: LocalAgentChat?
    public var messageId: Int32
    public var name: String
    public var kind: String
    public var size: Int64
    public var date: Int32
    public var seen: Bool

    public init(chat: LocalAgentChat?, messageId: Int32, name: String, kind: String, size: Int64, date: Int32, seen: Bool = true) {
        self.chat = chat
        self.messageId = messageId
        self.name = name
        self.kind = kind
        self.size = size
        self.date = date
        self.seen = seen
    }
}

public enum LocalAgentDownloadCommand: String {
    case pause
    case resume
    case cancel
}

public struct LocalAgentActiveDownloadEntry {
    public let messageId: MessageId
    public let resourceId: String
    public let isPaused: Bool

    public init(messageId: MessageId, resourceId: String, isPaused: Bool) {
        self.messageId = messageId
        self.resourceId = resourceId
        self.isPaused = isPaused
    }
}

public struct LocalAgentActiveDownload {
    public var chat: LocalAgentChat?
    public var messageId: Int32
    public var name: String
    public var kind: String
    public var size: Int64?
    public var progress: Double
    public var isPaused: Bool

    public init(chat: LocalAgentChat?, messageId: Int32, name: String, kind: String, size: Int64?, progress: Double, isPaused: Bool) {
        self.chat = chat
        self.messageId = messageId
        self.name = name
        self.kind = kind
        self.size = size
        self.progress = progress
        self.isPaused = isPaused
    }
}

public protocol LocalAgentDownloadsEnvironment: AnyObject {
    func recentDownloads() -> [LocalAgentDownload]?
    func activeDownloads() -> [LocalAgentActiveDownload]?
    func controlDownload(chat: LocalAgentChat, messageId: Int32, command: LocalAgentDownloadCommand) -> Bool?
}

public extension LocalAgentDownloadsEnvironment {
    func recentDownloads() -> [LocalAgentDownload]? {
        return nil
    }

    func activeDownloads() -> [LocalAgentActiveDownload]? {
        return nil
    }

    func controlDownload(chat: LocalAgentChat, messageId: Int32, command: LocalAgentDownloadCommand) -> Bool? {
        return nil
    }
}

extension LocalAgentActionDispatcher {
    func performDownloads(action: String, params: [String: Any], rule: LocalAgentRule, permissions: LocalAgentPermissions) -> Result<Any, LocalAgentActionError>? {
        if action == "download_control" {
            return performDownloadControl(params: params, rule: rule, permissions: permissions)
        }
        guard action == "downloads" else {
            return nil
        }
        let limit = LocalAgentActionDispatcher.int(params["limit"], default: 30, range: 1 ... 100)
        return confirmIfNeeded(rule, request(L.downloads.actionsViewDownloads)).flatMap { () -> Result<Any, LocalAgentActionError> in
            guard let downloads = self.environment.recentDownloads() else {
                return .failure(.failed(L.downloadsActions.listLoadFailed))
            }
            let formatter = ISO8601DateFormatter()
            var hidden = 0
            let items = downloads.compactMap { item -> [String: Any]? in
                guard let chat = item.chat, !chat.isNeverAvailable, !permissions.isBlocked(chat) else {
                    hidden += 1
                    return nil
                }
                var object: [String: Any] = ["name": item.name, "kind": item.kind, "size": Int(item.size), "state": "done", "progress": 1, "chat": chat.json, "message_id": Int(item.messageId), "downloaded_at": formatter.string(from: Date(timeIntervalSince1970: TimeInterval(item.date)))]
                if !item.seen {
                    object["new"] = true
                }
                return object
            }
            let active = (self.environment.activeDownloads() ?? []).compactMap { item -> [String: Any]? in
                guard let chat = item.chat, !chat.isNeverAvailable, !permissions.isBlocked(chat) else {
                    hidden += 1
                    return nil
                }
                var object: [String: Any] = ["name": item.name, "kind": item.kind, "state": item.isPaused ? "paused" : "downloading", "progress": (item.progress * 100).rounded() / 100, "chat": chat.json, "message_id": Int(item.messageId)]
                if let size = item.size {
                    object["size"] = Int(size)
                }
                return object
            }
            var result: [String: Any] = ["count": items.count, "downloads": Array(items.prefix(limit)), "note": L.downloadsActions.finishedDownloadsNote]
            if !active.isEmpty {
                result["in_progress"] = Array(active.prefix(50))
            }
            if hidden > 0 {
                result["hidden"] = hidden
            }
            return .success(result)
        }
    }
}

extension LocalAgentActionDispatcher {
    func performDownloadControl(params: [String: Any], rule: LocalAgentRule, permissions: LocalAgentPermissions) -> Result<Any, LocalAgentActionError> {
        guard let raw = LocalAgentActionDispatcher.string(params["command"]), let command = LocalAgentDownloadCommand(rawValue: raw) else {
            return .failure(.invalid("command must be pause, resume or cancel"))
        }
        return chat(params, permissions: permissions).flatMap { chat in
            self.messageId(params).flatMap { messageId in
                self.confirmIfNeeded(rule, self.request(command == .cancel ? L.downloads.actionsCancelADownload : L.downloads.actionsADownload(command.rawValue))).flatMap { () -> Result<Any, LocalAgentActionError> in
                    switch self.environment.controlDownload(chat: chat, messageId: messageId, command: command) {
                    case nil:
                        return .failure(.failed(L.downloadsActions.changeUnavailable))
                    case false?:
                        return .failure(.failed(L.downloadsActions.downloadNotInProgress(Int(messageId), chat.title)))
                    case true?:
                        let state: String
                        switch command {
                        case .pause:
                            state = "paused"
                        case .resume:
                            state = "downloading"
                        case .cancel:
                            state = "cancelled"
                        }
                        return .success(["state": state])
                    }
                }
            }
        }
    }
}

extension TelegramAgentEnvironment {
    static func downloadKind(_ file: TelegramMediaFile?, message: Message) -> String {
        if let file {
            return file.isVoice ? "voice" : file.isInstantVideo ? "video_message" : file.isMusic ? "music" : file.isVideo ? "video" : "file"
        }
        return message.effectiveMedia.contains { $0 is TelegramMediaImage } ? "photo" : "file"
    }

    func activeDownloadEntries() -> [LocalAgentActiveDownloadEntry]? {
        guard let signal = AppActions.perform(.localAgentActiveDownloads, context) else {
            return nil
        }
        return wait(signal |> take(1), timeout: 10)
    }

    func activeDownloads() -> [LocalAgentActiveDownload]? {
        guard let entries = activeDownloadEntries() else {
            return nil
        }
        if entries.isEmpty {
            return []
        }
        guard let messages = wait(context.account.postbox.transaction { transaction -> [MessageId: Message] in
            var result: [MessageId: Message] = [:]
            for entry in entries {
                result[entry.messageId] = transaction.getMessage(entry.messageId)
            }
            return result
        }, timeout: 10) else {
            return nil
        }
        let mediaBox = context.account.postbox.mediaBox
        return entries.compactMap { entry in
            guard let message = messages[entry.messageId], self.agentCanSee(message.id.peerId) else {
                return nil
            }
            let files = message.effectiveMedia.compactMap { $0 as? TelegramMediaFile }
            let file = files.first { $0.resource.id.stringRepresentation == entry.resourceId } ?? files.first { $0.alternativeRepresentations.contains { $0.resource.id.stringRepresentation == entry.resourceId } } ?? files.first
            let kind = TelegramAgentEnvironment.downloadKind(file, message: message)
            let progress: Double
            switch file.flatMap({ wait(mediaBox.resourceStatus($0.resource) |> take(1), timeout: 2) }) {
            case let .Fetching(_, value)?, let .Paused(value)?, let .Remote(value)?:
                progress = Double(max(0, min(1, value)))
            case .Local?:
                progress = 1
            case nil:
                progress = 0
            }
            let chat = message.peers[message.id.peerId].map { self.chat(from: $0, unread: nil) }
            return LocalAgentActiveDownload(chat: chat, messageId: message.id.id, name: file?.fileName ?? kind, kind: kind, size: file?.size, progress: progress, isPaused: entry.isPaused)
        }
    }

    func controlDownload(chat: LocalAgentChat, messageId: Int32, command: LocalAgentDownloadCommand) -> Bool? {
        guard AppActions.isRegistered(.localAgentDownloadControl), let peerId = peerId(chat), let entries = activeDownloadEntries() else {
            return nil
        }
        let matching = entries.filter { $0.messageId.peerId == peerId && $0.messageId.id == messageId }
        guard !matching.isEmpty else {
            return false
        }
        for entry in matching {
            AppActions.perform(.localAgentDownloadControl, context, (entry.resourceId, command))
        }
        return true
    }

    func recentDownloads() -> [LocalAgentDownload]? {
        guard let items = wait(recentDownloadItems(postbox: context.account.postbox), timeout: 10) else {
            return nil
        }
        return items.filter { self.agentCanSee($0.message.id.peerId) }.map { item in
            let message = item.message
            let files = message.effectiveMedia.compactMap { $0 as? TelegramMediaFile }
            let file = files.first { $0.resource.id.stringRepresentation == item.resourceId || $0.alternativeRepresentations.contains { $0.resource.id.stringRepresentation == item.resourceId } } ?? files.first
            let kind = TelegramAgentEnvironment.downloadKind(file, message: message)
            let name = file?.fileName ?? kind
            let chat = message.peers[message.id.peerId].map { self.chat(from: $0, unread: nil) }
            return LocalAgentDownload(chat: chat, messageId: message.id.id, name: name, kind: kind, size: item.size, date: item.timestamp, seen: item.isSeen)
        }
    }
}
