import ChatModeTypes
import ChatCore
import LoomCore
import Foundation
import FoundationUtils
import InputDataUI

final class ChatInputBotMenuModel {
    let screen = ChatInputPartScreen(kind: "botmenu", state: [:], images: nil)
    private let chatInteraction: ChatInteraction
    private let glassDrag = ChatInputGlassDrag()

    init(chatInteraction: ChatInteraction, press: @escaping ChatInputGlassPress) {
        self.chatInteraction = chatInteraction
        glassDrag.press = press
        glassDrag.size = { [weak self] in self?.screen.documentHost?.placement("botmenu")?.inputFrame("frame").size ?? NSMakeSize(40, 40) }
        screen.onEvent = { [weak self] name, args in
            if name == "partTap" {
                self?.open()
            } else if name == "partDrag" {
                let delta = ChatInputButtonsLoomForward.drag(Array(args.dropFirst()))
                self?.glassDrag.drag(delta.dx, delta.dy, delta.ended)
            }
        }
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
