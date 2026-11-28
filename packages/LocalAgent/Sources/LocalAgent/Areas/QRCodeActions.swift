import Foundation
import Localization
import SwiftSignalKit

public protocol LocalAgentQRCodeEnvironment: AnyObject {
    func qrCode(_ link: String) -> Data?
}

public extension LocalAgentQRCodeEnvironment {
    func qrCode(_ link: String) -> Data? {
        return nil
    }
}

extension LocalAgentActionDispatcher {
    static func qrLink(_ raw: String) -> String? {
        let link = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !link.isEmpty, link.count <= 1500 else {
            return nil
        }
        let lower = link.lowercased()
        if lower.hasPrefix("https://") || lower.hasPrefix("http://") || lower.hasPrefix("tg://") || lower.hasPrefix("ton://") || lower.hasPrefix("mailto:") {
            return link
        }
        if lower.hasPrefix("t.me/") {
            return "https://" + link
        }
        if link.hasPrefix("@"), link.count > 1, !link.contains(" ") {
            return "https://t.me/" + link.dropFirst()
        }
        return nil
    }

    func performQRCode(action: String, params: [String: Any], rule: LocalAgentRule, permissions: LocalAgentPermissions) -> Result<Any, LocalAgentActionError>? {
        guard action == "qr_code" else {
            return nil
        }
        let link: String
        if let raw = LocalAgentActionDispatcher.string(params["link"]) {
            guard let value = LocalAgentActionDispatcher.qrLink(raw) else {
                return .failure(.invalid("link is an https://, t.me, tg:// or mailto: link, or an @username"))
            }
            link = value
        } else if let of = LocalAgentActionDispatcher.string(params["of"]) {
            switch chat(["chat": of], permissions: permissions) {
            case let .success(target):
                guard let username = target.username, !username.isEmpty else {
                    return .failure(.invalid("“\(target.title)” has no public username; pass link with an invite link instead (create_invite_link makes one)"))
                }
                link = "https://t.me/" + username
            case let .failure(error):
                return .failure(error)
            }
        } else {
            return .failure(.invalid("pass link, or of with a chat that has a username"))
        }
        let caption = LocalAgentActionDispatcher.string(params["caption"]).flatMap { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : $0 }
        if let caption, caption.count > 1024 {
            return .failure(.invalid("caption is at most 1024 characters"))
        }
        let topic = LocalAgentActionDispatcher.optionalInt(params["topic"]).map { Int64($0) }
        let destination = LocalAgentActionDispatcher.string(params["chat"]) ?? "me"
        return chat(["chat": destination], permissions: permissions).flatMap { target in
            guard let data = self.environment.qrCode(link) else {
                return .failure(.failed(L10n.qrCodeActionsCreateFailed))
            }
            let name = "qr.png"
            var stored: [String: Any] = ["as": LocalAgentFile.Kind.photo.rawValue]
            stored["caption"] = caption
            stored["topic"] = topic.map { Int($0) }
            let preview = AIAssistantRecord.IncomingFile(name: name, mimeType: "image/png", data: data)
            let confirmation = LocalAgentConfirmation(title: L10n.qrCodeActionsSendAQRCode, text: L10n.qrCodeActionsSendQRCodeInfo(link, target.title, caption.map { L10n.qrCodeActionsCaption($0) } ?? L10n.qrCodeActionsNothingIsSentUntilYouTapSend), actionTitle: L10n.qrCodeActionsSend, preview: preview, draft: LocalAgentConfirmation.Draft(chat: target.title, text: caption ?? "", peer: Int64(target.id), tool: "send_file", params: LocalAgentActionDispatcher.draftParams("send_file", stored, chat: target, name: name)))
            if self.handOff(rule, confirmation) {
                return .success(["drafted": name, "awaiting_user": true, "chat": target.json, "link": link, "note": LocalAgentActionDispatcher.handedOffNote])
            }
            return self.confirmIfNeeded(rule, confirmation).flatMap { () -> Result<Any, LocalAgentActionError> in
                if let error = self.environment.sendFile(LocalAgentFile(name: name, data: data, kind: .photo, mimeType: "image/png"), caption: caption, to: target, topic: topic) {
                    return .failure(.failed(error))
                }
                return .success(["sent": true, "chat": target.json, "link": link])
            }
        }
    }
}

extension TelegramAgentEnvironment {
    func qrCode(_ link: String) -> Data? {
        guard let hook = LocalAgentHooks.shared?.qrCode else {
            return nil
        }
        return wait(hook(link) |> take(1), timeout: 20).flatMap { $0 }
    }
}
