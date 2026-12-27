import ChatModeTypes
import InputView
import TelegramUtils
import InputDataUI
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore

public enum BusinessCustomChats {
    static func openChat(_ context: any AccountContextProtocol, _ mode: ChatMode, action: ChatInitialAction? = nil) {
        LoomScreens.open("chat.screen", context: context, state: ["peerId": .int(Int(context.peerId.toInt64()))], native: ["mode": mode, "action": action as Any], presentation: .push)
    }

    public static func acceptsQuickReplyShortcut(_ shortcut: String) -> Bool {
        !shortcut.isEmpty && shortcut.count <= 40
    }

    public static func openQuickReply(context: any AccountContextProtocol, shortcut: String, id: Int32?) {
        openEditor(context, .quickReplyMessageInput(shortcut: shortcut), shortcut: shortcut, id: id)
    }

    public static func openMessage(context: any AccountContextProtocol, away: Bool, shortcutId: Int32?) {
        openEditor(context, away ? .awayMessageInput : .greetingMessageInput, shortcut: away ? "away" : "hello", id: shortcutId)
    }

    private static func openEditor(_ context: any AccountContextProtocol, _ kind: ChatCustomContentsKind, shortcut: String, id: Int32?) {
        openChat(context, .customChatContents(contents: QueuedChatContents(kind: kind, messageLimit: 20) {
            AutomaticBusinessMessageEditor(queue: $0, context: context, shortcut: shortcut, shortcutId: id)
        }))
    }
}

public enum BusinessLinkChats {
    typealias Link = TelegramBusinessChatLinks.Link
    typealias Edit = (_ text: ChatTextInputState, _ name: String) -> Signal<Link, AddBusinessChatLinkError>

    private final class Request {
        let answer = MetaDisposable()
        var isRunning = false

        deinit { answer.dispose() }
    }

    public static func open(context: any AccountContextProtocol, url: String) {
        _ = (context.engine.data.get(TelegramEngine.EngineData.Item.Peer.BusinessChatLinks(id: context.peerId)) |> deliverOnMainQueue).startStandalone(next: { result in
            guard let link = result?.links.first(where: { $0.url == url }) else { return }
            let contents = contents(link, edit: { text, name in
                pendingToast(context.engine.accountData.editBusinessChatLink(url: url, message: text.inputText, entities: text.messageTextEntities(), title: name.isEmpty ? nil : name) |> deliverOnMainQueue, for: context.window)
            }, askName: { name, answer in
                LoomScreens.open("business.linkname", context: context, state: ["name": .string(name)], presentation: .modal, onResult: { answer($0.text) })
            }, saved: { LoomAppUI.toast(L.business.linksTooltipSaved, for: context.window) }, refused: { LoomAppUI.info(L.unscoped.unknownError, for: context.window) })
            BusinessCustomChats.openChat(context, .customLink(contents: contents), action: .inputText(text: contents.text, behavior: .automatic))
        })
    }

    static func contents(_ link: Link, edit: @escaping Edit, askName: @escaping (String, @escaping (String) -> Void) -> Void, saved: @escaping () -> Void, refused: @escaping () -> Void) -> ChatCustomLinkContent {
        func state(_ text: String, _ attributes: [ChatTextInputAttribute]) -> ChatTextInputState {
            ChatTextInputState(inputText: text, selectionRange: text.length ..< text.length, attributes: attributes)
        }
        let contents = ChatCustomLinkContent(link: link.url, name: link.title ?? "", text: state(link.message, chatTextAttributes(from: TextEntitiesMessageAttribute(entities: link.entities))))
        let request = Request()
        contents.editName = { [weak contents] in
            guard let contents, !request.isRunning else { return }
            askName(contents.name) { [weak contents] name in
                guard let contents, !request.isRunning, contents.name != name else { return }
                let previous = contents.name
                contents.name = name
                _ = edit(contents.text, name).startStandalone(error: { [weak contents] _ in
                    if let contents, contents.name == name { contents.name = previous }
                    refused()
                })
            }
        }
        contents.saveText = { [weak contents] input, close in
            guard let contents, !request.isRunning else { return }
            guard contents.text != input else { return close() }
            request.isRunning = true
            request.answer.set((edit(input, contents.name) |> afterDisposed { [weak request] in request?.isRunning = false }).start(next: { [weak contents] _ in
                contents?.text = state(input.inputText, input.attributes)
                saved()
                close()
            }, error: { _ in refused() }))
        }
        return contents
    }
}
