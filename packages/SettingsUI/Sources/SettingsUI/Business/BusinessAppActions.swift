import ChatModeTypes
import ChatInputText
import TelegramUtils
import InputDataUI
import LoomApp
import SwiftSignalKit
import TelegramContext
import TelegramCore

public enum BusinessCustomChats {
    static func openChat(_ context: any AccountContextProtocol, _ mode: ChatMode, action: ChatInitialAction? = nil) {
        LoomScreens.open("chat.screen", context: context, state: ["peerId": .int(Int(context.peerId.toInt64()))], native: ["mode": mode, "action": action as Any], presentation: .push)
    }

    public static func acceptsQuickReplyShortcut(_ shortcut: String) -> Bool { !shortcut.isEmpty && shortcut.count <= 40 }

    public static func openQuickReply(context: any AccountContextProtocol, shortcut: String, id: Int32?) { openEditor(context, .quickReplyMessageInput(shortcut: shortcut), shortcut: shortcut, id: id) }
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
    typealias Edit = (_ text: ChatTextInputState?, _ name: String?) -> Signal<Link, AddBusinessChatLinkError>

    private(set) static var turns: [String: Promise<Void>] = [:]

    private final class Request {
        let answer = MetaDisposable()
        var isRunning = false

        deinit { answer.dispose() }
    }

    static func edit(_ context: any AccountContextProtocol, _ url: String, text: ChatTextInputState? = nil, name: String? = nil) -> Signal<Link, AddBusinessChatLinkError> {
        let account = context.engine.accountData, links = account.refreshBusinessChatLinks() |> map { _ -> TelegramBusinessChatLinks? in } |> then(context.engine.data.get(TelegramEngine.EngineData.Item.Peer.BusinessChatLinks(id: context.peerId)))
        return change(url, text: text, name: name, in: links |> map { $0?.links ?? [] }) {
            account.editBusinessChatLink(url: url, message: $0.message, entities: $0.entities, title: $0.title)
        } |> deliverOnMainQueue
    }

    static func change(_ url: String, text: ChatTextInputState?, name: String?, in links: Signal<[Link], NoError>, send: @escaping (Link) -> Signal<Link, AddBusinessChatLinkError>) -> Signal<Link, AddBusinessChatLinkError> {
        let edit: Signal<Link, AddBusinessChatLinkError> = links |> castError(AddBusinessChatLinkError.self) |> mapToSignal { links in
            guard let link = links.first(where: { $0.url == url }) else { return .fail(.generic) }
            let title = name ?? link.title ?? ""
            return send(Link(url: url, message: text?.inputText ?? link.message, entities: text?.messageTextEntities() ?? link.entities, title: title.isEmpty ? nil : title, viewCount: link.viewCount))
        }
        return Signal { subscriber in
            let turn = turns[url].map { $0.get() |> take(1) } ?? .single(()), done = Promise<Void>()
            turns[url] = done
            _ = (done.get() |> take(1) |> deliverOnMainQueue).startStandalone(next: { if turns[url] === done { turns[url] = nil } })
            return (turn |> castError(AddBusinessChatLinkError.self) |> mapToSignal { edit } |> afterDisposed { done.set(turn) })
                .start(next: subscriber.putNext, error: subscriber.putError, completed: subscriber.putCompletion)
        }
    }

    public static func open(context: any AccountContextProtocol, url: String) {
        _ = (context.engine.data.get(TelegramEngine.EngineData.Item.Peer.BusinessChatLinks(id: context.peerId)) |> deliverOnMainQueue).startStandalone(next: { result in
            guard let link = result?.links.first(where: { $0.url == url }) else { return }
            let contents = contents(link, edit: { text, name in
                pendingToast(Self.edit(context, url, text: text, name: name), for: context.window)
            }, askName: { name, answer in
                LoomScreens.open("business.linkname", context: context, state: ["name": .string(name)], presentation: .modal, onResult: answer)
            }, saved: { LoomAppUI.toast(L.business.linksTooltipSaved, for: context.window) }, refused: { LoomAppUI.info(L.unscoped.unknownError, for: context.window) })
            BusinessCustomChats.openChat(context, .customLink(contents: contents), action: .inputText(text: contents.text, behavior: .automatic))
        })
    }

    static func contents(_ link: Link, edit: @escaping Edit, askName: @escaping (String, @escaping (Value) -> Void) -> Void, saved: @escaping () -> Void, refused: @escaping () -> Void) -> ChatCustomLinkContent {
        let contents = ChatCustomLinkContent(link: link.url, name: link.title ?? "", text: .init(inputText: link.message, selectionRange: link.message.length ..< link.message.length, attributes: chatTextAttributes(from: TextEntitiesMessageAttribute(entities: link.entities))))
        let request = Request()
        var savedName = contents.name, renames = 0
        contents.editName = { [weak contents] in
            guard let contents, !request.isRunning else { return }
            askName(contents.name) { [weak contents] result in
                guard let name = result.asString, let contents, !request.isRunning, contents.name != name else { return }
                renames += 1
                let rename = renames
                contents.name = name
                _ = edit(nil, name).startStandalone(next: { savedName = $0.title ?? "" }, error: { [weak contents] _ in
                    if rename == renames { contents?.name = savedName }
                    refused()
                })
            }
        }
        contents.saveText = { [weak contents] input, close in
            guard let contents, !request.isRunning else { return }
            guard !input.inputText.utf16.elementsEqual(contents.text.inputText.utf16) || input.messageTextEntities() != contents.text.messageTextEntities() else { return close() }
            request.isRunning = true
            request.answer.set((edit(input, nil) |> afterDisposed { [weak request] in request?.isRunning = false }).start(next: { [weak contents] _ in
                contents?.text = input.withUpdatedRange(input.inputText.length ..< input.inputText.length)
                saved()
                close()
            }, error: { _ in refused() }))
        }
        return contents
    }
}
