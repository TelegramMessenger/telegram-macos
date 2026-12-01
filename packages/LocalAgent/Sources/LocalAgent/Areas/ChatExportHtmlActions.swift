import Foundation
import Localization
import Postbox
import SwiftSignalKit
import TelegramCore

public struct LocalAgentHtmlExport: Equatable {
    public let media: Bool
    public let sizeLimitMB: Int
    public let from: Int32?
    public let until: Int32?

    public init(media: Bool, sizeLimitMB: Int, from: Int32?, until: Int32?) {
        self.media = media
        self.sizeLimitMB = sizeLimitMB
        self.from = from
        self.until = until
    }
}

public protocol LocalAgentChatExportHtmlEnvironment: AnyObject {
    func exportChatHtml(_ chat: LocalAgentChat, _ export: LocalAgentHtmlExport) -> String?
}

public extension LocalAgentChatExportHtmlEnvironment {
    func exportChatHtml(_ chat: LocalAgentChat, _ export: LocalAgentHtmlExport) -> String? {
        return L10n.chatExportHtmlActionsExportUnavailable
    }
}

extension LocalAgentActionDispatcher {
    func performChatExportHtml(action: String, params: [String: Any], rule: LocalAgentRule, permissions: LocalAgentPermissions) -> Result<Any, LocalAgentActionError>? {
        guard action == "export_chat_html" else {
            return nil
        }
        return chat(params, permissions: permissions).flatMap { chat -> Result<Any, LocalAgentActionError> in
            guard chat.kind != .secret, chat.kind != .service else {
                return .failure(.invalid("“\(chat.title)” can't be exported"))
            }
            let media = params["media"] as? Bool ?? true
            let sizeLimit = LocalAgentActionDispatcher.optionalInt(params["size_limit_mb"]) ?? 100
            guard (1 ... 4000).contains(sizeLimit) else {
                return .failure(.invalid("size_limit_mb is 1 to 4000"))
            }
            if params["from_date"] != nil && LocalAgentActionDispatcher.localDay(params["from_date"]) == nil {
                return .failure(.invalid("from_date is a day like 2026-01-31"))
            }
            if params["until_date"] != nil && LocalAgentActionDispatcher.localDay(params["until_date"]) == nil {
                return .failure(.invalid("until_date is a day like 2026-01-31"))
            }
            let from = LocalAgentActionDispatcher.localDay(params["from_date"]).map { LocalAgentActionDispatcher.unixTime($0) }
            let until = LocalAgentActionDispatcher.localDay(params["until_date"]).map { Int32(clamping: Int(LocalAgentActionDispatcher.unixTime($0)) + 24 * 3600 - 1) }
            if let from, let until, from > until {
                return .failure(.invalid("from_date is after until_date"))
            }
            let export = LocalAgentHtmlExport(media: media, sizeLimitMB: sizeLimit, from: from, until: until)
            let what = media ? L10n.chatExportHtmlActionsWithMedia(sizeLimit) : L10n.chatExportHtmlActionsWithoutMedia
            let text = L10n.chatExportHtmlActionsExportHistory(chat.title, what)
            return self.confirmIfNeeded(rule, LocalAgentConfirmation(title: L10n.chatExportHtmlActionsExportChatTitle, text: text, actionTitle: L10n.chatExportHtmlActionsExportAction)).flatMap { () -> Result<Any, LocalAgentActionError> in
                if let error = self.environment.exportChatHtml(chat, export) {
                    return .failure(.failed(error))
                }
                return .success(["started": true, "chat": chat.json, "media": media, "note": L10n.chatExportHtmlActionsExportStartedNote])
            }
        }
    }
}

extension TelegramAgentEnvironment {
    func exportChatHtml(_ chat: LocalAgentChat, _ export: LocalAgentHtmlExport) -> String? {
        guard let hook = LocalAgentHooks.shared?.exportChatHtml, let peerId = peerId(chat) else {
            return L10n.chatExportHtmlActionsExportUnavailable
        }
        let context = self.context
        let title = chat.title
        self.onMainAsync {
            hook(context, peerId, title, export)
        }
        return nil
    }
}
