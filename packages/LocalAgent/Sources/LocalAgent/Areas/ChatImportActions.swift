import Foundation
import Localization
import Postbox
import SwiftSignalKit
import TelegramCore

public protocol LocalAgentChatImportEnvironment: AnyObject {
    func checkChatImport(_ header: String, into chat: LocalAgentChat) -> Result<(kind: String, title: String?, warning: String?), LocalAgentActionError>
    func importChat(_ file: LocalAgentFile, into chat: LocalAgentChat) -> String?
}

public extension LocalAgentChatImportEnvironment {
    func checkChatImport(_ header: String, into chat: LocalAgentChat) -> Result<(kind: String, title: String?, warning: String?), LocalAgentActionError> {
        return .failure(.failed("importing chats is not supported here"))
    }

    func importChat(_ file: LocalAgentFile, into chat: LocalAgentChat) -> String? {
        return "importing chats is not supported here"
    }
}

extension LocalAgentActionDispatcher {
    func performChatImport(action: String, params: [String: Any], rule: LocalAgentRule, permissions: LocalAgentPermissions) -> Result<Any, LocalAgentActionError>? {
        guard action == "import_chat" else {
            return nil
        }
        return chat(params, permissions: permissions).flatMap { chat -> Result<Any, LocalAgentActionError> in
            guard chat.kind == .user || chat.kind == .group else {
                return .failure(.invalid("chats import into a person's chat or a group you manage"))
            }
            guard let data = LocalAgentFileTransfer.bytes(params["data"]), !data.isEmpty else {
                return .failure(.invalid("pass path to the exported chat text file in your VM, e.g. WhatsApp's _chat.txt"))
            }
            guard let text = String(data: data, encoding: .utf8) else {
                return .failure(.invalid("the export is a UTF-8 text file"))
            }
            let header = text.split(separator: "\n", maxSplits: 100, omittingEmptySubsequences: false).prefix(100).joined(separator: "\n")
            return self.environment.checkChatImport(header, into: chat).flatMap { info -> Result<Any, LocalAgentActionError> in
                if info.kind == "private" && chat.kind != .user {
                    return .failure(.invalid("that export is a one-to-one chat; import it into the person's chat"))
                }
                if info.kind == "group" && chat.kind != .group {
                    return .failure(.invalid("that export is a group chat; import it into a group you manage"))
                }
                let lines = text.split(separator: "\n").count
                let text = L.chatImportActions.importHistory(info.title.map { "“\($0)”" } ?? L.chatImportActions.exportedChat, lines, chat.title) + (info.warning.map { "\n\n" + $0 } ?? "")
                return self.confirmIfNeeded(rule, LocalAgentConfirmation(title: L.chatImportActions.importChatTitle, text: text, actionTitle: L.chatImportActions.importAction)).flatMap { () -> Result<Any, LocalAgentActionError> in
                    if let error = self.environment.importChat(LocalAgentFile(name: LocalAgentActionDispatcher.fileName(params["name"] ?? params["path"]), data: data, kind: .document), into: chat) {
                        return .failure(.failed(error))
                    }
                    return .success(["chat": chat.json, "imported": true, "note": "Telegram adds the messages over the next minutes; media files aren't imported."])
                }
            }
        }
    }
}

extension TelegramAgentEnvironment {
    func checkChatImport(_ header: String, into chat: LocalAgentChat) -> Result<(kind: String, title: String?, warning: String?), LocalAgentActionError> {
        guard let peerId = peerId(chat) else {
            return .failure(.failed(L.chatImport.actionsChatUnavailable))
        }
        let importer = context.engine.historyImport
        let parsed: Signal<TelegramEngine.HistoryImport.ParsedInfo?, NoError> = importer.getInfo(header: header) |> map { Optional($0) } |> `catch` { _ in .single(nil) }
        guard let info = wait(parsed, timeout: 20) else {
            return .failure(.failed(L.chatImport.actionsAnswerTimedOut))
        }
        let kind: String
        let title: String?
        switch info {
        case let .privateChat(value):
            (kind, title) = ("private", value)
        case let .group(value):
            (kind, title) = ("group", value)
        case let .unknown(value):
            (kind, title) = ("unknown", value)
        case .none:
            return .failure(.invalid(L.chatImport.actionsUnrecognizedExport))
        }
        let check = importer.checkPeerImport(peerId: peerId) |> map { result -> Result<String?, LocalAgentActionError> in
            switch result {
            case .allowed:
                return .success(nil)
            case let .alert(text):
                return .success(text)
            }
        } |> `catch` { error -> Signal<Result<String?, LocalAgentActionError>, NoError> in
            switch error {
            case .chatAdminRequired:
                return .single(.failure(.failed(L.chatImport.actionsAdminRequired(chat.title))))
            case .invalidChatType:
                return .single(.failure(.failed(L.chatImport.actionsImportUnavailable(chat.title))))
            case .userBlocked:
                return .single(.failure(.failed(L.chatImport.actionsBlocked(chat.title))))
            case .limitExceeded:
                return .single(.failure(.failed(L.chatImport.actionsImportRateLimit)))
            case .notMutualContact:
                return .single(.failure(.failed(L.chatImport.actionsMutualContactsRequired)))
            case .generic:
                return .single(.failure(.failed(L.chatImport.actionsImportDenied)))
            }
        }
        guard let allowed = wait(check, timeout: 20) else {
            return .failure(.failed(L.chatImport.actionsAnswerTimedOut))
        }
        return allowed.map { (kind, title, $0) }
    }

    func importChat(_ file: LocalAgentFile, into chat: LocalAgentChat) -> String? {
        guard let peerId = peerId(chat) else {
            return L.chatImport.actionsChatUnavailable
        }
        let importer = context.engine.historyImport
        let temp = TempBox.shared.tempFile(fileName: file.name.isEmpty ? "_chat.txt" : file.name)
        do {
            try file.data.write(to: URL(fileURLWithPath: temp.path))
        } catch {
            return L.chatImport.actionsStageExportFailed
        }
        let run = importer.initSession(peerId: peerId, file: temp, mediaCount: 0)
            |> mapError { _ in TelegramEngine.HistoryImport.StartImportError.generic }
            |> mapToSignal { session in importer.startImport(session: session) }
        let outcome = finish(run, timeout: 120)
        TempBox.shared.dispose(temp)
        switch outcome {
        case .some(.none):
            return nil
        case .some(.some):
            return L.chatImport.actionsImportFailed
        case .none:
            return L.chatImport.actionsImportTimedOut
        }
    }
}
