import ChatModeTypes
import ChatCore
import LoomApp
import Foundation
import FoundationUtils
import InputDataUI

final class ChatInputBotMenuModel {
    let screen = ChatInputPartScreen(kind: "botmenu", state: [:], images: nil)
    private let chatInteraction: ChatInteraction

    init(chatInteraction: ChatInteraction) {
        self.chatInteraction = chatInteraction
        screen.onEvent = { [weak self] name, _ in if name == "partTap" { self?.open() } }
    }

    private var button: (title: String, url: String)? {
        guard case let .webView(text, url)? = chatInteraction.presentation.botMenu?.menuButton else { return nil }
        return (text, url)
    }

    func facts(hasInput: Bool) -> Value {
        guard let menu = chatInteraction.presentation.botMenu else { return .null }
        return ["webTitle": button.map { .string($0.title) } ?? .null, "revealed": .bool(menu.revealed), "hasInput": .bool(hasInput)]
    }

    private func open() {
        guard let menu = chatInteraction.presentation.botMenu else { return }
        let command = ChatInputRootPlanner.shared.resolve("botMenuCommand", [["web": .bool(button != nil), "revealed": .bool(menu.revealed)]], document: screen.documentHost)
        if command["action"] == "web", let button {
            chatInteraction.openWebviewFromMenu(buttonText: button.title, url: button.url)
        } else if let revealed = command["revealed"]?.isTruthy {
            chatInteraction.update { $0.updatingHeader { $0.botMenu?.revealed = revealed } }
        }
    }
}
