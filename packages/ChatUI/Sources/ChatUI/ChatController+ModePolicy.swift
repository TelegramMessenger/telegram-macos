import ChatCore
import TelegramCore
import LoomCore
import InputDataUI
import ChatModeTypes
import TelegramUtils

struct ChatSwitchInlineReturn {
    let peerId: EnginePeer.Id
    let mode: ChatMode
}

enum ChatModePolicy {
    private static let document = ChatPresentationDocument("chat.screen.mode-policy", bundle: .module)
    static func output(_ fields: [String: Value]) -> Value? { document.format(.record(LoomRecord(fields))) }

    static func modeName(_ mode: ChatMode) -> String {
        switch mode {
        case .history: return "history"
        case .pinned: return "pinned"
        case .thread: return "thread"
        case .scheduled: return "scheduled"
        case .customChatContents: return "custom"
        case .customLink: return "customLink"
        case .preview: return "preview"
        }
    }
}

extension ChatController {
    var usesChatStackBack: Bool { LoomSkinHost.token("chatStackBack", screen: "chat.screen") == 1 }
    public var isPrimaryChat: Bool {
        ChatModePolicy.output(["kind": .string("primary"), "stackBack": .bool(usesChatStackBack), "additional": .bool(isAdditionalChat),
                               "mode": .string(ChatModePolicy.modeName(mode))]) == .bool(true)
    }
    func scheduledRemovals(_ transition: ChatHistoryTransition) -> [EngineMessage] {
        guard mode == .scheduled, transition.inserted.isEmpty, !transition.deleted.isEmpty else { return [] }
        return genericView.history.list.filter { transition.deleted.contains($0.index) }.flatMap { ($0 as? ChatHistoryMessageRow)?.messages.map(EngineMessage.init) ?? [] }
    }

    func applyModePolicy(_ transition: ChatHistoryTransition, removed: [EngineMessage]) {
        if mode == .scheduled { applyScheduledProcessingTooltip(transition, removed: removed) }
        if let switchInlineReturn {
            applySwitchInlineReturn(transition, to: switchInlineReturn)
        }
    }

    private func applyScheduledProcessingTooltip(_ transition: ChatHistoryTransition, removed: [EngineMessage]) {
        let inserted = transition.inserted.flatMap { ($0.1 as? ChatHistoryMessageRow)?.messages.map(EngineMessage.init) ?? [] }
        guard !inserted.isEmpty || !removed.isEmpty else { return }
        let focus = openingFocusTarget?.messageId
        func flags(_ messages: [EngineMessage]) -> Value {
            .list(messages.map { .record(["focused": .bool($0.id == focus), "processing": .bool($0._asMessage().pendingProcessingAttribute != nil)]) })
        }
        guard case let .record(directive)? = ChatModePolicy.output([
            "kind": .string("processingTooltip"),
            "focus": .bool(focus != nil),
            "inserted": flags(inserted),
            "removed": flags(removed),
            "remaining": .bool(genericView.history.list.contains(where: { $0 is ChatHistoryMessageRow })),
        ]) else { return }
        let messages = directive["list"]?.text == "removed" ? removed : inserted
        guard let index = directive["index"]?.asInt, messages.indices.contains(index) else { return }
        let message = messages[index]
        let published = directive["tooltip"]?.text == "published"
        if directive["back"]?.isTruthy == true {
            navigationController?.back()
            let controller = ChatController<Context>.binding(navigationController?.controller)
            controller?.genericView.showVideoProccessingTooltip(context: context, message: message, published: published)
        } else {
            genericView.showVideoProccessingTooltip(context: context, message: message, published: published)
        }
    }

    private func applySwitchInlineReturn(_ transition: ChatHistoryTransition, to fallback: ChatSwitchInlineReturn) {
        guard case .none(liveUpdate: true) = transition.state else { return }
        var buttons: [Value] = []
        for (_, item) in transition.inserted {
            guard let message = (item as? ChatHistoryMessageRow)?.message else { continue }
            for case let markup as ReplyMarkupMessageAttribute in message.attributes {
                for row in markup.rows {
                    for button in row.buttons {
                        guard case let .switchInline(_, query, _) = button.action else { continue }
                        buttons.append(.record(["username": message.inlinePeer?.username.map(Value.string) ?? .null, "query": .string(query)]))
                    }
                }
            }
        }
        guard !buttons.isEmpty, case let .list(returns)? = ChatModePolicy.output([
            "kind": .string("switchInline"),
            "fallback": .string(ChatModePolicy.modeName(fallback.mode)),
            "buttons": .list(buttons),
        ]) else { return }
        for entry in returns {
            guard case let .record(fields) = entry, let text = fields["text"]?.asString else { continue }
            let action = ChatInitialAction.inputText(text: .init(inputText: text), behavior: .automatic)
            let mode: ChatMode
            switch fields["mode"]?.text {
            case "scheduled": mode = .scheduled
            case "thread": mode = fallback.mode
            default: mode = .history
            }
            if let navigation = navigationController { LoomScreens.open("chat.screen", context: context, state: ["peerId": .int(Int(fallback.peerId.toInt64()))], native: ["mode": mode, "action": action as Any], presentation: .push, navigation: navigation) }
        }
    }

    func installScheduledModeInteractions() {
        guard mode == .scheduled else { return }
        let context = self.context
        let buttonError = ChatModePolicy.output(["kind": .string("scheduledButton")])?.asString ?? L.chat.scheduledInlineButtonError
        chatInteraction.sendPlainText = { _ in }
        chatInteraction.requestMessageActionCallback = { _, _, _ in
            LoomAppUI.info(buttonError, for: context.window)
        }
        chatInteraction.vote = { _, _, _ in
            LoomAppUI.info(buttonError, for: context.window)
        }
    }

    func handOverScheduledState() {
        guard mode == .scheduled else { return }
        let controller = ChatController<Context>.binding(navigationController?.controller)
        let current = chatInteraction.presentation.interfaceState
        controller?.chatInteraction.update(animated: false) { $0.updatedInterfaceState { _ in current } }
    }
}
