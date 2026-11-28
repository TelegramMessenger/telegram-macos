import Foundation
import Localization
import Postbox
import SwiftSignalKit
import TelegramCore

public protocol LocalAgentBotsEnvironment: AnyObject {
    func pressButton(_ messageId: Int32, in chat: LocalAgentChat, button: String) -> Result<[String: Any], LocalAgentActionError>
    func inlineQuery(bot: LocalAgentChat, query: String, chat: LocalAgentChat) -> Result<[[String: Any]], LocalAgentActionError>
    func sendInlineResult(bot: LocalAgentChat, query: String, resultId: String, to chat: LocalAgentChat) -> String?
    func botCommands(_ bot: LocalAgentChat) -> [(command: String, description: String)]?
    func startBot(_ bot: LocalAgentChat, payload: String?) -> Bool
}

public extension LocalAgentBotsEnvironment {
    func pressButton(_ messageId: Int32, in chat: LocalAgentChat, button: String) -> Result<[String: Any], LocalAgentActionError> {
        return .failure(.failed("buttons are not supported here"))
    }

    func inlineQuery(bot: LocalAgentChat, query: String, chat: LocalAgentChat) -> Result<[[String: Any]], LocalAgentActionError> {
        return .failure(.failed("inline bots are not supported here"))
    }

    func sendInlineResult(bot: LocalAgentChat, query: String, resultId: String, to chat: LocalAgentChat) -> String? {
        return "inline bots are not supported here"
    }

    func botCommands(_ bot: LocalAgentChat) -> [(command: String, description: String)]? {
        return nil
    }

    func startBot(_ bot: LocalAgentChat, payload: String?) -> Bool {
        return false
    }
}

extension LocalAgentActionDispatcher {
    func performBots(action: String, params: [String: Any], rule: LocalAgentRule, permissions: LocalAgentPermissions) -> Result<Any, LocalAgentActionError>? {
        switch action {
        case "press_button":
            return chat(params, permissions: permissions).flatMap { chat in
                self.messageId(params).flatMap { id in
                    guard let button = LocalAgentActionDispatcher.string(params["button"]) else {
                        return .failure(.invalid("button is required: its text or row:column"))
                    }
                    return self.confirmIfNeeded(rule, LocalAgentConfirmation(title: L10n.botsActionsPressAButton, text: L10n.botsActionsPressButton(button, chat.title), actionTitle: L10n.botsActionsPress)).flatMap {
                        self.environment.pressButton(id, in: chat, button: button).map { $0 }
                    }
                }
            }
        case "inline_query":
            return chat(params, key: "bot", permissions: permissions).flatMap { bot in
                guard bot.kind == .bot else {
                    return .failure(.invalid("bot must be an inline bot like @gif"))
                }
                let target: Result<LocalAgentChat, LocalAgentActionError> = params["chat"] == nil ? self.chat(["chat": "me"], permissions: permissions) : self.chat(params, permissions: permissions)
                return target.flatMap { chat in
                    let query = (params["query"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                    return self.confirmIfNeeded(rule, self.request(L10n.botsActionsInlineQuery(bot.title, query))).flatMap {
                        self.environment.inlineQuery(bot: bot, query: query, chat: chat).map { ["bot": bot.json, "query": query, "results": Array($0.prefix(20)), "note": "Send one with send_inline_result using its id."] }
                    }
                }
            }
        case "send_inline_result":
            return chat(params, key: "bot", permissions: permissions).flatMap { bot in
                self.chat(params, permissions: permissions).flatMap { chat in
                    guard let resultId = LocalAgentActionDispatcher.string(params["result_id"]) else {
                        return .failure(.invalid("result_id is required, from inline_query"))
                    }
                    let query = (params["query"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                    return self.confirmIfNeeded(rule, LocalAgentConfirmation(title: L10n.botsActionsSendAsYou, text: L10n.botsActionsSendInlineResult(bot.title, query, chat.title), actionTitle: L10n.botsActionsSend)).flatMap {
                        self.environment.sendInlineResult(bot: bot, query: query, resultId: resultId, to: chat).map { .failure(.failed($0)) } ?? .success(["sent": true, "chat": chat.json])
                    }
                }
            }
        case "bot_commands":
            return chat(params, permissions: permissions).flatMap { bot -> Result<Any, LocalAgentActionError> in
                guard bot.kind == .bot else {
                    return .failure(.invalid("\(bot.title) is not a bot"))
                }
                return self.confirmIfNeeded(rule, self.request(L10n.botsActionsSeeCommands(bot.title))).flatMap { () -> Result<Any, LocalAgentActionError> in
                    guard let commands = self.environment.botCommands(bot) else {
                        return .failure(.failed(L10n.botsActionsCommandsLoadFailed))
                    }
                    return .success(["bot": bot.json, "commands": commands.map { ["command": "/" + $0.command, "description": $0.description] }, "note": "Send a command with send_message; buttons in the bot's replies work with press_button."])
                }
            }
        case "start_bot":
            return chat(params, permissions: permissions).flatMap { bot -> Result<Any, LocalAgentActionError> in
                guard bot.kind == .bot else {
                    return .failure(.invalid("\(bot.title) is not a bot"))
                }
                let payload = LocalAgentActionDispatcher.string(params["parameter"])
                if let payload, payload.count > 64 || payload.contains(where: { !($0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_" || $0 == "-")) }) {
                    return .failure(.invalid("parameter is the start= part of a t.me/bot?start=... link: up to 64 letters, digits, _ and -"))
                }
                return self.confirmIfNeeded(rule, LocalAgentConfirmation(title: L10n.botsActionsStartTheBot, text: L10n.botsActionsStartBot(bot.title, payload.map { L10n.botsActionsStartPayload($0) } ?? ""), actionTitle: L10n.botsActionsStart)).flatMap { () -> Result<Any, LocalAgentActionError> in
                    guard self.environment.startBot(bot, payload: payload) else {
                        return .failure(.failed(L10n.botsActionsStartFailed(bot.title)))
                    }
                    var object: [String: Any] = ["bot": bot.json, "started": true, "note": "read_messages shows the bot's reply in a few seconds; press_button uses its buttons."]
                    if let payload {
                        object["parameter"] = payload
                    }
                    return .success(object)
                }
            }
        default:
            return nil
        }
    }
}

extension TelegramAgentEnvironment {
    func pressButton(_ id: Int32, in chat: LocalAgentChat, button: String) -> Result<[String: Any], LocalAgentActionError> {
        guard let message = loadMessage(id, in: chat), let markup = message.attributes.compactMap({ $0 as? ReplyMarkupMessageAttribute }).first, markup.flags.contains(.inline) else {
            return .failure(.failed(L10n.botsActionsNoButtons))
        }
        let rows = markup.rows.map { $0.buttons }
        var found: ReplyMarkupButton?
        let position = button.split(separator: ":").compactMap { Int($0) }
        if position.count == 2, rows.indices.contains(position[0]), rows[position[0]].indices.contains(position[1]) {
            found = rows[position[0]][position[1]]
        } else {
            found = rows.joined().first { $0.title == button } ?? rows.joined().first { $0.title.localizedCaseInsensitiveContains(button) }
        }
        guard let found else {
            return .failure(.invalid("No button “\(button)”. Buttons: \(rows.map { $0.map { $0.title }.joined(separator: " | ") }.joined(separator: " / "))"))
        }
        switch found.action {
        case let .url(url), let .urlAuth(url, _), let .openWebView(url, _):
            return .success(["button": found.title, "url": url, "note": "This button opens a link; nothing was sent."])
        case let .copyText(payload):
            return .success(["button": found.title, "text": payload])
        case let .callback(requiresPassword, data):
            if requiresPassword {
                return .failure(.failed(L10n.botsActionsPasswordRequired))
            }
            let signal = context.engine.messages.requestMessageActionCallback(messageId: message.id, isGame: false, password: nil, data: data) |> map(Optional.init) |> `catch` { _ in Signal<MessageActionCallbackResult?, NoError>.single(nil) }
            guard let result = wait(signal, timeout: 20) else {
                return .failure(.failed(L10n.botsActionsAnswerTimedOut))
            }
            switch result {
            case let .alert(text)?, let .toast(text)?:
                return .success(["button": found.title, "answer": text])
            case let .url(url)?:
                return .success(["button": found.title, "url": url])
            case .none?, nil:
                return .success(["button": found.title, "pressed": true, "note": "Read the chat again to see what the bot changed."])
            }
        default:
            return .failure(.failed(L10n.botsActionsUserOnlyButton(found.title)))
        }
    }

    func inlineQuery(bot: LocalAgentChat, query: String, chat: LocalAgentChat) -> Result<[[String: Any]], LocalAgentActionError> {
        guard let collection = inlineResults(bot: bot, query: query, chat: chat) else {
            return .failure(.failed(L10n.botsActionsInlineBotUnavailable(bot.title)))
        }
        return .success(collection.results.map { result in
            var object: [String: Any] = ["id": result.id, "type": result.type]
            if let title = result.title {
                object["title"] = title
            }
            if let description = result.description {
                object["description"] = description
            }
            return object
        })
    }

    func sendInlineResult(bot: LocalAgentChat, query: String, resultId: String, to chat: LocalAgentChat) -> String? {
        guard let botId = peerId(bot), let peerId = peerId(chat), let collection = inlineResults(bot: bot, query: query, chat: chat), let result = collection.results.first(where: { $0.id == resultId }) else {
            return L10n.botsActionsInlineResultGone
        }
        let sent = context.engine.messages.enqueueOutgoingMessageWithChatContextResult(to: peerId, threadId: nil, botId: botId, result: result, sendPaidMessageStars: nil)
        return sent ? nil : "could not send the result"
    }

    func botCommands(_ bot: LocalAgentChat) -> [(command: String, description: String)]? {
        guard let peerId = peerId(bot) else {
            return nil
        }
        _ = wait(context.engine.peers.fetchAndUpdateCachedPeerData(peerId: peerId), timeout: 15)
        return wait(context.engine.peers.peerCommands(id: peerId), timeout: 10).map { found in
            found.commands.map { (command: $0.command.text, description: $0.command.description) }
        }
    }

    func startBot(_ bot: LocalAgentChat, payload: String?) -> Bool {
        guard let peerId = peerId(bot) else {
            return false
        }
        return wait(context.engine.messages.requestStartBot(botPeerId: peerId, payload: payload) |> map { true } |> then(.single(true)), timeout: 20) ?? false
    }

    private func inlineResults(bot: LocalAgentChat, query: String, chat: LocalAgentChat) -> ChatContextResultCollection? {
        guard let botId = peerId(bot), let peerId = peerId(chat) else {
            return nil
        }
        let signal = context.engine.messages.requestChatContextResults(botId: botId, peerId: peerId, query: query, offset: "") |> map { $0?.results } |> `catch` { _ in Signal<ChatContextResultCollection?, NoError>.single(nil) }
        return wait(signal, timeout: 20).flatMap { $0 }
    }
}
