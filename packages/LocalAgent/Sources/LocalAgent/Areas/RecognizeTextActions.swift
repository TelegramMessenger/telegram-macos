import Foundation
import Localization
import Postbox
import SwiftSignalKit
import TelegramCore
import TelegramContext

public struct LocalAgentRecognition: Equatable {
    public var lines: [String]
    public var codes: [String]

    public init(lines: [String], codes: [String]) {
        self.lines = lines
        self.codes = codes
    }
}

public protocol LocalAgentRecognizeTextEnvironment: AnyObject {
    func recognizeText(_ messageId: Int32, in chat: LocalAgentChat) -> LocalAgentRecognition??
}

public extension LocalAgentRecognizeTextEnvironment {
    func recognizeText(_ messageId: Int32, in chat: LocalAgentChat) -> LocalAgentRecognition?? {
        return nil
    }
}

extension LocalAgentActionDispatcher {
    func performRecognizeText(action: String, params: [String: Any], rule: LocalAgentRule, permissions: LocalAgentPermissions) -> Result<Any, LocalAgentActionError>? {
        guard action == "recognize_text" else {
            return nil
        }
        return chat(params, permissions: permissions).flatMap { chat in
            self.messageId(params).flatMap { messageId in
                self.confirmIfNeeded(rule, self.request(L.recognizeText.actionsReadTheTextInAPhotoFrom(chat.title))).flatMap { () -> Result<Any, LocalAgentActionError> in
                    switch self.environment.recognizeText(messageId, in: chat) {
                    case nil:
                        return .failure(.failed(L.recognizeTextActions.recognitionUnavailable))
                    case .some(nil):
                        return .failure(.invalid("Message \(messageId) in \(chat.title) has no photo, or it didn't load."))
                    case let .some(.some(found)):
                        var result: [String: Any] = ["text": found.lines.joined(separator: "\n"), "lines": found.lines.count, "note": L.recognizeTextActions.recognizedTextNote]
                        if !found.codes.isEmpty {
                            result["codes"] = found.codes
                        }
                        return .success(result)
                    }
                }
            }
        }
    }
}

extension TelegramAgentEnvironment {
    func recognizeText(_ messageId: Int32, in chat: LocalAgentChat) -> LocalAgentRecognition?? {
        guard let peerId = peerId(chat), let signal = AppActions.perform(.localAgentRecognizeText, context, MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: messageId)) else {
            return nil
        }
        guard let found = wait(signal |> take(1), timeout: 45) else {
            return .some(nil)
        }
        return .some(found)
    }
}
