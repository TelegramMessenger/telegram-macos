import ChatCore

struct ChatInputReplyKeyboardAppearance {
    let shown, toggle: Bool
    let height: Double

    init(_ state: ChatPresentationInterfaceState, document: ChatInputDocumentHost?) {
        let message = state.keyboardButtonsMessage
        let markup = message?.replyMarkup
        let plan = ChatInputRootPlanner.shared.resolve("replyKeyboardAppearance", [
            .int(markup?.rows.count ?? 0), .bool(markup?.flags.contains(.persistent) == true),
            message.map { .string($0.id.description) } ?? .null,
            state.interfaceState.messageActionsState.closedButtonKeyboardMessageId.map { .string($0.description) } ?? .null,
            .bool(markup != nil && state.state == .normal),
        ], document: document)
        shown = plan["shown"] == .bool(true)
        toggle = plan["toggle"] == .bool(true)
        height = plan["height"]?.asDouble ?? 0
    }
}
