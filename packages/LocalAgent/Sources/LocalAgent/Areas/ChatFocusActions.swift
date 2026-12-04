import Foundation
import Localization
import Postbox
import SwiftSignalKit
import TelegramCore
import TelegramContext

public protocol LocalAgentChatFocusEnvironment: AnyObject {
    func openChat(_ chat: LocalAgentChat, atMessage id: Int32) -> Bool
    func messageId(in chat: LocalAgentChat, at timestamp: Int32) -> Int32?
}

public extension LocalAgentChatFocusEnvironment {
    func openChat(_ chat: LocalAgentChat, atMessage id: Int32) -> Bool {
        return false
    }

    func messageId(in chat: LocalAgentChat, at timestamp: Int32) -> Int32? {
        return nil
    }
}

extension LocalAgentActionDispatcher {
    func openChatTarget(_ params: [String: Any], chat: LocalAgentChat) -> Result<Int32?, LocalAgentActionError> {
        if params["message_id"] != nil {
            return messageId(params).map { Optional($0) }
        }
        guard let raw = params["date"] else {
            return .success(nil)
        }
        guard let date = LocalAgentActionDispatcher.localDay(raw) ?? LocalAgentActionDispatcher.instant(raw), date.timeIntervalSinceNow < 86_400 else {
            return .failure(.invalid("date is an ISO 8601 date or a unix time, not in the future, e.g. 2026-10-27"))
        }
        guard let id = environment.messageId(in: chat, at: LocalAgentActionDispatcher.unixTime(date)) else {
            return .failure(.failed(L.chatFocusActions.noMessagesAroundDate(chat.title)))
        }
        return .success(id)
    }
}

extension LocalAgentActionDispatcher {
    static func localDay(_ value: Any?) -> Date? {
        guard let text = string(value)?.trimmingCharacters(in: .whitespaces), text.count == 10 else {
            return nil
        }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = Calendar.current.timeZone
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.date(from: text)
    }
}

extension TelegramAgentEnvironment {
    func openChat(_ chat: LocalAgentChat, atMessage id: Int32) -> Bool {
        guard AppActions.isRegistered(.localAgentOpenChatAtMessage), let peerId = peerId(chat) else {
            return false
        }
        let context = self.context
        let messageId = MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: id)
        self.onMainAsync {
            AppActions.perform(.localAgentOpenChatAtMessage, context, messageId)
        }
        return true
    }

    func messageId(in chat: LocalAgentChat, at timestamp: Int32) -> Int32? {
        guard let peerId = peerId(chat) else {
            return nil
        }
        return wait(context.engine.messages.searchMessageIdByTimestamp(peerId: peerId, threadId: nil, timestamp: timestamp) |> take(1), timeout: 10).flatMap { $0?.id }
    }
}
