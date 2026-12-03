import Localization
import Foundation
import Postbox
import SwiftSignalKit
import TelegramCore

public protocol LocalAgentHousekeepingEnvironment: AnyObject {
    func scheduledMessages(in chat: LocalAgentChat) -> [LocalAgentMessage]?
    func manageScheduled(_ ids: [Int32], in chat: LocalAgentChat, sendNow: Bool) -> String?
    func markUnread(_ chat: LocalAgentChat) -> Bool
    func setAutoDelete(_ chat: LocalAgentChat, seconds: Int) -> String?
    func unpinAll(in chat: LocalAgentChat, topic: Int64?) -> String?
    func markAllRead(folder: Int32?) -> Bool
    func clearHistory(_ chat: LocalAgentChat, forEveryone: Bool) -> Bool
}

public extension LocalAgentHousekeepingEnvironment {
    func scheduledMessages(in chat: LocalAgentChat) -> [LocalAgentMessage]? {
        return nil
    }

    func manageScheduled(_ ids: [Int32], in chat: LocalAgentChat, sendNow: Bool) -> String? {
        return "scheduled messages are not supported here"
    }

    func markUnread(_ chat: LocalAgentChat) -> Bool {
        return false
    }

    func setAutoDelete(_ chat: LocalAgentChat, seconds: Int) -> String? {
        return "auto-delete is not supported here"
    }

    func unpinAll(in chat: LocalAgentChat, topic: Int64?) -> String? {
        return "unpinning is not supported here"
    }

    func markAllRead(folder: Int32?) -> Bool {
        return false
    }

    func clearHistory(_ chat: LocalAgentChat, forEveryone: Bool) -> Bool {
        return false
    }
}

extension LocalAgentActionDispatcher {
    func performHousekeeping(action: String, params: [String: Any], rule: LocalAgentRule, permissions: LocalAgentPermissions) -> Result<Any, LocalAgentActionError>? {
        switch action {
        case "scheduled_messages":
            return chat(params, permissions: permissions).flatMap { chat in
                self.confirmIfNeeded(rule, self.request(L.housekeeping.actionsViewScheduledMessages(chat.title))).flatMap { () -> Result<Any, LocalAgentActionError> in
                    guard let messages = self.environment.scheduledMessages(in: chat) else {
                        return .failure(.failed(L.housekeeping.actionsScheduledMessagesLoadFailed))
                    }
                    let formatter = ISO8601DateFormatter()
                    return .success(["chat": chat.json, "scheduled": messages.map { message -> [String: Any] in
                        var item = message.json
                        item["send_at"] = formatter.string(from: Date(timeIntervalSince1970: TimeInterval(message.date)))
                        return item
                    }])
                }
            }
        case "manage_scheduled":
            let operation = params["action"] as? String ?? ""
            guard ["send_now", "cancel", "reschedule"].contains(operation) else {
                return .failure(.invalid("action is send_now, cancel or reschedule"))
            }
            return chat(params, permissions: permissions).flatMap { chat in
                self.messageIds(params).flatMap { ids in
                    if operation == "reschedule" {
                        guard let date = LocalAgentActionDispatcher.date(params["schedule_at"]) else {
                            return .failure(.invalid("reschedule needs schedule_at: an ISO 8601 date or unix time in the future"))
                        }
                        let when = ISO8601DateFormatter().string(from: Date(timeIntervalSince1970: TimeInterval(date)))
                        return self.confirmIfNeeded(rule, LocalAgentConfirmation(title: L.housekeeping.actionsRescheduleTitle, text: L.housekeeping.actionsRescheduleConfirmation(ids.count, chat.title, when), actionTitle: L.housekeeping.actionsReschedule)).flatMap {
                            self.environment.reschedule(ids, in: chat, at: date).map { .failure(.failed($0)) } ?? .success(["rescheduled": ids.map { Int($0) }, "scheduled_for": when])
                        }
                    }
                    let sendNow = operation == "send_now"
                    return self.confirmIfNeeded(rule, LocalAgentConfirmation(title: sendNow ? L.housekeeping.actionsSendNowTitle : L.housekeeping.actionsCancelScheduledMessagesTitle, text: sendNow ? L.housekeeping.actionsSendScheduled(ids.count, chat.title) : L.housekeeping.actionsCancelScheduled(ids.count, chat.title), actionTitle: sendNow ? L.housekeeping.actionsSend : L.housekeeping.actionsCancelMessages)).flatMap {
                        self.environment.manageScheduled(ids, in: chat, sendNow: sendNow).map { .failure(.failed($0)) } ?? .success([sendNow ? "sent" : "cancelled": ids.map { Int($0) }])
                    }
                }
            }
        case "mark_unread":
            return chat(params, permissions: permissions).flatMap { chat in
                self.confirmIfNeeded(rule, self.request(L.housekeeping.actionsMarkAsUnread(chat.title))).flatMap {
                    self.environment.markUnread(chat) ? .success(["unread": true, "chat": chat.json]) : .failure(.failed("could not mark the chat as unread"))
                }
            }
        case "auto_delete":
            guard let seconds = LocalAgentActionDispatcher.optionalInt(params["seconds"]), (0 ... 31_536_000).contains(seconds) else {
                return .failure(.invalid("seconds is 0 (off) to 31536000 (a year), e.g. 86400 for a day"))
            }
            return chat(params, permissions: permissions).flatMap { chat in
                let what = seconds == 0 ? L.housekeeping.actionsTurnOffAutoDelete : L.housekeeping.actionsAutoDeleteAfter(LocalAgentActionDispatcher.duration(seconds))
                return self.confirmIfNeeded(rule, LocalAgentConfirmation(title: L.housekeeping.actionsChangeAutoDeleteTitle, text: L.housekeeping.actionsAutoDeleteConfirmation(what, chat.title), actionTitle: L.housekeeping.actionsChange)).flatMap {
                    self.environment.setAutoDelete(chat, seconds: seconds).map { .failure(.failed($0)) } ?? .success(["chat": chat.json, "auto_delete_seconds": seconds])
                }
            }
        case "unpin_all":
            return chat(params, permissions: permissions).flatMap { chat in
                self.confirmIfNeeded(rule, LocalAgentConfirmation(title: L.housekeeping.actionsUnpinAllMessagesTitle, text: L.housekeeping.actionsUnpinAllConfirmation(chat.title), actionTitle: L.housekeeping.actionsUnpinAll)).flatMap {
                    self.environment.unpinAll(in: chat, topic: self.topic(params)).map { .failure(.failed($0)) } ?? .success(["unpinned_all": true, "chat": chat.json])
                }
            }
        case "mark_all_read":
            let scope: Result<LocalAgentFolder?, LocalAgentActionError> = params["folder"] == nil ? .success(nil) : folder(params).map { Optional($0) }
            return scope.flatMap { folder in
                self.confirmIfNeeded(rule, LocalAgentConfirmation(title: L.housekeeping.actionsMarkAllAsReadTitle, text: L.housekeeping.actionsMarkAsReadConfirmation(folder.map { L.housekeeping.actionsEveryChatIn($0.title) } ?? L.housekeeping.actionsEveryChat), actionTitle: L.housekeeping.actionsMarkAsRead)).flatMap {
                    self.environment.markAllRead(folder: folder?.id) ? .success(["read": true, "folder": folder?.title ?? "all"]) : .failure(.failed("could not mark the chats as read"))
                }
            }
        case "clear_history":
            return chat(params, permissions: permissions).flatMap { chat in
                let forEveryone = params["for_everyone"] as? Bool ?? false
                let confirmation = LocalAgentConfirmation(title: L.housekeeping.actionsClearHistoryTitle, text: L.housekeeping.actionsClearHistoryConfirmation(chat.title, forEveryone ? L.housekeeping.actionsForEveryone : L.housekeeping.actionsForYou), actionTitle: L.housekeeping.actionsClear)
                return self.confirmIfNeeded(rule, confirmation).flatMap {
                    self.environment.clearHistory(chat, forEveryone: forEveryone) ? .success(["cleared": chat.json, "for_everyone": forEveryone]) : .failure(.failed("could not clear the history"))
                }
            }
        default:
            return nil
        }
    }
}

extension TelegramAgentEnvironment {
    func scheduledMessages(in chat: LocalAgentChat) -> [LocalAgentMessage]? {
        guard let peerId = peerId(chat) else {
            return nil
        }
        let signal = context.account.viewTracker.scheduledMessagesViewForLocation(.peer(peerId: peerId, threadId: nil))
            |> filter { view, _, _ in !view.isLoading }
        guard let (view, _, _) = wait(signal, timeout: 15) else {
            return nil
        }
        return view.entries.map { localMessage($0.message, chatTitle: chat.title) }
    }

    func manageScheduled(_ ids: [Int32], in chat: LocalAgentChat, sendNow: Bool) -> String? {
        guard let peerId = peerId(chat) else {
            return "unknown chat"
        }
        let messageIds = ids.map { MessageId(peerId: peerId, namespace: Namespaces.Message.ScheduledCloud, id: $0) }
        if sendNow {
            for id in messageIds {
                guard finish(context.engine.messages.sendScheduledMessageNowInteractively(messageId: id)) != nil else {
                    return "sending timed out"
                }
            }
            return nil
        }
        return finish(context.engine.messages.deleteMessagesInteractively(messageIds: messageIds, type: .forEveryone)) == nil ? "cancelling timed out" : nil
    }

    func markUnread(_ chat: LocalAgentChat) -> Bool {
        guard let peerId = peerId(chat) else {
            return false
        }
        return finish(context.engine.messages.togglePeersUnreadMarkInteractively(peerIds: [peerId], setToValue: true)) != nil
    }

    func setAutoDelete(_ chat: LocalAgentChat, seconds: Int) -> String? {
        guard let peerId = peerId(chat) else {
            return "unknown chat"
        }
        switch finish(context.engine.peers.setChatMessageAutoremoveTimeoutInteractively(peerId: peerId, timeout: seconds == 0 ? nil : Int32(seconds)), timeout: 20) {
        case .some(.none):
            return nil
        case .some(.some):
            return L.housekeeping.actionsAutoDeletePermissionDenied
        case .none:
            return "changing auto-delete timed out"
        }
    }

    func unpinAll(in chat: LocalAgentChat, topic: Int64?) -> String? {
        guard let peerId = peerId(chat) else {
            return "unknown chat"
        }
        switch finish(context.engine.messages.requestUnpinAllMessages(peerId: peerId, threadId: topic), timeout: 20) {
        case .some(.none):
            return nil
        case .some(.some):
            return L.housekeeping.actionsUnpinPermissionDenied
        case .none:
            return "unpinning timed out"
        }
    }

    func markAllRead(folder: Int32?) -> Bool {
        guard let folder else {
            return wait(context.engine.messages.markAllChatsAsRead(), timeout: 30) != nil
        }
        guard let chats = chats(inFolder: folder, limit: 500) else {
            return false
        }
        for chat in chats where (chat.unread ?? 0) > 0 {
            _ = markRead(chat)
        }
        return true
    }

    func clearHistory(_ chat: LocalAgentChat, forEveryone: Bool) -> Bool {
        guard let peerId = peerId(chat) else {
            return false
        }
        return wait(context.engine.messages.clearHistoryInteractively(peerId: peerId, threadId: nil, type: forEveryone ? .forEveryone : .forLocalPeer), timeout: 30) != nil
    }
}
