import LoomCore
import LoomTelegram

func observeChatHeaderActions(in libraries: LoomLibraries, receive: @escaping (LoomChatHeaderAction, [Value]) -> Void) {
    for action in LoomChatHeaderAction.allCases {
        libraries.implementAction("chatHeader." + action.rawValue) { arguments, _ in
            receive(action, arguments)
        }
    }
}

func chatHeaderActionDescription(_ action: LoomChatHeaderAction, _ arguments: [Value]) -> String {
    let namespace = arguments.first?.text ?? ""
    return namespace + ([action.rawValue] + arguments.dropFirst().compactMap(\.text)).joined(separator: ".")
}
