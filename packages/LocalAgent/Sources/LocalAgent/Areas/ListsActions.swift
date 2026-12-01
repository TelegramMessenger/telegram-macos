import Localization
import Foundation
import Postbox
import SwiftSignalKit
import TelegramCore

public struct LocalAgentChecklist {
    public let title: String
    public let items: [String]
    public let othersCanAdd: Bool
    public let othersCanComplete: Bool

    public init(title: String, items: [String], othersCanAdd: Bool, othersCanComplete: Bool) {
        self.title = title
        self.items = items
        self.othersCanAdd = othersCanAdd
        self.othersCanComplete = othersCanComplete
    }
}

public struct LocalAgentSavedTag {
    public let emoji: String
    public let title: String?
    public let count: Int

    public init(emoji: String, title: String?, count: Int) {
        self.emoji = emoji
        self.title = title
        self.count = count
    }

    var json: [String: Any] {
        var object: [String: Any] = ["emoji": emoji, "messages": count]
        if let title {
            object["title"] = title
        }
        return object
    }
}

public protocol LocalAgentListsEnvironment: AnyObject {
    func sendChecklist(_ checklist: LocalAgentChecklist, to chat: LocalAgentChat, topic: Int64?) -> Bool
    func updateChecklist(_ messageId: Int32, in chat: LocalAgentChat, done: [Int], undone: [Int], add: [String]) -> Result<[String: Any], LocalAgentActionError>
    func closePoll(_ messageId: Int32, in chat: LocalAgentChat) -> String?
    func savedTags() -> [LocalAgentSavedTag]?
    func nameSavedTag(emoji: String, title: String?) -> String?
}

public extension LocalAgentListsEnvironment {
    func sendChecklist(_ checklist: LocalAgentChecklist, to chat: LocalAgentChat, topic: Int64?) -> Bool {
        return false
    }

    func updateChecklist(_ messageId: Int32, in chat: LocalAgentChat, done: [Int], undone: [Int], add: [String]) -> Result<[String: Any], LocalAgentActionError> {
        return .failure(.failed("checklists are not supported here"))
    }

    func closePoll(_ messageId: Int32, in chat: LocalAgentChat) -> String? {
        return "polls can't be closed here"
    }

    func savedTags() -> [LocalAgentSavedTag]? {
        return nil
    }

    func nameSavedTag(emoji: String, title: String?) -> String? {
        return "tags are not supported here"
    }
}

extension LocalAgentActionDispatcher {
    static func strings(_ value: Any?) -> [String] {
        return (value as? [Any] ?? []).compactMap { ($0 as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
    }

    static func indexes(_ value: Any?) -> [Int] {
        return (value as? [Any] ?? []).compactMap { optionalInt($0) }
    }

    func performLists(action: String, params: [String: Any], rule: LocalAgentRule, permissions: LocalAgentPermissions) -> Result<Any, LocalAgentActionError>? {
        switch action {
        case "send_checklist":
            return chat(params, permissions: permissions).flatMap { chat in
                guard let title = LocalAgentActionDispatcher.string(params["title"]) else {
                    return .failure(.invalid("title is required"))
                }
                let items = LocalAgentActionDispatcher.strings(params["items"])
                guard (1 ... 30).contains(items.count) else {
                    return .failure(.invalid("items must list 1 to 30 tasks"))
                }
                let checklist = LocalAgentChecklist(title: title, items: items, othersCanAdd: params["others_can_add"] as? Bool ?? false, othersCanComplete: params["others_can_complete"] as? Bool ?? true)
                return self.confirmIfNeeded(rule, LocalAgentConfirmation(title: L10n.listsActionsSendAsYouTitle, text: L10n.listsActionsSendChecklistConfirmationOther(items.count, title, chat.title), actionTitle: L10n.listsActionsSend)).flatMap { () -> Result<Any, LocalAgentActionError> in
                    guard self.environment.sendChecklist(checklist, to: chat, topic: LocalAgentActionDispatcher.optionalInt(params["topic"]).map { Int64($0) }) else {
                        return .failure(.failed(L10n.listsActionsSendChecklistFailed))
                    }
                    return .success(["sent": title, "tasks": items.count, "chat": chat.json, "note": "update_checklist ticks tasks by their index (0 is the first)."])
                }
            }
        case "update_checklist":
            return chat(params, permissions: permissions).flatMap { chat in
                self.messageId(params).flatMap { id in
                    let done = LocalAgentActionDispatcher.indexes(params["done"])
                    let undone = LocalAgentActionDispatcher.indexes(params["undone"])
                    let add = LocalAgentActionDispatcher.strings(params["add"])
                    guard !(done.isEmpty && undone.isEmpty && add.isEmpty) else {
                        return .failure(.invalid("give done, undone or add"))
                    }
                    guard Set(done).isDisjoint(with: undone) else {
                        return .failure(.invalid("a task can't be both done and undone"))
                    }
                    return self.confirmIfNeeded(rule, LocalAgentConfirmation(title: L10n.listsActionsUpdateTheChecklistTitle, text: L10n.listsActionsUpdateChecklistConfirmation(chat.title), actionTitle: L10n.listsActionsUpdate)).flatMap {
                        self.environment.updateChecklist(id, in: chat, done: done, undone: undone, add: add).map { $0 as Any }
                    }
                }
            }
        case "close_poll":
            return chat(params, permissions: permissions).flatMap { chat in
                self.messageId(params).flatMap { id in
                    self.confirmIfNeeded(rule, LocalAgentConfirmation(title: L10n.listsActionsCloseThePollTitle, text: L10n.listsActionsClosePollConfirmation(chat.title), actionTitle: L10n.listsActionsClose)).flatMap { () -> Result<Any, LocalAgentActionError> in
                        if let error = self.environment.closePoll(id, in: chat) {
                            return .failure(.failed(error))
                        }
                        return .success(["closed": Int(id), "chat": chat.json])
                    }
                }
            }
        case "saved_tags":
            return confirmIfNeeded(rule, request(L10n.listsActionsViewSavedTags)).flatMap { () -> Result<Any, LocalAgentActionError> in
                guard let tags = self.environment.savedTags() else {
                    return .failure(.failed(L10n.listsActionsTagsLoadFailedRetry))
                }
                return .success(["tags": tags.map { $0.json }, "note": "A tag is a reaction on a Saved Messages message: react in chat me adds one, name_saved_tag names it, search_messages in me finds tagged messages by their words."])
            }
        case "name_saved_tag":
            guard let emoji = LocalAgentActionDispatcher.string(params["emoji"]) else {
                return .failure(.invalid("emoji is required: the tag's reaction, from saved_tags"))
            }
            let title = LocalAgentActionDispatcher.string(params["title"])
            if let title, title.count > 12 {
                return .failure(.invalid("a tag name is at most 12 characters"))
            }
            return confirmIfNeeded(rule, LocalAgentConfirmation(title: L10n.listsActionsNameTheTagTitle, text: title.map { L10n.listsActionsNameTagConfirmation(emoji, $0) } ?? L10n.listsActionsRemoveTagNameConfirmation(emoji), actionTitle: L10n.listsActionsSave)).flatMap { () -> Result<Any, LocalAgentActionError> in
                if let error = self.environment.nameSavedTag(emoji: emoji, title: title) {
                    return .failure(.failed(error))
                }
                return .success(["emoji": emoji, "title": title.map { $0 as Any } ?? NSNull()])
            }
        default:
            return nil
        }
    }
}

extension TelegramAgentEnvironment {
    func sendChecklist(_ checklist: LocalAgentChecklist, to chat: LocalAgentChat, topic: Int64?) -> Bool {
        var flags: TelegramMediaTodo.Flags = []
        if checklist.othersCanAdd {
            flags.insert(.othersCanAppend)
        }
        if checklist.othersCanComplete {
            flags.insert(.othersCanComplete)
        }
        let items = checklist.items.enumerated().map { TelegramMediaTodo.Item(text: $0.element, entities: [], id: Int32($0.offset + 1)) }
        return enqueue(TelegramMediaTodo(flags: flags, text: checklist.title, textEntities: [], items: items), to: chat, topic: topic)
    }

    func updateChecklist(_ id: Int32, in chat: LocalAgentChat, done: [Int], undone: [Int], add: [String]) -> Result<[String: Any], LocalAgentActionError> {
        guard let message = loadMessage(id, in: chat), let todo = message.media.compactMap({ $0 as? TelegramMediaTodo }).first else {
            return .failure(.failed(L10n.listsActionsNotAChecklist(Int(id))))
        }
        let indexes = done + undone
        guard indexes.allSatisfy({ todo.items.indices.contains($0) }) else {
            return .failure(.invalid("the checklist has \(todo.items.count) tasks, indexes 0 to \(todo.items.count - 1)"))
        }
        let outgoing = message.author?.id == context.account.peerId
        if !indexes.isEmpty, !outgoing, !todo.flags.contains(.othersCanComplete) {
            return .failure(.failed(L10n.listsActionsCompleteTasksPermissionDenied))
        }
        if !add.isEmpty, !outgoing, !todo.flags.contains(.othersCanAppend) {
            return .failure(.failed(L10n.listsActionsAddTasksPermissionDenied))
        }
        if !indexes.isEmpty {
            let update = context.engine.messages.requestUpdateTodoMessageItems(messageId: message.id, completedIds: done.map { todo.items[$0].id }, incompletedIds: undone.map { todo.items[$0].id })
            guard case .some(.none) = finish(update, timeout: 20) else {
                return .failure(.failed(L10n.listsActionsCompleteTasksFailed))
            }
        }
        if !add.isEmpty {
            let last = Int(todo.items.map(\.id).max() ?? 0)
            guard last + add.count < Int(Int32.max) else {
                return .failure(.failed(L10n.listsActionsAddTasksFailed))
            }
            let items = add.enumerated().map { TelegramMediaTodo.Item(text: $0.element, entities: [], id: Int32(last + 1 + $0.offset)) }
            guard case .some(.none) = finish(context.engine.messages.appendTodoMessageItems(messageId: message.id, items: items), timeout: 20) else {
                return .failure(.failed(L10n.listsActionsAddTasksFailed))
            }
        }
        return .success(["chat": chat.json, "message_id": Int(id), "done": done, "undone": undone, "added": add])
    }

    func closePoll(_ id: Int32, in chat: LocalAgentChat) -> String? {
        guard let message = loadMessage(id, in: chat), let poll = message.media.compactMap({ $0 as? TelegramMediaPoll }).first else {
            return L10n.listsActionsNotAPoll
        }
        guard !poll.isClosed else {
            return L10n.listsActionsPollAlreadyClosed
        }
        guard message.author?.id == context.account.peerId else {
            return L10n.listsActionsClosePollPermissionDenied
        }
        return wait(context.engine.messages.requestClosePoll(messageId: message.id) |> map { true } |> then(.single(true)), timeout: 20) == true ? nil : L10n.listsActionsClosePollTimedOut
    }

    func savedTagReaction(_ emoji: String) -> MessageReaction.Reaction? {
        guard let (tags, files) = wait(context.engine.stickers.savedMessageTags(), timeout: 10) else {
            return nil
        }
        return tags.first { tagEmoji($0.reaction, files: files) == emoji || $0.title == emoji }?.reaction ?? .builtin(emoji)
    }

    private func tagEmoji(_ reaction: MessageReaction.Reaction, files: [Int64: TelegramMediaFile]) -> String {
        switch reaction {
        case let .builtin(value):
            return value
        case let .custom(fileId):
            let alt = files[fileId]?.attributes.compactMap { attribute -> String? in
                if case let .CustomEmoji(_, _, alt, _) = attribute {
                    return alt
                }
                return nil
            }.first
            return alt ?? "custom emoji \(fileId)"
        case .stars:
            return "⭐"
        }
    }

    func savedTags() -> [LocalAgentSavedTag]? {
        _ = wait(context.engine.stickers.refreshSavedMessageTags(subPeerId: nil) |> map { _ in true } |> then(.single(true)), timeout: 10)
        guard let (tags, files) = wait(context.engine.stickers.savedMessageTags(), timeout: 10) else {
            return nil
        }
        return tags.map { LocalAgentSavedTag(emoji: tagEmoji($0.reaction, files: files), title: $0.title, count: $0.count) }
    }

    func nameSavedTag(emoji: String, title: String?) -> String? {
        guard let reaction = savedTagReaction(emoji) else {
            return L10n.listsActionsTagsLoadFailed
        }
        return wait(context.engine.stickers.setSavedMessageTagTitle(reaction: reaction, title: title) |> map { _ in true } |> then(.single(true)), timeout: 10) == true ? nil : L10n.listsActionsNameTagTimedOut
    }
}
