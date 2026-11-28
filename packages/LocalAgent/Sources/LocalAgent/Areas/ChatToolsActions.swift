import Foundation
import Localization
import Postbox
import SwiftSignalKit
import TelegramCore

public protocol LocalAgentChatToolsEnvironment: AnyObject {
    func reschedule(_ ids: [Int32], in chat: LocalAgentChat, at date: Int32) -> String?
    func pollOptions(_ id: Int32, in chat: LocalAgentChat) -> [String]?
    func pollVoters(_ id: Int32, in chat: LocalAgentChat, limit: Int) -> [String: Any]?
    func addPollOption(_ id: Int32, in chat: LocalAgentChat, text: String) -> String?
    func deletePollOption(_ id: Int32, in chat: LocalAgentChat, index: Int) -> String?
    func saveMedia(_ id: Int32, in chat: LocalAgentChat, as kind: String, remove: Bool) -> String?
    func deleteMemberMessages(_ member: LocalAgentChat, in chat: LocalAgentChat) -> String?
    func topicAction(_ topic: Int64, in chat: LocalAgentChat, action: String) -> String?
    func sendAsOptions(_ chat: LocalAgentChat) -> (current: String?, options: [(chat: LocalAgentChat, premium: Bool)])?
    func setSendAs(_ chat: LocalAgentChat, as identity: LocalAgentChat) -> String?
    func dismissChatBar(_ chat: LocalAgentChat) -> String?
    func chatBusinessBot(_ chat: LocalAgentChat) -> (bot: LocalAgentChat, paused: Bool)?
    func setChatBusinessBot(_ chat: LocalAgentChat, action: String) -> String?
}

public extension LocalAgentChatToolsEnvironment {
    func reschedule(_ ids: [Int32], in chat: LocalAgentChat, at date: Int32) -> String? {
        return "rescheduling is not supported here"
    }

    func pollOptions(_ id: Int32, in chat: LocalAgentChat) -> [String]? {
        return nil
    }

    func pollVoters(_ id: Int32, in chat: LocalAgentChat, limit: Int) -> [String: Any]? {
        return nil
    }

    func addPollOption(_ id: Int32, in chat: LocalAgentChat, text: String) -> String? {
        return "poll options are not supported here"
    }

    func deletePollOption(_ id: Int32, in chat: LocalAgentChat, index: Int) -> String? {
        return "poll options are not supported here"
    }

    func saveMedia(_ id: Int32, in chat: LocalAgentChat, as kind: String, remove: Bool) -> String? {
        return "saving GIFs and stickers is not supported here"
    }

    func deleteMemberMessages(_ member: LocalAgentChat, in chat: LocalAgentChat) -> String? {
        return "deleting a member's messages is not supported here"
    }

    func topicAction(_ topic: Int64, in chat: LocalAgentChat, action: String) -> String? {
        return "topics are not supported here"
    }

    func sendAsOptions(_ chat: LocalAgentChat) -> (current: String?, options: [(chat: LocalAgentChat, premium: Bool)])? {
        return nil
    }

    func setSendAs(_ chat: LocalAgentChat, as identity: LocalAgentChat) -> String? {
        return "sending as another identity is not supported here"
    }

    func dismissChatBar(_ chat: LocalAgentChat) -> String? {
        return "the chat bar is not supported here"
    }

    func chatBusinessBot(_ chat: LocalAgentChat) -> (bot: LocalAgentChat, paused: Bool)? {
        return nil
    }

    func setChatBusinessBot(_ chat: LocalAgentChat, action: String) -> String? {
        return "business chatbots are not supported here"
    }
}

extension LocalAgentActionDispatcher {
    func performChatTools(action: String, params: [String: Any], rule: LocalAgentRule, permissions: LocalAgentPermissions) -> Result<Any, LocalAgentActionError>? {
        switch action {
        case "poll_voters":
            return chat(params, permissions: permissions).flatMap { chat in
                self.messageId(params).flatMap { id -> Result<Any, LocalAgentActionError> in
                    let limit = LocalAgentActionDispatcher.int(params["limit"], default: 20, range: 0 ... 100)
                    guard let result = self.environment.pollVoters(id, in: chat, limit: limit) else {
                        return .failure(.invalid("message \(id) in “\(chat.title)” isn't a poll"))
                    }
                    return .success(result.merging(["chat": chat.json, "message_id": Int(id)]) { current, _ in current })
                }
            }
        case "poll_option":
            return chat(params, permissions: permissions).flatMap { chat in
                self.messageId(params).flatMap { id -> Result<Any, LocalAgentActionError> in
                    let add = LocalAgentActionDispatcher.string(params["add"]).flatMap { $0.isEmpty ? nil : $0 }
                    let remove = LocalAgentActionDispatcher.optionalInt(params["remove"])
                    guard (add == nil) != (remove == nil) else {
                        return .failure(.invalid("pass add (the new option's text) or remove (an option's number from 1)"))
                    }
                    if let add, add.count > 100 {
                        return .failure(.invalid("an option is at most 100 characters"))
                    }
                    guard let options = self.environment.pollOptions(id, in: chat) else {
                        return .failure(.invalid("message \(id) in “\(chat.title)” isn't a poll"))
                    }
                    if let remove {
                        guard remove >= 1, options.indices.contains(remove - 1) else {
                            return .failure(.invalid("remove is 1 to \(options.count)"))
                        }
                    }
                    let text = add.map { L10n.chatToolsActionsAddPoll($0, chat.title) } ?? L10n.chatToolsActionsRemovePoll(options[remove! - 1], chat.title)
                    return self.confirmIfNeeded(rule, LocalAgentConfirmation(title: add == nil ? L10n.chatToolsActionsRemoveOptionTitle : L10n.chatToolsActionsAddOptionTitle, text: text, actionTitle: add == nil ? L10n.chatToolsActionsRemoveAction : L10n.chatToolsActionsAddAction)).flatMap { () -> Result<Any, LocalAgentActionError> in
                        let error = add.map { self.environment.addPollOption(id, in: chat, text: $0) } ?? self.environment.deletePollOption(id, in: chat, index: remove! - 1)
                        if let error {
                            return .failure(.failed(error))
                        }
                        return .success(["chat": chat.json, "message_id": Int(id), "options": self.environment.pollOptions(id, in: chat) ?? options])
                    }
                }
            }
        case "save_media":
            return chat(params, permissions: permissions).flatMap { chat in
                self.messageId(params).flatMap { id -> Result<Any, LocalAgentActionError> in
                    let kind = LocalAgentActionDispatcher.string(params["as"])?.lowercased() ?? ""
                    guard kind == "gif" || kind == "sticker" else {
                        return .failure(.invalid("as is gif (saved GIFs) or sticker (favorite stickers)"))
                    }
                    let remove = params["remove"] as? Bool ?? false
                    let place = kind == "gif" ? "saved GIFs" : "favorite stickers"
                    return self.confirmIfNeeded(rule, self.request(remove ? L10n.chatToolsActionsRemove(kind, place) : L10n.chatToolsActionsAdd(kind, chat.title, place))).flatMap { () -> Result<Any, LocalAgentActionError> in
                        if let error = self.environment.saveMedia(id, in: chat, as: kind, remove: remove) {
                            return .failure(.failed(error))
                        }
                        return .success(["message_id": Int(id), remove ? "removed_from" : "saved_to": place])
                    }
                }
            }
        case "delete_member_messages":
            return administeredChat(params, permissions: permissions).flatMap { chat in
                self.chat(params, key: "user", permissions: permissions).flatMap { member -> Result<Any, LocalAgentActionError> in
                    guard chat.kind == .group else {
                        return .failure(.invalid("this works in groups"))
                    }
                    return self.confirmIfNeeded(rule, LocalAgentConfirmation(title: L10n.chatToolsActionsDeleteAllTheirMessagesTitle, text: L10n.chatToolsActionsDeleteMemberMessages(member.title, chat.title), actionTitle: L10n.chatToolsActionsDeleteAll)).flatMap { () -> Result<Any, LocalAgentActionError> in
                        if let error = self.environment.deleteMemberMessages(member, in: chat) {
                            return .failure(.failed(error))
                        }
                        return .success(["chat": chat.json, "deleted_messages_of": member.json])
                    }
                }
            }
        case "topic_action":
            return chat(params, permissions: permissions).flatMap { chat -> Result<Any, LocalAgentActionError> in
                guard let topic = self.topic(params), topic > 0 else {
                    return .failure(.invalid("topic is required; list_topics lists them"))
                }
                let operation = LocalAgentActionDispatcher.string(params["action"])?.lowercased() ?? ""
                guard ["pin", "unpin", "delete", "mark_read"].contains(operation) else {
                    return .failure(.invalid("action is pin, unpin, delete or mark_read"))
                }
                let confirmation: LocalAgentConfirmation
                switch operation {
                case "delete":
                    confirmation = LocalAgentConfirmation(title: L10n.chatToolsActionsDeleteTopicTitle, text: L10n.chatToolsActionsDeleteTopicAllMessagesEveryone(String(topic), chat.title), actionTitle: L10n.chatToolsActionsDeleteAction)
                case "mark_read":
                    confirmation = self.request(L10n.chatToolsActionsMarkTopicRead(String(topic), chat.title))
                default:
                    confirmation = self.request(L10n.chatToolsActionsTopic(operation, String(topic), chat.title))
                }
                return self.confirmIfNeeded(rule, confirmation).flatMap { () -> Result<Any, LocalAgentActionError> in
                    if let error = self.environment.topicAction(topic, in: chat, action: operation) {
                        return .failure(.failed(error))
                    }
                    return .success(["chat": chat.json, "topic": Int(topic), "done": operation])
                }
            }
        case "send_as":
            return chat(params, permissions: permissions).flatMap { chat -> Result<Any, LocalAgentActionError> in
                guard let found = self.environment.sendAsOptions(chat), !found.options.isEmpty else {
                    return .failure(.failed(L10n.chatToolsActionsSendAsSelfOnly(chat.title)))
                }
                let options = found.options.map { item -> [String: Any] in
                    var object = item.chat.json
                    if item.premium {
                        object["needs_premium"] = true
                    }
                    if item.chat.id == found.current {
                        object["current"] = true
                    }
                    return object
                }
                guard params["as"] != nil else {
                    return .success(["chat": chat.json, "send_as": options, "note": "send_as with as switches who your messages in this chat come from."])
                }
                let wanted = LocalAgentActionDispatcher.string(params["as"]).map { "\($0)".trimmingCharacters(in: .whitespacesAndNewlines).lowercased() } ?? "\(params["as"]!)"
                guard let match = found.options.first(where: { $0.chat.id == wanted || $0.chat.title.lowercased() == wanted || $0.chat.username.map { "@" + $0.lowercased() } == wanted || $0.chat.username?.lowercased() == wanted }) else {
                    return .failure(.invalid("as is one of: " + found.options.map(\.chat.title).joined(separator: ", ")))
                }
                return self.confirmIfNeeded(rule, LocalAgentConfirmation(title: L10n.chatToolsActionsSendTitle(match.chat.title), text: L10n.chatToolsActionsChangeSendAs(chat.title, match.chat.title), actionTitle: L10n.chatToolsActionsSwitchAction)).flatMap { () -> Result<Any, LocalAgentActionError> in
                    if let error = self.environment.setSendAs(chat, as: match.chat) {
                        return .failure(.failed(error))
                    }
                    return .success(["chat": chat.json, "send_as": match.chat.json])
                }
            }
        case "chat_business_bot":
            return chat(params, permissions: permissions).flatMap { chat -> Result<Any, LocalAgentActionError> in
                guard let current = self.environment.chatBusinessBot(chat) else {
                    return .failure(.invalid("No Business chatbot answers in “\(chat.title)”."))
                }
                let operation = LocalAgentActionDispatcher.string(params["action"])?.lowercased() ?? "status"
                guard ["status", "pause", "resume", "remove"].contains(operation) else {
                    return .failure(.invalid("action is status, pause, resume or remove"))
                }
                let state: [String: Any] = ["chat": chat.json, "bot": current.bot.json, "paused": current.paused]
                if operation == "status" || (operation == "pause") == current.paused && operation != "remove" {
                    return .success(state)
                }
                let text = operation == "remove" ? L10n.chatToolsActionsRemoveBusinessBot(current.bot.title, chat.title) : L10n.chatToolsActionsChangeBusinessBot(operation, current.bot.title, chat.title)
                return self.confirmIfNeeded(rule, LocalAgentConfirmation(title: operation == "remove" ? L10n.chatToolsActionsRemoveBotThisChatTitle : L10n.chatToolsActionsBotTitle(operation.capitalized), text: text, actionTitle: operation.capitalized)).flatMap { () -> Result<Any, LocalAgentActionError> in
                    if let error = self.environment.setChatBusinessBot(chat, action: operation) {
                        return .failure(.failed(error))
                    }
                    return .success(["chat": chat.json, "bot": current.bot.json, "done": operation])
                }
            }
        case "dismiss_chat_bar":
            return chat(params, permissions: permissions).flatMap { chat in
                self.confirmIfNeeded(rule, self.request(L10n.chatToolsActionsCloseAddContactReportBar(chat.title))).flatMap { () -> Result<Any, LocalAgentActionError> in
                    if let error = self.environment.dismissChatBar(chat) {
                        return .failure(.failed(error))
                    }
                    return .success(["chat": chat.json, "bar": "closed"])
                }
            }
        default:
            return nil
        }
    }
}

extension TelegramAgentEnvironment {
    private func message(_ id: MessageId) -> Message? {
        return wait(context.account.postbox.transaction { $0.getMessage(id) }).flatMap { $0 }
    }

    private func outcome<E>(_ signal: Signal<Never, E>, failed: String) -> String? {
        switch finish(signal, timeout: 20) {
        case .some(.none):
            return nil
        case .some(.some):
            return failed
        case .none:
            return L10n.chatToolsActionsAnswerTimedOut
        }
    }

    func reschedule(_ ids: [Int32], in chat: LocalAgentChat, at date: Int32) -> String? {
        guard let peerId = peerId(chat) else {
            return L10n.chatToolsActionsChatUnavailable
        }
        for id in ids {
            guard let message = message(MessageId(peerId: peerId, namespace: Namespaces.Message.ScheduledCloud, id: id)) else {
                return L10n.chatToolsActionsScheduledMessageMissing(Int(id))
            }
            let repeatPeriod = message.attributes.compactMap { $0 as? OutgoingScheduleInfoMessageAttribute }.first?.repeatPeriod
            let entities = message.attributes.compactMap { $0 as? TextEntitiesMessageAttribute }.first
            let signal = context.engine.messages.requestEditMessage(messageId: message.id, text: message.text, media: .keep, entities: entities, richText: nil, inlineStickers: message.associatedMedia, scheduleInfoAttribute: OutgoingScheduleInfoMessageAttribute(scheduleTime: date, repeatPeriod: repeatPeriod))
            switch finish(signal, timeout: 20) {
            case .some(.none):
                continue
            case .some(.some):
                return L10n.chatToolsActionsMoveMessageFailed(Int(id))
            case .none:
                return L10n.chatToolsActionsRescheduleTimedOut
            }
        }
        return nil
    }

    private func poll(_ id: Int32, in chat: LocalAgentChat) -> (MessageId, TelegramMediaPoll)? {
        guard let peerId = peerId(chat) else {
            return nil
        }
        let messageId = self.messageId(id, in: peerId)
        guard let poll = message(messageId)?.media.compactMap({ $0 as? TelegramMediaPoll }).first else {
            return nil
        }
        return (messageId, poll)
    }

    func pollOptions(_ id: Int32, in chat: LocalAgentChat) -> [String]? {
        return poll(id, in: chat)?.1.options.map(\.text)
    }

    func pollVoters(_ id: Int32, in chat: LocalAgentChat, limit: Int) -> [String: Any]? {
        guard let (messageId, poll) = poll(id, in: chat) else {
            return nil
        }
        let isPublic = poll.publicity == .public
        var voters: [Data: [LocalAgentChat]] = [:]
        if isPublic, limit > 0 {
            let results = context.engine.messages.pollResults(messageId: messageId, poll: poll)
            let loaded = results.state |> filter { state in
                !state.options.isEmpty && state.options.values.allSatisfy { $0.hasLoadedOnce }
            }
            if let state = wait(loaded |> take(1), timeout: 15) ?? wait(results.state |> take(1), timeout: 2) {
                for (option, value) in state.options {
                    voters[option] = value.peers.prefix(limit).compactMap { $0.peer.peer.map { self.chat(from: $0, unread: nil) } }
                }
            }
        }
        let counts = poll.results.voters ?? []
        let options: [[String: Any]] = poll.options.enumerated().map { index, option in
            let result = counts.first { $0.opaqueIdentifier == option.opaqueIdentifier }
            var entry: [String: Any] = ["number": index + 1, "text": option.text]
            if let count = result?.count {
                entry["votes"] = Int(count)
            }
            if result?.selected == true {
                entry["chosen_by_user"] = true
            }
            if result?.isCorrect == true {
                entry["correct"] = true
            }
            if let list = voters[option.opaqueIdentifier] {
                entry["voters"] = list.map(\.json)
            }
            return entry
        }
        var result: [String: Any] = ["question": poll.text, "anonymous": !isPublic, "closed": poll.isClosed, "options": options]
        if let total = poll.results.totalVoters {
            result["total_voters"] = Int(total)
        }
        if counts.isEmpty {
            result["note"] = L10n.chatToolsActionsPollResultsHidden
        }
        return result
    }

    func addPollOption(_ id: Int32, in chat: LocalAgentChat, text: String) -> String? {
        guard let (messageId, _) = poll(id, in: chat) else {
            return L10n.chatToolsActionsPollGone
        }
        return outcome(context.engine.messages.addPollOption(messageId: messageId, text: text), failed: L10n.chatToolsActionsAddPollOptionFailed)
    }

    func deletePollOption(_ id: Int32, in chat: LocalAgentChat, index: Int) -> String? {
        guard let (messageId, poll) = poll(id, in: chat), poll.options.indices.contains(index) else {
            return L10n.chatToolsActionsPollOptionGone
        }
        return outcome(context.engine.messages.deletePollOption(messageId: messageId, opaqueIdentifier: poll.options[index].opaqueIdentifier), failed: L10n.chatToolsActionsRemovePollOptionFailed)
    }

    func saveMedia(_ id: Int32, in chat: LocalAgentChat, as kind: String, remove: Bool) -> String? {
        guard let peerId = peerId(chat), let message = message(messageId(id, in: peerId)), let file = message.media.compactMap({ $0 as? TelegramMediaFile }).first else {
            return L10n.chatToolsActionsNoGifOrSticker
        }
        if kind == "gif" {
            guard file.isAnimated || file.isVideo else {
                return L10n.chatToolsActionsNotGif
            }
            let signal = remove ? removeSavedGif(postbox: context.account.postbox, mediaId: file.fileId) : addSavedGif(postbox: context.account.postbox, fileReference: .message(message: MessageReference(message), media: file))
            return wait(signal |> take(1), timeout: 15) == nil ? L10n.chatToolsActionsSaveTimedOut : nil
        }
        guard file.isSticker || file.isAnimatedSticker || file.isVideoSticker else {
            return L10n.chatToolsActionsNotSticker
        }
        if remove {
            return wait(removeSavedSticker(postbox: context.account.postbox, mediaId: file.fileId) |> take(1), timeout: 15) == nil ? L10n.chatToolsActionsRemoveTimedOut : nil
        }
        let signal = addSavedSticker(postbox: context.account.postbox, network: context.account.network, file: file) |> map { _ in true } |> `catch` { _ -> Signal<Bool, NoError> in .single(false) } |> then(.single(true))
        return wait(signal |> take(1), timeout: 15) == false ? L10n.chatToolsActionsAddStickerFailed : nil
    }

    func deleteMemberMessages(_ member: LocalAgentChat, in chat: LocalAgentChat) -> String? {
        guard let peerId = self.peerId(chat), let memberId = self.peerId(member) else {
            return L10n.chatToolsActionsChatUnavailable
        }
        return wait(context.engine.messages.clearAuthorHistory(peerId: peerId, memberId: memberId) |> take(1), timeout: 30) == nil ? L10n.chatToolsActionsDeleteTimedOut : nil
    }

    func topicAction(_ topic: Int64, in chat: LocalAgentChat, action: String) -> String? {
        guard let peerId = peerId(chat) else {
            return L10n.chatToolsActionsChatUnavailable
        }
        switch action {
        case "mark_read":
            return outcome(context.engine.messages.markForumThreadAsRead(peerId: peerId, threadId: topic), failed: L10n.chatToolsActionsMarkReadFailed)
        case "delete":
            return outcome(context.engine.peers.removeForumChannelThread(id: peerId, threadId: topic), failed: L10n.chatToolsActionsDeleteTopicFailed)
        default:
            guard let hooks = LocalAgentHooks.shared else {
                return L10n.chatToolsActionsTopicsUnavailable
            }
            let items = wait(hooks.forumTopics(context, peerId) |> filter { !$0.isEmpty }, timeout: 15) ?? []
            guard let item = items.first(where: { if case let .forum(id) = $0.id { return id == topic } else { return false } }) else {
                return L10n.chatToolsActionsTopicMissing(Int(topic))
            }
            var pinned = false
            if case let .forum(pinnedIndex, _, _, _, _) = item.index, case .index = pinnedIndex {
                pinned = true
            }
            if pinned == (action == "pin") {
                return nil
            }
            switch finish(context.engine.peers.toggleForumChannelTopicPinned(id: peerId, threadId: topic), timeout: 15) {
            case .some(.none):
                return nil
            case let .some(.some(error)):
                if case let .limitReached(count) = error {
                    return L10n.chatToolsActionsPinnedTopicLimitOther(Int(count))
                }
                return L10n.chatToolsActionsPinChangeFailed
            case .none:
                return L10n.chatToolsActionsAnswerTimedOut
            }
        }
    }

    func sendAsOptions(_ chat: LocalAgentChat) -> (current: String?, options: [(chat: LocalAgentChat, premium: Bool)])? {
        guard let peerId = peerId(chat), let peers = wait(context.engine.peers.sendAsAvailablePeers(peerId: peerId) |> take(1), timeout: 15) else {
            return nil
        }
        let current = wait(context.account.postbox.transaction { ($0.getPeerCachedData(peerId: peerId) as? CachedChannelData)?.sendAsPeerId }).flatMap { $0 }
        let options = peers.map { (chat: self.chat(from: $0.peer._asPeer(), unread: nil), premium: $0.isPremiumRequired) }
        return (String((current ?? context.peerId).toInt64()), options)
    }

    func setSendAs(_ chat: LocalAgentChat, as identity: LocalAgentChat) -> String? {
        guard let peerId = self.peerId(chat), let sendAs = self.peerId(identity) else {
            return L10n.chatToolsActionsChatUnavailable
        }
        return outcome(context.engine.peers.updatePeerSendAsPeer(peerId: peerId, sendAs: sendAs), failed: L10n.chatToolsActionsSendAsChangeFailed)
    }

    func dismissChatBar(_ chat: LocalAgentChat) -> String? {
        guard let peerId = peerId(chat) else {
            return L10n.chatToolsActionsChatUnavailable
        }
        return wait(context.engine.peers.dismissPeerStatusOptions(peerId: peerId) |> take(1), timeout: 15) == nil ? L10n.chatToolsActionsAnswerTimedOut : nil
    }

    func chatBusinessBot(_ chat: LocalAgentChat) -> (bot: LocalAgentChat, paused: Bool)? {
        guard let peerId = peerId(chat), let found = wait(context.account.postbox.transaction { transaction -> (Peer, Bool)? in
            guard let bot = (transaction.getPeerCachedData(peerId: peerId) as? CachedUserData)?.peerStatusSettings?.managingBot, let peer = transaction.getPeer(bot.id) else {
                return nil
            }
            return (peer, bot.isPaused)
        }).flatMap({ $0 }) else {
            return nil
        }
        return (self.chat(from: found.0, unread: nil), found.1)
    }

    func setChatBusinessBot(_ chat: LocalAgentChat, action: String) -> String? {
        guard let peerId = peerId(chat) else {
            return L10n.chatToolsActionsChatUnavailable
        }
        if action == "remove" {
            context.engine.peers.removeChatManagingBot(chatId: peerId)
        } else {
            context.engine.peers.toggleChatManagingBotIsPaused(chatId: peerId)
        }
        return nil
    }
}
