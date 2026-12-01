import Foundation
import Localization
import Postbox
import SwiftSignalKit
import TelegramCore

public enum LocalAgentDownloadStart: Equatable {
    case started(name: String, size: Int64?)
    case alreadyDownloaded(name: String)
    case noFile
}

public protocol LocalAgentDownloadStartEnvironment: AnyObject {
    func startDownload(_ messageId: Int32, in chat: LocalAgentChat) -> LocalAgentDownloadStart?
    func revealDownload(_ messageId: Int32, in chat: LocalAgentChat) -> Bool?
}

public extension LocalAgentDownloadStartEnvironment {
    func startDownload(_ messageId: Int32, in chat: LocalAgentChat) -> LocalAgentDownloadStart? {
        return nil
    }

    func revealDownload(_ messageId: Int32, in chat: LocalAgentChat) -> Bool? {
        return nil
    }
}

extension LocalAgentActionDispatcher {
    func performDownloadStart(action: String, params: [String: Any], rule: LocalAgentRule, permissions: LocalAgentPermissions) -> Result<Any, LocalAgentActionError>? {
        switch action {
        case "start_download":
            return chat(params, permissions: permissions).flatMap { chat in
                self.messageId(params).flatMap { messageId in
                    self.confirmIfNeeded(rule, self.request(L10n.downloadStartActionsDownloadFile(chat.title))).flatMap { () -> Result<Any, LocalAgentActionError> in
                        switch self.environment.startDownload(messageId, in: chat) {
                        case nil:
                            return .failure(.failed(L10n.downloadStartActionsStartUnavailable))
                        case .noFile?:
                            return .failure(.invalid("Message \(messageId) in \(chat.title) has no file to download."))
                        case let .alreadyDownloaded(name)?:
                            return .success(["state": "done", "name": name, "note": L10n.downloadStartActionsAlreadyDownloadedNote])
                        case let .started(name, size)?:
                            var result: [String: Any] = ["state": "downloading", "name": name, "note": L10n.downloadStartActionsDownloadingNote]
                            if let size {
                                result["size"] = Int(size)
                            }
                            return .success(result)
                        }
                    }
                }
            }
        case "reveal_download":
            return chat(params, permissions: permissions).flatMap { chat in
                self.messageId(params).flatMap { messageId in
                    self.confirmIfNeeded(rule, self.request(L10n.downloadStartActionsRevealFile(chat.title))).flatMap { () -> Result<Any, LocalAgentActionError> in
                        switch self.environment.revealDownload(messageId, in: chat) {
                        case nil:
                            return .failure(.failed(L10n.downloadStartActionsFinderUnavailable))
                        case false?:
                            return .failure(.failed(L10n.downloadStartActionsNotDownloaded))
                        case true?:
                            return .success(["revealed": true])
                        }
                    }
                }
            }
        default:
            return nil
        }
    }
}

extension TelegramAgentEnvironment {
    func startDownload(_ messageId: Int32, in chat: LocalAgentChat) -> LocalAgentDownloadStart? {
        guard let hook = LocalAgentHooks.shared?.startDownload, let peerId = peerId(chat) else {
            return nil
        }
        return wait(hook(context, MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: messageId)) |> take(1), timeout: 10)
    }

    func revealDownload(_ messageId: Int32, in chat: LocalAgentChat) -> Bool? {
        guard let hook = LocalAgentHooks.shared?.revealDownload, let peerId = peerId(chat) else {
            return nil
        }
        return wait(hook(context, MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: messageId)) |> take(1), timeout: 10)
    }
}
