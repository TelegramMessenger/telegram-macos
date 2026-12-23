import ChatCore
import Foundation
import PlatformServices; import FoundationUtils
import TelegramCore
import SwiftSignalKit
import Postbox
import TelegramTheme
import TelegramUtils
import InAppSettings
import InputDataUI
import Localization
import LoomCore
import LoomUI
import LoomTelegram

enum ChatInputActionsShared {
    static func needsUpdate(_ value: ChatPresentationInterfaceState, _ oldValue: ChatPresentationInterfaceState, animated: Bool, document: ChatInputDocumentHost?) -> Bool {
        if value.interfaceState != oldValue.interfaceState || !animated || value.inputQueryResult != oldValue.inputQueryResult || value.inputContext != oldValue.inputContext || value.sidebarEnabled != oldValue.sidebarEnabled || value.sidebarShown != oldValue.sidebarShown || value.layout != oldValue.layout || value.slowMode != oldValue.slowMode || value.hasScheduled != oldValue.hasScheduled || value.messageSecretTimeout != oldValue.messageSecretTimeout || value.boostNeed != oldValue.boostNeed || value.restrictedByBoosts != oldValue.restrictedByBoosts || value.interfaceState.messageEffect != oldValue.interfaceState.messageEffect || value.sendPaidMessageStars != oldValue.sendPaidMessageStars || value.hasGift != oldValue.hasGift || value.allowPostSuggestion != oldValue.allowPostSuggestion || value.interfaceState.suggestPost != oldValue.interfaceState.suggestPost {
            return true
        }
        let keyboard = ChatInputReplyKeyboardAppearance(value, document: document)
        let oldKeyboard = ChatInputReplyKeyboardAppearance(oldValue, document: document)
        return keyboard.toggle != oldKeyboard.toggle || keyboard.shown != oldKeyboard.shown
    }

    static func toggleMute(_ chatInteraction: ChatInteraction) { FastSettings.toggleChannelMessagesMuted(chatInteraction.peerId) }

    static func keyboardClosed(_ value: ChatPresentationInterfaceState) -> Bool {
        guard let keyboardMessage = value.keyboardButtonsMessage else { return false }
        return value.interfaceState.messageActionsState.closedButtonKeyboardMessageId == keyboardMessage.id
    }

    static func setKeyboardClosed(_ closed: Bool, _ chatInteraction: ChatInteraction) {
        let keyboardId = chatInteraction.presentation.keyboardButtonsMessage?.id
        chatInteraction.update { $0.updatedInterfaceState { $0.withUpdatedMessageActionsState {
            $0.withUpdatedClosedButtonKeyboardMessageId(closed ? keyboardId : nil)
        } } }
    }
}

final class ChatInputActionsModel {
    private struct Visibility: LoomEncodableRecord {
        let empty, editing, keyboard, gift, custom, allowSuggestion, suggestion, scheduled, hasPeer, channel, canSend, timer, effect: Bool
        let secret: Bool?, assistant, sidebar: Bool
    }
    private struct Settings: LoomEncodableRecord {
        let assistant: Bool, language: Int, theme: Int?
        let custom, hasSidebar, hasClosedKeyboard, canSetTimer, hasTimer, secretChat, emoji, keyboardClosed, muted: Bool, timerDuration: Int32?
    }
    private struct Popover: LoomEncodableRecord {
        let width, buttonRight, buttonWidth: CGFloat, above: CGFloat?, windowHeight: CGFloat, hover, hidden, custom, sidebar: Bool
    }

    let chatInteraction: ChatInteraction
    let screen: ChatInputPartScreen
    var onPlaceholderUpdate: (() -> Void)?
    private var document: ChatInputDocumentHost? { screen.documentHost }
    private var entertainmentPopover: LoomPopoverHandle?
    private let hover = MetaDisposable()
    private var size: NSSize = .zero
    private(set) var visibleWidth: CGFloat = 0

    var window: PlatformWindow? { screen.hostWindow }
    func showTooltip(_ text: String, button: String) { screen.tooltip(text, at: "tap." + button) }

    var isHidden = false {
        didSet {
            if isHidden && !oldValue { hover.set(nil) }
        }
    }

    init(chatInteraction: ChatInteraction) {
        self.chatInteraction = chatInteraction
        screen = ChatInputPartScreen(kind: "fieldbuttons", state: [:], images: nil)
        screen.onEvent = { [weak self] name, args in
            guard let self else { return }
            switch name {
            case "partFieldButton": if case let .record(command)? = args.dropFirst().first { self.perform(command) }
            case "partFieldHover":
                guard args.count == 3, args[1].asString == "entertainments" else { return }
                guard args[2] == .bool(true) else { hover.set(nil); return }
                hover.set((Signal<Void, NoError>.single(()) |> delay(0.3, queue: .mainQueue())).start(next: { [weak self] in
                    if Platform.current.input.pressedMouseButtons & 1 == 0 { self?.showEntertainment(hovering: true) }
                }))
            default: break
            }
        }
    }

    private func perform(_ command: LoomRecord) {
        guard let button = command["button"]?.asString, shown(button) != nil else { return }
        self.hover.set(nil)
        let payload: LoomRecord
        if case let .record(record)? = command["payload"] { payload = record } else { payload = LoomRecord() }
        switch command["operation"]?.asString {
        case "toggleSidebar":
            self.closeEntertainment()
            self.chatInteraction.toggleSidebar()
        case "openEntertainment": self.showEntertainment()
        case "setKeyboardClosed": ChatInputActionsShared.setKeyboardClosed(payload["closed"] == .bool(true), self.chatInteraction)
        case "toggleMute":
            ChatInputActionsShared.toggleMute(self.chatInteraction)
            self.refreshMute()
        case "sendGift":
            self.chatInteraction.sendGift({ [weak self] in
                guard let region = self?.buttonRegion(button) else { return nil }
                return ModalMorphRegion(view: region.view, rect: region.rect)
            })
        case "suggestPost": self.chatInteraction.suggestPost()
        case "openScheduled": self.chatInteraction.openScheduledMessages()
        case "openTimerMenu":
            let items = LoomMenuItem.parse(payload["options"] ?? .null)
            self.showTimerMenu(items, anchor: self.buttonRegion(button), fromPress: payload["fromPress"] == .bool(true)) { [weak interaction = self.chatInteraction] choice in
                if choice == .string("off") {
                    interaction?.setChatMessageAutoremoveTimeout(nil)
                } else if let seconds = choice.asInt.flatMap(Int32.init(exactly:)) {
                    interaction?.setChatMessageAutoremoveTimeout(seconds)
                }
            }
        case "openTimerSetup":
            if buttonRegion(button) != nil, let text = chatInteraction.showDeleterSetup() { showTooltip(text, button: button) }
        default: break
        }
    }

    deinit {
        hover.dispose()
        closeEntertainment()
    }

    func attach(to document: ChatInputDocumentHost) {
        screen.attach(to: document, role: "fieldbuttons")
        updateLayout(size: size, transition: .immediate)
    }

    func updateLocalizationAndTheme() { updateLayout(size: size, transition: .immediate) }

    func applyPresentation(_ value: ChatPresentationInterfaceState, oldValue: ChatPresentationInterfaceState, animated: Bool) {
        if ChatInputActionsShared.needsUpdate(value, oldValue, animated: animated, document: document) {
            let peer = value.peer
            document?.planningRuntime.handle("fieldButtonsVisibility", [Visibility(
                empty: value.effectiveInput.inputText.isEmpty, editing: value.interfaceState.editState != nil,
                keyboard: ChatInputReplyKeyboardAppearance(value, document: document).toggle, gift: value.hasGift, custom: chatInteraction.mode.customChatContents != nil,
                allowSuggestion: value.allowPostSuggestion, suggestion: value.interfaceState.suggestPost != nil, scheduled: value.hasScheduled,
                hasPeer: peer != nil, channel: peer?.isChannel == true, canSend: peer?.canSendMessage(value.chatMode.isThreadMode) == true,
                timer: chatInteraction.hasSetDestructiveTimer, effect: value.interfaceState.messageEffect != nil, secret: chatInteraction.peer?.isSecretChat,
                assistant: chatInteraction.mode.customChatContents?.kind.isAIAssistant == true, sidebar: ChatInputUIHooks.shared.isEntertainmentSidebarVisible(window)
            ).loomValue])
            updateLayout(size: size, transition: .immediate, animated: animated && window != nil)
        } else if value.isEmojiSection != oldValue.isEmojiSection {
            updateLayout(size: size, transition: .immediate)
        }
    }

    func updateLayout(size: NSSize, transition: ContainedViewLayoutTransition, animated: Bool = false) {
        self.size = size
        let presentation = chatInteraction.presentation
        let settings = Settings(
            assistant: chatInteraction.mode.customChatContents?.kind.isAIAssistant == true, language: ObjectIdentifier(appCurrentLanguage).hashValue,
            theme: screen.theme?.identity, custom: chatInteraction.mode.customChatContents != nil, hasSidebar: ChatInputUIHooks.shared.isEntertainmentSidebarAvailable(window),
            hasClosedKeyboard: presentation.interfaceState.messageActionsState.closedButtonKeyboardMessageId != nil, canSetTimer: chatInteraction.hasSetDestructiveTimer,
            hasTimer: presentation.messageSecretTimeout != nil, secretChat: chatInteraction.peerId.namespace == Namespaces.Peer.SecretChat,
            emoji: presentation.isEmojiSection || presentation.state == .editing, keyboardClosed: ChatInputActionsShared.keyboardClosed(presentation),
            muted: FastSettings.isChannelMessagesMuted(chatInteraction.peerId), timerDuration: presentation.messageSecretTimeout?.timeout?.effectiveValue
        )
        let plan = document?.drive("fieldButtonsLayout", [
            loomD(size.width), loomD(size.height), settings.loomValue, ChatInputButtonsLoomMotion.record(transition), .bool(animated), composerNow
        ])
        visibleWidth = plan?.length("width") ?? 0
    }

    private func shown(_ id: String) -> LoomRecord? {
        guard case let .record(state)? = document?.planningRuntime.value(of: "fieldButtons") else { return nil }
        return state["buttons"]?.asList?.lazy.compactMap { value -> LoomRecord? in
            guard case let .record(button) = value, button["id"]?.asString == id, button["state"] == "shown" else { return nil }
            return button
        }.first
    }

    func buttonRegion(_ id: String) -> InteractionContentAnchor.Region? {
        shown(id) == nil ? nil : screen.elementRegion("tap." + id, skipHidden: true)
    }

    func showTimerMenu(_ items: [LoomMenuItem], anchor: InteractionContentAnchor.Region?, fromPress: Bool, pick: @escaping (Value) -> Void) {
        guard !items.isEmpty, let view = screen.menuView,
              let event = screen.menuEvent ?? (fromPress ? screen.pressEvent(rect: anchor?.rect ?? view.bounds, acceptsClick: view.runtime.isHandlingDirectInput) : Platform.current.input.currentEvent),
              let context = (chatInteraction.context as? LoomUIContextProviding)?.loomUI.context else { return }
        let options = LoomMenuOptions(event: event, anchor: anchor?.view ?? view)
        view.withMenu(options) {
            view.showMenu(items, context: context, media: nil, hasIcon: { _ in false }) { pick($0.reply) }
        }
    }

    func refreshMute() {
        updateLayout(size: size, transition: .immediate)
        onPlaceholderUpdate?()
    }

    func showEntertainment(hovering: Bool = false) {
        guard let button = shown("entertainments")?.inputFrame("frame"), let region = buttonRegion("entertainments"), let anchorView = screen.menuView else { return }
        let anchor = region.view.convert(region.rect, to: nil)
        let plan = ChatInputRootPlanner.shared.resolve("fieldButtonPopover", [Popover(
            width: size.width, buttonRight: button.maxX, buttonWidth: button.width, above: window?.contentHost.map { $0.bounds.height - anchor.maxY },
            windowHeight: chatInteraction.interactionContext.window.frame.height, hover: hovering, hidden: isHidden,
            custom: chatInteraction.mode.customChatContents != nil, sidebar: ChatInputUIHooks.shared.isEntertainmentSidebarVisible(window)
        ).loomValue], document: document)
        guard case let .record(popover)? = plan["popover"], let frame = ChatInputRootPlanner.rect(popover["frame"]),
              let x = popover["insetX"]?.asDouble, let y = popover["insetY"]?.asDouble else { return }
        let context = chatInteraction.context
        let controller: LoomScreenHost
        if (chatInteraction.presentation.state == .editing || chatInteraction.mode.customChatLink != nil),
           let emoji = LoomScreens.controller("entertainment.emojies", context: context, state: ["glassSurface": true], native: ["chatInteraction": chatInteraction]) as? LoomScreenController {
            controller = emoji
        } else {
            guard let panel = context.bindings.entertainment() as? LoomScreenHost else { return }
            controller = panel
            ChatInputUIHooks.shared.bindEntertainment(chatInteraction)
        }
        controller._frameRect = frame
        controller.view.frame = frame
        entertainmentPopover = LoomPopovers.show(controller, in: anchorView, rect: { [weak self, weak view = anchorView] in
            guard let current = self?.buttonRegion("entertainments"), current.view === view else { return nil }
            return current.rect
        }, edge: .maxX, inset: NSPoint(x: x, y: y), animation: popover["reveal"]?.isTruthy == true ? .bottomRight : .classic)
    }

    func closeEntertainment() { entertainmentPopover?.close(animated: false) }
}
