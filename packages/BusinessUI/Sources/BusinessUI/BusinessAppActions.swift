import ChatModeTypes
import InputView
import TelegramUtils
import InputDataUI
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore

public enum BusinessChatCategory {
    case existingChats
    case newChats
    case contacts
    case nonContacts
}

public struct BusinessSelectChatsRequest {
    public let categories: [BusinessChatCategory]
    public let categoriesTopSeparator: String
    public let categoriesBottomSeparator: String
    public let selected: Set<PeerId>
    public let contacts: Set<PeerId>
    public let limit: Int
    public let limitReachedText: String
    public let excludePeerIds: Set<PeerId>
    public let callback: ([PeerId]) -> Signal<Never, NoError>

    public init(categories: [BusinessChatCategory],
                categoriesTopSeparator: String,
                categoriesBottomSeparator: String,
                selected: Set<PeerId>,
                contacts: Set<PeerId>,
                limit: Int,
                limitReachedText: String,
                excludePeerIds: Set<PeerId>,
                callback: @escaping ([PeerId]) -> Signal<Never, NoError>) {
        self.categories = categories
        self.categoriesTopSeparator = categoriesTopSeparator
        self.categoriesBottomSeparator = categoriesBottomSeparator
        self.selected = selected
        self.contacts = contacts
        self.limit = limit
        self.limitReachedText = limitReachedText
        self.excludePeerIds = excludePeerIds
        self.callback = callback
    }
}

public extension AppAction where Input == BusinessSelectChatsRequest, Output == Void {
    static var businessSelectChats: Self { .init("business.selectChats") }
}

public enum BusinessCustomChats {
    static func openChat(_ context: any AccountContextProtocol, _ mode: ChatMode, action: ChatInitialAction? = nil) {
        LoomScreens.open("chat.screen", context: context, state: ["peerId": .int(Int(context.peerId.toInt64()))], native: ["mode": mode, "action": action as Any], presentation: .push)
    }

    public static func acceptsQuickReplyShortcut(_ shortcut: String) -> Bool {
        !shortcut.isEmpty && shortcut.count <= 40
    }

    public static func openQuickReply(context: any AccountContextProtocol, shortcut: String, id: Int32?) {
        let messages = AutomaticBusinessMessageSetupChatContents(context: context, kind: .quickReplyMessageInput(shortcut: shortcut), shortcutId: id)
        openChat(context, .customChatContents(contents: messages))
    }

    public static func openMessage(context: any AccountContextProtocol, away: Bool, shortcutId: Int32?) {
        let messages = AutomaticBusinessMessageSetupChatContents(context: context, kind: away ? .awayMessageInput : .greetingMessageInput, shortcutId: shortcutId)
        openChat(context, .customChatContents(contents: messages))
    }
}

public enum BusinessLinkChats {
    public static func open(context: any AccountContextProtocol, url: String) {
        _ = (context.engine.data.get(TelegramEngine.EngineData.Item.Peer.BusinessChatLinks(id: context.peerId)) |> deliverOnMainQueue).startStandalone(next: { result in
            guard let link = result?.links.first(where: { $0.url == url }) else { return }
            let length = link.message.length
            let text = ChatTextInputState(inputText: link.message, selectionRange: length ..< length, attributes: chatTextAttributes(from: TextEntitiesMessageAttribute(entities: link.entities), associatedMedia: [:]))
            let contents = ChatCustomLinkContent(link: url, name: link.title ?? "", text: text)
            func save() {
                _ = context.engine.accountData.editBusinessChatLink(url: url, message: contents.text.inputText, entities: contents.text.messageTextEntities(), title: contents.name.isEmpty ? nil : contents.name).startStandalone()
            }
            contents.editName = { [weak contents] in
                LoomScreens.open("business.linkname", context: context, state: ["name": .string(contents?.name ?? "")], presentation: .modal, onResult: { value in
                    guard let contents else { return }
                    contents.name = value.text
                    save()
                })
            }
            contents.saveText = { [weak contents] input in
                guard let contents, contents.text != input else { return }
                let length = input.inputText.length
                contents.text = ChatTextInputState(inputText: input.inputText, selectionRange: length ..< length, attributes: input.attributes)
                save()
                LoomAppUI.toast(L.business.linksTooltipSaved, for: context.window)
            }
            BusinessCustomChats.openChat(context, .customLink(contents: contents), action: .inputText(text: contents.text, behavior: .automatic))
        })
    }
}
