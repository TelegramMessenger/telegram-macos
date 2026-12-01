import Localization
import Cocoa
import TGUIKit
import Postbox
import TelegramCore
import SwiftSignalKit
import LocalAgent
import LocalAnimations

public struct AIAssistantChatListRow: Equatable {
    public let id: Int32
    public let peer: Peer
    public let title: String
    public let preview: String
    public let timestamp: Int32
    public let unread: Int
    public let pinned: Int32?
    public var chatPeer: PeerId? = nil

    public static func == (lhs: AIAssistantChatListRow, rhs: AIAssistantChatListRow) -> Bool {
        return lhs.id == rhs.id && lhs.peer.isEqual(rhs.peer) && lhs.title == rhs.title && lhs.preview == rhs.preview && lhs.timestamp == rhs.timestamp && lhs.unread == rhs.unread && lhs.pinned == rhs.pinned && lhs.chatPeer == rhs.chatPeer
    }
}

extension AIAssistantChats {
    public var chatListRows: Signal<[AIAssistantChatListRow], NoError> {
        AIAssistantChatContents.storeAvatar(context)
        if store.conversations.contains(where: { $0.chatList == true && $0.agent.map { self.agentPeer($0) == nil } == true }) {
            loadAgentPeers()
        }
        return .single(currentChatListRows()) |> then(changes |> map { [weak self] _ in self?.currentChatListRows() ?? [] }) |> distinctUntilChanged
    }

    private func currentChatListRows() -> [AIAssistantChatListRow] {
        return store.conversations.filter { $0.chatList == true }.map { conversation in
            AIAssistantChatListRow(id: conversation.id, peer: chatListPeer(conversation), title: conversation.isMain ? AIAssistantChatContents.title : conversation.title, preview: conversation.preview ?? "", timestamp: conversation.updated, unread: conversation.unread, pinned: conversation.chatListPinned)
        }
    }

    private func chatListPeer(_ conversation: AIAssistantConversation) -> Peer {
        let postbox = context.account.postbox
        if let agent = conversation.agent {
            return agentPeer(agent) ?? AIAgentPeers.agentPeer(LocalAgentCustomAgent(id: agent, name: conversation.title, instructions: ""), postbox: postbox)
        }
        if let peer = groupPeer(conversation) {
            return peer
        }
        if let group = conversation.group {
            return AIAgentPeers.groupPeer(id: conversation.id, title: conversation.title, avatar: .default(for: group, group: true), created: conversation.groupCreated.map { Date(timeIntervalSince1970: TimeInterval($0)) }, postbox: postbox)
        }
        return AIAssistantChatContents.peer
    }

    public var shareTargets: Signal<[AIAssistantChatListRow], NoError> {
        AIAssistantChatContents.storeAvatar(context)
        if store.conversations.contains(where: { $0.agent.map { self.agentPeer($0) == nil } == true }) {
            loadAgentPeers()
        }
        let engine = context.engine
        let rows = .single(currentShareTargets()) |> then(changes |> map { [weak self] _ in self?.currentShareTargets() ?? [] }) |> distinctUntilChanged
        return rows |> mapToSignal { rows -> Signal<[AIAssistantChatListRow], NoError> in
            let ids = rows.compactMap(\.chatPeer)
            guard !ids.isEmpty else {
                return .single(rows)
            }
            return engine.data.subscribe(EngineDataMap(ids.map { TelegramEngine.EngineData.Item.Peer.Peer(id: $0) })) |> map { peers in
                return rows.map { row in
                    guard let id = row.chatPeer, let peer = peers[id].flatMap({ $0 }) else {
                        return row
                    }
                    return AIAssistantChatListRow(id: row.id, peer: peer._asPeer(), title: peer._asPeer().displayTitle, preview: row.preview, timestamp: row.timestamp, unread: row.unread, pinned: row.pinned, chatPeer: id)
                }
            }
        } |> distinctUntilChanged
    }

    private func currentShareTargets() -> [AIAssistantChatListRow] {
        return store.shareable.map { conversation in
            let kind = conversation.isMain ? strings().aiAssistantChatListAIAssistant : conversation.group != nil ? strings().aiAssistantChatListAgentGroup : conversation.agent != nil ? strings().aiAssistantChatListAgent : strings().aiAssistantChatListAIChat
            let preview = (conversation.preview ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            return AIAssistantChatListRow(id: conversation.id, peer: chatListPeer(conversation), title: conversation.isMain ? AIAssistantChatContents.title : conversation.title, preview: preview.isEmpty ? kind : kind + " · " + preview, timestamp: conversation.updated, unread: conversation.unread, pinned: nil, chatPeer: conversation.peer.map { PeerId($0) })
        }
    }

    public func share(messages ids: [MessageId], to id: Int32, comment: String) {
        let contents = self.contents(id)
        open(id)
        contents.shareMessages(ids, comment: comment)
    }

    public func share(text: String, to id: Int32, comment: String) {
        let contents = self.contents(id)
        if comment.isEmpty, let openWithDraft = AIAssistantChats.openWithDraft {
            select(id)
            changed()
            openWithDraft(context, contents, text)
            return
        }
        open(id)
        contents.shareText(comment.isEmpty ? text : comment + "\n\n" + text)
    }

    public func isInChatList(_ id: Int32) -> Bool {
        return store.conversation(id)?.chatList == true
    }

    public func setChatList(_ id: Int32, _ shown: Bool) {
        guard let conversation = store.conversation(id), (conversation.chatList == true) != shown else {
            return
        }
        let preview = shown && conversation.preview == nil ? AIAssistantChats.chatListPreview(AIAssistantHistory(directory: store.historyDirectory(id)).records) : nil
        store.update(id) { conversation in
            conversation.chatList = shown
            if !shown {
                conversation.chatListPinned = nil
            }
            if let preview {
                conversation.preview = preview
            }
        }
        if shown { contents(id).refreshStoredPreview() }
        if shown, let agent = conversation.agent, agentPeer(agent) == nil {
            loadAgentPeers()
        }
        changed()
    }

    public func setChatListPinned(_ id: Int32, _ pinned: Bool) {
        guard let conversation = store.conversation(id), conversation.chatList == true, (conversation.chatListPinned != nil) != pinned else {
            return
        }
        let stamp = pinned ? AIAssistantConversation.nextChatListPin(after: store.conversations.compactMap(\.chatListPinned)) : nil
        store.update(id) { conversation in
            conversation.chatListPinned = stamp
        }
        changed()
    }

    public func markRead(_ id: Int32) {
        if store.markRead(id) {
            changed()
        }
    }

    func chatListMenuItem(_ id: Int32) -> ContextMenuItem {
        let shown = isInChatList(id)
        return ContextMenuItem(shown ? strings().aiAssistantChatListHideFromChatList : strings().aiAssistantChatListShowInChatList, handler: { [weak self] in
            self?.setChatList(id, !shown)
        }, itemImage: shown ? MenuAnimation.menu_hide.value : MenuAnimation.menu_show.value)
    }

    func chatListMenuItem(agent: LocalAgentCustomAgent) -> ContextMenuItem {
        let shown = store.conversation(agent: agent.id)?.chatList == true
        return ContextMenuItem(shown ? strings().aiAssistantChatListHideFromChatList : strings().aiAssistantChatListShowInChatList, handler: { [weak self] in
            guard let self, let id = self.chatListConversation(agent: agent) else {
                return
            }
            self.setChatList(id, !shown)
        }, itemImage: shown ? MenuAnimation.menu_hide.value : MenuAnimation.menu_show.value)
    }

    func chatListConversation(agent: LocalAgentCustomAgent) -> Int32? {
        if let existing = store.conversation(agent: agent.id) {
            return existing.id
        }
        let current = store.current
        let created = store.create(title: agent.name, agent: agent.id)
        store.select(current)
        return created.agent == agent.id ? created.id : nil
    }

    func syncPreview(_ id: Int32, last: AIAssistantRecord?, text: String) {
        guard let conversation = store.conversation(id) else {
            return
        }
        let preview = AIAssistantChats.chatListPreview(text)
        if last != nil, preview == nil {
            return
        }
        var updated = conversation.updated
        if let last, last.kind != .summary {
            updated = max(updated, last.date)
        }
        guard preview != conversation.preview || updated != conversation.updated else {
            return
        }
        store.update(id) { conversation in
            conversation.preview = preview
            conversation.updated = updated
        }
        if conversation.chatList == true {
            changed()
        }
    }

    static func chatListPreview(_ records: [AIAssistantRecord]) -> String? {
        guard let last = records.last else {
            return nil
        }
        return chatListPreview(AIAssistantPreview(records: [last]).text)
    }

    private static func chatListPreview(_ text: String) -> String? {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : String(text.prefix(AIAssistantConversation.previewLimit))
    }
}
