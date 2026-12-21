import ChatCore
import Cocoa
import LoomAppKit; import FoundationUtils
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
    static let entertainmentSize = NSMakeSize(40, 40)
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
    let chatInteraction: ChatInteraction
    let screen: ChatInputPartScreen
    var onPlaceholderUpdate: (() -> Void)?
    private var document: ChatInputDocumentHost? { screen.documentHost }
    private var slots = LoomRecord()
    private var entertainmentPopover: LoomPopoverHandle?
    private let hover = MetaDisposable()
    private var size: NSSize = .zero
    private(set) var visibleWidth: CGFloat = 0
    private var animatedNext = false

    var window: NSWindow? { screen.hostWindow }
    private var isInWindow: Bool { window != nil }
    func showTooltip(_ text: String, button: String) { screen.tooltip(text, at: "tap." + button) }

    var isHidden = false {
        didSet {
            if isHidden && !oldValue { hover.set(nil) }
        }
    }

    init?(chatInteraction: ChatInteraction) {
        guard let environment = (chatInteraction.context as? LoomUIContextProviding)?.loomUI,
              let screen = ChatInputPartScreen.fieldButtons(environment: environment, size: .zero) else { return nil }
        self.chatInteraction = chatInteraction
        self.screen = screen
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
        guard let button = command["button"]?.asString, screen.fieldButtonShown(button) else { return }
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
            animatedNext = animated && isInWindow
            let peer = value.peer
            slots = ChatInputRootPlanner.shared.resolve("fieldButtonsVisibility", [.record(LoomRecord([
                "empty": .bool(value.effectiveInput.inputText.isEmpty), "editing": .bool(value.interfaceState.editState != nil),
                "keyboard": .bool(ChatInputReplyKeyboardAppearance(value, document: document).toggle), "gift": .bool(value.hasGift), "custom": .bool(chatInteraction.mode.customChatContents != nil),
                "allowSuggestion": .bool(value.allowPostSuggestion), "suggestion": .bool(value.interfaceState.suggestPost != nil),
                "scheduled": .bool(value.hasScheduled), "hasPeer": .bool(peer != nil), "channel": .bool(peer?.isChannel == true),
                "canSend": .bool(peer?.canSendMessage(value.chatMode.isThreadMode) == true),
                "timer": .bool(chatInteraction.hasSetDestructiveTimer), "effect": .bool(value.interfaceState.messageEffect != nil),
                "secret": chatInteraction.peer.map { .bool($0.isSecretChat) } ?? .null,
                "assistant": .bool(chatInteraction.mode.customChatContents?.kind.isAIAssistant == true),
                "sidebar": .bool(ChatInputUIHooks.shared.isEntertainmentSidebarVisible(window)),
            ])), .record(slots)], document: document)
            updateLayout(size: size, transition: .immediate)
        } else if value.isEmojiSection != oldValue.isEmojiSection {
            updateLayout(size: size, transition: .immediate)
        }
    }

    private var languageRevision: Value { .int(ObjectIdentifier(appCurrentLanguage).hashValue) }

    func updateLayout(size: NSSize, transition: ContainedViewLayoutTransition) {
        self.size = size
        let presentation = chatInteraction.presentation
        let timerDuration = presentation.messageSecretTimeout?.timeout?.effectiveValue
        let settings: Value = .record(LoomRecord([
            "assistant": .bool(chatInteraction.mode.customChatContents?.kind.isAIAssistant == true),
            "language": languageRevision,
            "custom": .bool(chatInteraction.mode.customChatContents != nil),
            "hasSidebar": .bool(ChatInputUIHooks.shared.isEntertainmentSidebarAvailable(window)),
            "hasClosedKeyboard": .bool(presentation.interfaceState.messageActionsState.closedButtonKeyboardMessageId != nil),
            "canSetTimer": .bool(chatInteraction.hasSetDestructiveTimer),
            "hasTimer": .bool(presentation.messageSecretTimeout != nil),
            "secretChat": .bool(chatInteraction.peerId.namespace == Namespaces.Peer.SecretChat),
            "emoji": .bool(presentation.isEmojiSection || presentation.state == .editing),
            "keyboardClosed": .bool(ChatInputActionsShared.keyboardClosed(presentation)),
            "muted": .bool(FastSettings.isChannelMessagesMuted(chatInteraction.peerId)),
            "timerDuration": timerDuration.map { .int(Int($0)) } ?? .null,
        ]))
        let plan = ChatInputRootPlanner.shared.resolve("fieldButtonsLayout", [
            loomD(size.width), loomD(size.height), settings, .record(slots),
        ], document: document, theme: screen.theme)
        visibleWidth = CGFloat(plan["width"]?.asDouble ?? 0)
        let animated = animatedNext
        animatedNext = false
        screen.syncFieldButtons(items: plan["buttons"]?.asList ?? [], size: size, animated: animated, transition: transition)
    }

    func buttonRegion(_ id: String) -> InteractionContentAnchor.Region? {
        screen.fieldButtonShown(id) ? screen.elementRegion("tap." + id, skipHidden: true) : nil
    }

    func showTimerMenu(_ items: [LoomMenuItem], anchor: InteractionContentAnchor.Region?, fromPress: Bool, pick: @escaping (Value) -> Void) {
        guard !items.isEmpty, let (anchor, event) = menuPresentation(anchor: anchor, fromPress: fromPress),
              let view = screen.menuView, let context = (chatInteraction.context as? LoomUIContextProviding)?.loomUI.context else { return }
        var options = LoomMenuOptions(event: event, anchor: anchor)
        options.announceAccessibility = { content in
            DispatchQueue.main.async { [weak content] in
                guard let content else { return }
                NSAccessibility.post(element: content, notification: .layoutChanged)
            }
        }
        view.withMenu(options) {
            view.showMenu(items, context: context, media: nil, hasIcon: { _ in false }) { pick($0.reply) }
        }
    }

    private func menuPresentation(anchor: InteractionContentAnchor.Region?, fromPress: Bool) -> (NSView, NSEvent)? {
        guard let view = anchor?.view ?? screen.menuView,
              let event = screen.menuEvent ?? (fromPress ? screen.pressEvent(rect: anchor?.rect ?? view.bounds, acceptsClick: screen.menuView?.runtime.isHandlingDirectInput == true) : Platform.current.input.nativeEvent) else { return nil }
        return (view, event)
    }

    func refreshMute() {
        updateLayout(size: size, transition: .immediate)
        onPlaceholderUpdate?()
    }

    func showEntertainment(hovering: Bool = false) {
        guard let button = screen.fieldButtonFrame(of: "entertainments"), let region = buttonRegion("entertainments"), let anchorView = screen.menuView else { return }
        let anchor = region.view.convert(region.rect, to: nil)
        let above: Value = window?.contentView.map { loomD($0.bounds.height - anchor.maxY) } ?? .null
        let plan = ChatInputRootPlanner.shared.resolve("fieldButtonPopover", [.record(LoomRecord([
            "width": loomD(size.width), "buttonRight": loomD(button.maxX), "hover": .bool(hovering),
            "buttonWidth": loomD(button.width), "above": above,
            "windowHeight": loomD(chatInteraction.interactionContext.window.frame.height), "hidden": .bool(isHidden),
            "custom": .bool(chatInteraction.mode.customChatContents != nil),
            "sidebar": .bool(ChatInputUIHooks.shared.isEntertainmentSidebarVisible(window)),
        ]))], document: document)
        guard case let .record(popover)? = plan["popover"], let frame = ChatInputRootPlanner.rect(popover["frame"]),
              let x = popover["insetX"]?.asDouble, let y = popover["insetY"]?.asDouble else { return }
        let controller = ChatInputUIHooks.shared.makeEntertainmentsPopover(chatInteraction)
        controller._frameRect = frame
        controller.view.frame = frame
        entertainmentPopover = LoomPopovers.show(controller, in: anchorView, rect: { [weak self, weak view = anchorView] in
            guard let current = self?.buttonRegion("entertainments"), current.view === view else { return nil }
            return current.rect
        }, edge: .maxX, inset: NSPoint(x: x, y: y), animation: popover["reveal"]?.isTruthy == true ? .bottomRight : .classic)
    }

    func closeEntertainment() { entertainmentPopover?.close(animated: false) }
}

extension ChatInputPartScreen {
    static func fieldButtons(environment: LoomUIEnvironment, size: NSSize) -> ChatInputPartScreen? {
        ChatInputPartScreen(.bundled(id: "chat.input.fieldbuttons", bundle: ChatInputPanelBundle.bundle), environment: environment, frame: NSRect(origin: .zero, size: size))
    }

    private func fieldButton(_ id: String) -> LoomRecord? {
        guard case let .record(state)? = value(of: "s") else { return nil }
        for case let .record(button) in state["buttons"]?.asList ?? [] where button["id"]?.asString == id && button["state"] != "gone" {
            return button
        }
        return nil
    }

    func fieldButtonShown(_ id: String) -> Bool { fieldButton(id)?["state"] == "shown" }
    func fieldButtonFrame(of id: String) -> NSRect? { ChatInputRootPlanner.rect(fieldButton(id)?["frame"]) }

    func syncFieldButtons(items: [Value], size: NSSize, animated: Bool, transition: ContainedViewLayoutTransition) {
        guard case let .record(old)? = value(of: "s") else { return }
        let move = ChatInputButtonsLoomMotion.record(transition)
        if old["w"] == loomD(size.width), old["h"] == loomD(size.height), old["move"] == move, old["buttons"] == .list(items) { return }
        let next: Value = ["w": loomD(size.width), "h": loomD(size.height), "buttons": .list(items), "move": move]
        let state = ChatInputRootPlanner.shared.resolve("fieldButtonUpdate", [
            .record(old), next, .bool(animated), .bool(onRender != nil), .double(CACurrentMediaTime())
        ], document: documentHost, cache: false)
        guard state != old, state["buttons"] != nil else { return }
        onRender = { [weak self] in
            guard let self else { return }
            self.onRender = nil
            guard let ticket = state["departure"], ticket != .null else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
                guard let self, let current = self.value(of: "s") else { return }
                let settled = ChatInputRootPlanner.shared.resolve("fieldButtonExpiry", [current, ticket], document: self.documentHost, cache: false)
                if settled["buttons"] != nil { self.handle("update", [.record(settled)]) }
            }
        }
        handle("update", [.record(state)])
    }
}
