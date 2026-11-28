import Foundation
import Localization
import Postbox
import SwiftSignalKit
import TelegramCore

public protocol LocalAgentViewerEnvironment: AnyObject {
    func openMedia(_ messageId: Int32, in chat: LocalAgentChat) -> Bool?
    func openQrStudio(_ chat: LocalAgentChat) -> Bool
}

public extension LocalAgentViewerEnvironment {
    func openMedia(_ messageId: Int32, in chat: LocalAgentChat) -> Bool? {
        return nil
    }

    func openQrStudio(_ chat: LocalAgentChat) -> Bool {
        return false
    }
}

extension LocalAgentActionDispatcher {
    func performViewer(action: String, params: [String: Any], rule: LocalAgentRule, permissions: LocalAgentPermissions) -> Result<Any, LocalAgentActionError>? {
        switch action {
        case "open_media":
            return chat(params, permissions: permissions).flatMap { chat in
                self.messageId(params).flatMap { messageId in
                    self.confirmIfNeeded(rule, self.request(L10n.viewerActionsOpenAPhotoOrVideoFromOnYourScreen(chat.title))).flatMap { () -> Result<Any, LocalAgentActionError> in
                        switch self.environment.openMedia(messageId, in: chat) {
                        case nil:
                            return .failure(.failed(L10n.viewerActionsTheMediaViewerCanTBeOpenedRightNow))
                        case false?:
                            return .failure(.invalid("Message \(messageId) in \(chat.title) has no photo or video."))
                        case true?:
                            return .success(["opened": true, "chat": chat.json, "message_id": Int(messageId)])
                        }
                    }
                }
            }
        case "open_qr_studio":
            return chat(params, permissions: permissions).flatMap { chat in
                self.confirmIfNeeded(rule, self.request(L10n.viewerActionsOpenTheQRCodeOfOnYourScreen(chat.title))).flatMap { () -> Result<Any, LocalAgentActionError> in
                    self.environment.openQrStudio(chat) ? .success(["opened": true, "chat": chat.json]) : .failure(.failed(L10n.viewerActionsTheQRStudioCanTBeOpenedRightNow))
                }
            }
        default:
            return nil
        }
    }
}

extension TelegramAgentEnvironment {
    func openMedia(_ messageId: Int32, in chat: LocalAgentChat) -> Bool? {
        guard let hook = LocalAgentHooks.shared?.openMedia, let peerId = peerId(chat) else {
            return nil
        }
        return wait(hook(context, MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: messageId)) |> take(1), timeout: 10)
    }

    func openQrStudio(_ chat: LocalAgentChat) -> Bool {
        guard let hook = LocalAgentHooks.shared?.openQrStudio, let peerId = peerId(chat) else {
            return false
        }
        let context = self.context
        self.onMainAsync {
            hook(context, peerId)
        }
        return true
    }
}
