import Cocoa
import ChatPermissions
import TGUIKit
import TelegramCore
import Translate
import SwiftSignalKit
import InputView
import Postbox
import TelegramContext
import TelegramTheme
import TelegramUtils
import TelegramMedia
import TelegramMediaUtils
import TelegramMediaResources
import InAppSettings
import Localization
import ColorPalette
import MessageUtils
import FoundationUtils
import ChatHistoryModel
import ChatModeTypes

public final class StarsSendActionView : Control {
    private var chatTheme: TelegramPresentationTheme?
    private var theme: TelegramPresentationTheme {
        return chatInputResolvedTheme(chatTheme)
    }

    public override func updateLocalizationAndTheme(theme: PresentationTheme) {
        self.chatTheme = theme as? TelegramPresentationTheme
        super.updateLocalizationAndTheme(theme: theme)
    }
    private static let horizontalInset: CGFloat = 8
    private static let contentSpacing: CGFloat = 4

    public let text: TextView = TextView()
    public let image: ImageView = ImageView()
    private var loom: ChatInputPaidStarsLoomHost?
    private var loomContext: (any AccountContextProtocol)?
    private var price: Int64?

    func enableLoom(context: any AccountContextProtocol) {
        guard loomContext == nil else { return }
        loomContext = context
        text.isHidden = true
        image.isHidden = true
        if let price {
            update(price: price, context: context, animated: false)
        }
        needsLayout = true
    }

    public required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        addSubview(text)
        addSubview(image)

        text.userInteractionEnabled = false
        text.isSelectable = false

        image.isEventLess = true
        image.isAccessibilityDecorative = true

    }

    public required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    public func update(price: Int64, context: any AccountContextProtocol, animated: Bool) {
        self.price = price
        self.backgroundColor = loomContext != nil ? .clear : theme.colors.accent

        self.scaleOnClick = loomContext == nil

        let layout = TextViewLayout(.initialize(string: price.prettyNumber, color: theme.colors.underSelectedColor, font: .medium(.text)))
        layout.measure(width: .greatestFiniteMagnitude)

        let star = theme.icons.chat_input_star
        let contentWidth: CGFloat
        if loomContext != nil {
            contentWidth = star.systemSize.width + Self.contentSpacing + layout.layoutSize.width
        } else {
            updateLegacyContent(layout, star: star)
            contentWidth = image.frame.width + Self.contentSpacing + text.frame.width
        }
        setFrameSize(NSMakeSize(max(ChatInputSendModel.fieldSize.width, contentWidth + Self.horizontalInset * 2), ChatInputSendModel.fieldSize.height))

        if loom == nil, let context = loomContext {
            if let host = makeLoomHost(context: context, price: price, layout: layout) {
                loom = host
                host.onSend = { [weak self] in
                    self?.send(event: .Click)
                }
                addSubview(host.view)
            } else {
                loomContext = nil
                updateLegacyContent(layout, star: star)
                text.isHidden = false
                image.isHidden = false
                backgroundColor = theme.colors.accent
                scaleOnClick = true
                needsLayout = true
            }
        }

        layer?.cornerRadius = loomContext != nil ? 0 : frame.height / 2
        loom?.update(price: price, theme: theme, text: layout, size: frame.size, animated: animated)
    }

    private func updateLegacyContent(_ layout: TextViewLayout, star: CGImage) {
        text.update(layout)
        image.image = star
        image.sizeToFit()
    }

    private func makeLoomHost(context: any AccountContextProtocol, price: Int64, layout: TextViewLayout) -> ChatInputPaidStarsLoomHost? {
        return ChatInputPaidStarsLoomHost(context: context, price: price, theme: theme, text: layout, size: frame.size)
    }

    public override func layout() {
        super.layout()
        loom?.view.frame = bounds
        guard loomContext == nil else { return }
        let contentWidth = image.frame.width + Self.contentSpacing + text.frame.width
        image.centerY(x: floorToScreenPixels(backingScaleFactor, (frame.width - contentWidth) / 2))
        text.centerY(x: image.frame.maxX + Self.contentSpacing)
    }
}

enum ChatInputActionsShared {
    static let extraButtonSize: CGFloat = 40
    static let entertainmentSize = NSMakeSize(40, 40)
    static let assistantTightening: CGFloat = 8
    static let extraOrder: [String] = ["shortcuts", "keyboard", "mute", "gift", "suggestPost", "scheduled", "secretTimer"]
    static let press: [String: CGFloat] = ["entertainments": 1, "shortcuts": 1.03, "keyboard": 1, "mute": 1.03, "gift": 1.03, "suggestPost": 1.03, "scheduled": 1, "secretTimer": 1]

    struct Visibility: Equatable {
        var mute: Bool?
        var keyboard: Bool
        var gift: Bool
        var suggestPost: Bool
        var scheduled: Bool
        var secretTimer: Bool
    }

    static func needsUpdate(_ value: ChatPresentationInterfaceState, _ oldValue: ChatPresentationInterfaceState, animated: Bool) -> Bool {
        return value.interfaceState != oldValue.interfaceState || !animated || value.inputQueryResult != oldValue.inputQueryResult || value.inputContext != oldValue.inputContext || value.sidebarEnabled != oldValue.sidebarEnabled || value.sidebarShown != oldValue.sidebarShown || value.layout != oldValue.layout || value.isKeyboardActive != oldValue.isKeyboardActive || value.isKeyboardShown != oldValue.isKeyboardShown || value.slowMode != oldValue.slowMode || value.hasScheduled != oldValue.hasScheduled || value.messageSecretTimeout != oldValue.messageSecretTimeout || value.boostNeed != oldValue.boostNeed || value.restrictedByBoosts != oldValue.restrictedByBoosts || value.interfaceState.messageEffect != oldValue.interfaceState.messageEffect || value.sendPaidMessageStars != oldValue.sendPaidMessageStars || value.hasGift != oldValue.hasGift || value.allowPostSuggestion != oldValue.allowPostSuggestion || value.interfaceState.suggestPost != oldValue.interfaceState.suggestPost
    }

    static func visibility(_ value: ChatPresentationInterfaceState, chatInteraction: ChatInteraction) -> Visibility {
        var mute: Bool?
        if let peer = value.peer {
            mute = peer.isChannel && peer.canSendMessage(value.chatMode.isThreadMode) && value.effectiveInput.inputText.isEmpty && value.interfaceState.editState == nil
        }
        let inputIsEmpty = value.effectiveInput.inputText.isEmpty
        return Visibility(
            mute: mute,
            keyboard: value.isKeyboardActive,
            gift: value.hasGift && inputIsEmpty && chatInteraction.mode.customChatContents == nil,
            suggestPost: value.allowPostSuggestion && value.interfaceState.suggestPost == nil,
            scheduled: value.hasScheduled && value.effectiveInput.inputText.isEmpty && value.interfaceState.editState == nil,
            secretTimer: chatInteraction.hasSetDestructiveTimer && value.interfaceState.messageEffect == nil
        )
    }

    static func usesEntertainmentPopover(_ chatInteraction: ChatInteraction) -> Bool {
        return chatInteraction.mode.customChatContents != nil
    }

    static func hidesEntertainment(_ chatInteraction: ChatInteraction) -> Bool {
        return chatInteraction.mode.customChatContents?.kind.isAIAssistant == true
    }

    static func entertainmentWidth(_ chatInteraction: ChatInteraction, width: CGFloat) -> CGFloat {
        return hidesEntertainment(chatInteraction) ? -assistantTightening : width
    }

    static func entertainmentImage(_ chatInteraction: ChatInteraction, theme: TelegramPresentationTheme) -> CGImage {
        return chatInteraction.presentation.isEmojiSection || chatInteraction.presentation.state == .editing ? theme.icons.chatEntertainment : theme.icons.chatEntertainmentSticker
    }

    static func entertainmentLabel(_ chatInteraction: ChatInteraction) -> String {
        return chatInteraction.presentation.isEmojiSection || chatInteraction.presentation.state == .editing ? L.voiceOver.commonEmoji : L.voiceOver.stickers
    }

    static func muteImage(_ chatInteraction: ChatInteraction, theme: TelegramPresentationTheme) -> CGImage {
        return !FastSettings.isChannelMessagesMuted(chatInteraction.peerId) ? theme.icons.inputChannelMute : theme.icons.inputChannelUnmute
    }

    static func muteLabel(_ chatInteraction: ChatInteraction) -> String {
        return FastSettings.isChannelMessagesMuted(chatInteraction.peerId) ? L.voiceOver.silentPostOn : L.voiceOver.silentPostOff
    }

    static func toggleMute(_ chatInteraction: ChatInteraction, tooltipAnchor: NSView?) {
        FastSettings.toggleChannelMessagesMuted(chatInteraction.peerId)
        let isMuted = FastSettings.isChannelMessagesMuted(chatInteraction.peerId)
        if let tooltipAnchor {
            tooltip(for: tooltipAnchor, text: isMuted ? L.messages.silentTooltipSilent : L.messages.silentTooltip)
        }
    }

    static func keyboardImage(_ value: ChatPresentationInterfaceState, theme: TelegramPresentationTheme) -> CGImage? {
        guard let keyboardMessage = value.keyboardButtonsMessage else { return nil }
        if let closedId = value.interfaceState.messageActionsState.closedButtonKeyboardMessageId, closedId == keyboardMessage.id {
            return theme.icons.chatDisabledReplyMarkup
        }
        return theme.icons.chatActiveReplyMarkup
    }

    static func toggleKeyboard(_ chatInteraction: ChatInteraction) {
        let keyboardId = chatInteraction.presentation.keyboardButtonsMessage?.id
        chatInteraction.update({$0.updatedInterfaceState({$0.withUpdatedMessageActionsState({ actions in
            let nid = actions.closedButtonKeyboardMessageId != nil ? nil : keyboardId
            return actions.withUpdatedClosedButtonKeyboardMessageId(nid)
        })})})
    }

    static func shortcutsImage(_ toggle: ChatCustomActionChipsToggle?, theme: TelegramPresentationTheme) -> CGImage {
        let color = toggle?.isShown == true ? theme.colors.accent : theme.colors.text
        return ChatInputChipsView.symbol("square.grid.2x2", color: color, size: 19, weight: .regular) ?? theme.icons.chatActiveReplyMarkup
    }

    static func shortcutsHelp(_ toggle: ChatCustomActionChipsToggle?) -> String {
        return toggle?.isShown == true ? L.chat.inputActionsViewHideShortcuts : L.chat.inputActionsViewShowShortcuts
    }

    static func secretTimerText(_ value: ChatPresentationInterfaceState) -> String? {
        return (value.messageSecretTimeout?.timeout?.effectiveValue).map { shortTimeIntervalString(value: $0) }
    }

    static func secretTimerImage(_ text: String?, theme: TelegramPresentationTheme) -> CGImage {
        if let text {
            return theme.chat.messageSecretTimer(text)
        }
        return theme.icons.chatSecretTimer
    }

    static func secretTimerLabel(_ chatInteraction: ChatInteraction) -> String {
        if let timeout = chatInteraction.presentation.messageSecretTimeout?.timeout?.effectiveValue {
            return L.voiceOver.selfDestructTimerOn(autoremoveLocalized(Int(timeout)))
        }
        return L.voiceOver.selfDestructTimerOff
    }

    static func layout(size: NSSize, entertainmentWidth: CGFloat, extras: [(height: CGFloat, hidden: Bool)]) -> (entertainment: NSRect, extras: [NSRect]) {
        let entertainment = entertainmentSize
        let bottomY = size.height - entertainment.height
        var x = size.width - entertainmentWidth
        let entertainmentFrame = NSMakeRect(x, bottomY, entertainment.width, entertainment.height)
        var frames: [NSRect] = []
        for extra in extras {
            frames.append(NSMakeRect(x - extraButtonSize, bottomY + (entertainment.height - extra.height) / 2, extraButtonSize, extra.height))
            if !extra.hidden {
                x -= extraButtonSize
            }
        }
        return (entertainmentFrame, frames)
    }

    static func visibleWidth(entertainmentWidth: CGFloat, shown: Int) -> CGFloat {
        return max(0, entertainmentWidth + CGFloat(shown) * extraButtonSize)
    }

    static func entertainmentPopoverRect(_ chatInteraction: ChatInteraction) -> NSRect {
        return NSMakeRect(0, 0, 350, min(max(chatInteraction.interactionContext.window.frame.height - 250, 300), 550))
    }

    static func showEntertainment(_ chatInteraction: ChatInteraction, for control: Control, inset: NSPoint) {
        let controller = ChatInputUIHooks.shared.makeEntertainmentsPopover(chatInteraction)
        let rect = entertainmentPopoverRect(chatInteraction)
        controller._frameRect = rect
        controller.view.frame = rect
        showPopover(for: control, with: controller, edge: .maxX, inset: inset, delayBeforeShown: 0.0)
    }

    static func secretTimerItems(_ chatInteraction: ChatInteraction) -> [ContextMenuItem] {
        var items:[ContextMenuItem] = []
        if chatInteraction.hasSetDestructiveTimer {
            if chatInteraction.presentation.messageSecretTimeout != nil {
                items.append(ContextMenuItem(L.secretTimer.off, handler: { [weak chatInteraction] in
                    chatInteraction?.setChatMessageAutoremoveTimeout(nil)
                }))
            }
        }
        if chatInteraction.peerId.namespace == Namespaces.Peer.SecretChat {
            for i in 0 ..< 30 {
                items.append(ContextMenuItem(L.timer.seconds(i + 1), handler: { [weak chatInteraction] in
                    chatInteraction?.setChatMessageAutoremoveTimeout(Int32(i + 1))
                }))
            }
            for i in [1, 2, 3, 4, 5, 10, 15, 30] {
                items.append(ContextMenuItem(L.timer.minutes(i), handler: { [weak chatInteraction] in
                    chatInteraction?.setChatMessageAutoremoveTimeout(Int32(i) * 60)
                }))
            }
            for i in [1, 2, 3, 5, 8, 12, 24] {
                items.append(ContextMenuItem(L.timer.hours(i), handler: { [weak chatInteraction] in
                    chatInteraction?.setChatMessageAutoremoveTimeout(Int32(i) * 60 * 60)
                }))
            }
            for i in [1, 2, 3, 4, 5, 6] {
                items.append(ContextMenuItem(L.timer.days(i), handler: { [weak chatInteraction] in
                    chatInteraction?.setChatMessageAutoremoveTimeout(Int32(i) * 60 * 60 * 24)
                }))
            }
            items.append(ContextMenuItem(L.timer.weeks(1), handler: { [weak chatInteraction] in
                chatInteraction?.setChatMessageAutoremoveTimeout(Int32(1) * 60 * 60 * 24 * 7)
            }))
        }
        return items
    }

    static func menu(_ items: [ContextMenuItem]) -> ContextMenu? {
        guard !items.isEmpty else { return nil }
        let menu = ContextMenu()
        for item in items {
            menu.addItem(item)
        }
        return menu
    }
}

final class ChatInputActionsModel {
    private struct Extra {
        var image: CGImage?
        var height: CGFloat
        var present: Bool
        var hidden: Bool
    }

    let chatInteraction: ChatInteraction
    let host: ChatInputFieldButtonsLoomHost
    var onPlaceholderUpdate: (() -> Void)?
    private var chatTheme: TelegramPresentationTheme?
    private var theme: TelegramPresentationTheme {
        return chatInputResolvedTheme(chatTheme)
    }
    private var extras: [String: Extra] = [:]
    private var entertainmentHidden = false
    private var entertainmentSelected = false
    private(set) var secretMenuOnClick = false
    private var secretTimerImageKey: String?
    private(set) var shortcutsToggle: ChatCustomActionChipsToggle?
    private let shortcutsDisposable = MetaDisposable()
    private var anchors: [String: ChatInputActionAnchor] = [:]
    let hover = ChatInputHoverDelay()
    private var size: NSSize = .zero
    private var animatedNext = false

    var screen: ChatInputPartScreen {
        host.screen
    }

    var isHidden: Bool = false {
        didSet {
            guard isHidden != oldValue else { return }
            host.screen.view.isHidden = isHidden
            if isHidden {
                hover.cancel()
            }
        }
    }

    init?(chatInteraction: ChatInteraction) {
        weak var owner: ChatInputActionsModel?
        guard let host = ChatInputFieldButtonsLoomHost(context: chatInteraction.context, size: .zero, libraries: ChatInputActionsLoomLibrary.make { owner }) else { return nil }
        self.chatInteraction = chatInteraction
        self.host = host
        host.screen.role = "fieldbuttons"
        for id in ChatInputActionsShared.extraOrder {
            let initiallyShown = id == "keyboard" || id == "gift"
            extras[id] = Extra(image: nil, height: ChatInputActionsShared.extraButtonSize, present: initiallyShown, hidden: false)
        }
        owner = self
        if let contents = chatInteraction.mode.customChatContents {
            shortcutsDisposable.set((contents.actionChipsToggle |> deliverOnMainQueue).start(next: { [weak self] toggle in
                self?.updateShortcuts(toggle, animated: true)
            }))
        }
        updateLocalizationAndTheme(theme: theme)
    }

    deinit {
        shortcutsDisposable.dispose()
        for anchor in anchors.values {
            anchor.removeFromSuperview()
        }
    }

    var window: NSWindow? {
        host.screen.hostWindow
    }

    func attach(to document: ChatInputDocumentHost) {
        host.screen.attach(to: document, role: "fieldbuttons")
    }

    private var isInWindow: Bool {
        window != nil
    }

    func updateLocalizationAndTheme(theme: PresentationTheme) {
        chatTheme = theme as? TelegramPresentationTheme
        let theme = self.theme
        let mute = ChatInputActionsShared.muteImage(chatInteraction, theme: theme)
        extras["mute"]?.image = mute
        extras["mute"]?.height = mute.backingSize.height
        let keyboard = theme.icons.chatActiveReplyMarkup
        extras["keyboard"]?.image = ChatInputActionsShared.keyboardImage(chatInteraction.presentation, theme: theme) ?? keyboard
        extras["keyboard"]?.height = keyboard.backingSize.height
        let gift = theme.icons.chat_input_send_gift
        extras["gift"]?.image = gift
        extras["gift"]?.height = gift.backingSize.height
        let suggest = theme.icons.chat_input_suggest_post
        extras["suggestPost"]?.image = suggest
        extras["suggestPost"]?.height = suggest.backingSize.height
        extras["shortcuts"]?.image = ChatInputActionsShared.shortcutsImage(shortcutsToggle, theme: theme)
        extras["shortcuts"]?.height = ChatInputActionsShared.extraButtonSize
        if extras["scheduled"]?.present == true {
            extras["scheduled"]?.image = theme.icons.chatInputScheduled
        }
        updateSecretTimerImage(chatInteraction.presentation)
        updateLayout(size: size, transition: .immediate)
    }

    private func updateShortcuts(_ toggle: ChatCustomActionChipsToggle?, animated: Bool) {
        shortcutsToggle = toggle
        extras["shortcuts"]?.image = ChatInputActionsShared.shortcutsImage(toggle, theme: theme)
        setExtra("shortcuts", hidden: toggle == nil)
        animatedNext = animated && isInWindow
        updateLayout(size: size, transition: animated && isInWindow ? .animated(duration: 0.2, curve: .easeOut) : .immediate)
    }

    private func updateSecretTimerImage(_ value: ChatPresentationInterfaceState) {
        guard extras["secretTimer"]?.present == true else {
            secretTimerImageKey = nil
            return
        }
        let text = ChatInputActionsShared.secretTimerText(value)
        let key = "\(ObjectIdentifier(theme))_\(text ?? "")"
        if key == secretTimerImageKey {
            return
        }
        secretTimerImageKey = key
        extras["secretTimer"]?.image = ChatInputActionsShared.secretTimerImage(text, theme: theme)
    }

    private func setExtra(_ id: String, hidden: Bool) {
        guard var extra = extras[id] else { return }
        let currentlyHidden = !extra.present || extra.hidden
        guard currentlyHidden != hidden else { return }
        extra.present = true
        extra.hidden = hidden
        extras[id] = extra
    }

    private func create(_ id: String, image: CGImage, height: CGFloat) {
        guard var extra = extras[id], !extra.present else { return }
        extra.present = true
        extra.hidden = false
        extra.image = image
        extra.height = height
        extras[id] = extra
    }

    private func remove(_ id: String) {
        extras[id]?.present = false
        extras[id]?.hidden = false
        anchors[id]?.removeFromSuperview()
        anchors[id] = nil
    }

    func applyPresentation(_ value: ChatPresentationInterfaceState, oldValue: ChatPresentationInterfaceState, animated: Bool) {
        if ChatInputActionsShared.needsUpdate(value, oldValue, animated: animated) {
            animatedNext = animated && isInWindow
            let visibility = ChatInputActionsShared.visibility(value, chatInteraction: chatInteraction)
            if visibility.secretTimer {
                if extras["secretTimer"]?.present != true {
                    secretTimerImageKey = nil
                    create("secretTimer", image: theme.icons.chatSecretTimer, height: ChatInputActionsShared.extraButtonSize)
                }
                if let peer = chatInteraction.peer {
                    secretMenuOnClick = peer.isSecretChat
                }
            } else if extras["secretTimer"]?.present == true {
                remove("secretTimer")
            }
            updateSecretTimerImage(value)
            if let mute = visibility.mute {
                setExtra("mute", hidden: !mute)
            }
            entertainmentHidden = ChatInputActionsShared.hidesEntertainment(chatInteraction)
            entertainmentSelected = !ChatInputActionsShared.usesEntertainmentPopover(chatInteraction) && ChatInputUIHooks.shared.isEntertainmentSidebarVisible(window)
            setExtra("keyboard", hidden: !visibility.keyboard)
            setExtra("gift", hidden: !visibility.gift)
            setExtra("suggestPost", hidden: !visibility.suggestPost)
            if let image = ChatInputActionsShared.keyboardImage(value, theme: theme) {
                extras["keyboard"]?.image = image
            }
            if visibility.scheduled {
                let image = theme.icons.chatInputScheduled
                create("scheduled", image: image, height: image.backingSize.height)
            } else if extras["scheduled"]?.present == true {
                remove("scheduled")
            }
            updateLayout(size: size, transition: .immediate)
        } else if value.isEmojiSection != oldValue.isEmojiSection {
            updateLayout(size: size, transition: .immediate)
        }
    }

    private var entertainmentWidth: CGFloat {
        return ChatInputActionsShared.entertainmentWidth(chatInteraction, width: ChatInputActionsShared.entertainmentSize.width)
    }

    private var orderedExtras: [(id: String, extra: Extra)] {
        return ChatInputActionsShared.extraOrder.compactMap { id in
            guard let extra = extras[id], extra.present else { return nil }
            return (id, extra)
        }
    }

    var visibleWidth: CGFloat {
        let shown = orderedExtras.reduce(0) { $1.extra.hidden ? $0 : $0 + 1 }
        return ChatInputActionsShared.visibleWidth(entertainmentWidth: entertainmentWidth, shown: shown)
    }

    func updateLayout(size: NSSize, transition: ContainedViewLayoutTransition) {
        self.size = size
        let ordered = orderedExtras
        let frames = ChatInputActionsShared.layout(size: size, entertainmentWidth: entertainmentWidth, extras: ordered.map { ($0.extra.height, $0.extra.hidden) })
        var items: [ChatInputFieldButtonsLoomItem] = []
        if !entertainmentHidden {
            items.append(ChatInputFieldButtonsLoomItem(id: "entertainments", frame: frames.entertainment, shown: true, image: ChatInputActionsShared.entertainmentImage(chatInteraction, theme: theme), hoverHighlight: true, selected: entertainmentSelected, press: 1, help: "", label: ChatInputActionsShared.entertainmentLabel(chatInteraction), hoverOpen: true))
        }
        for ((id, extra), frame) in zip(ordered, frames.extras) {
            items.append(ChatInputFieldButtonsLoomItem(id: id, frame: frame, shown: !extra.hidden, image: extra.image, hoverHighlight: false, selected: false, press: ChatInputActionsShared.press[id] ?? 1, help: id == "shortcuts" ? ChatInputActionsShared.shortcutsHelp(shortcutsToggle) : "", label: label(id), hoverOpen: false, holdBehavior: holdBehavior(id)))
        }
        let animated = animatedNext
        animatedNext = false
        host.sync(items: items, size: size, animated: animated, transition: transition)
        for (id, anchor) in anchors {
            if let frame = host.frame(of: id), anchor.frame != frame {
                anchor.frame = frame
            }
        }
    }

    private func holdBehavior(_ id: String) -> ChatInputFieldButtonsLoomItem.HoldBehavior {
        switch id {
        case "shortcuts": return .menu
        case "secretTimer": return secretMenuOnClick ? .menu : .suppressTap
        case "keyboard", "gift", "suggestPost": return .activateOnRelease
        default: return .suppressTap
        }
    }

    private func label(_ id: String) -> String {
        switch id {
        case "shortcuts":
            return L.chat.inputActionsViewShortcuts
        case "keyboard":
            return L.voiceOver.botKeyboard
        case "mute":
            return ChatInputActionsShared.muteLabel(chatInteraction)
        case "gift":
            return L.voiceOver.commonGift
        case "suggestPost":
            return L.voiceOver.suggestPost
        case "scheduled":
            return L.voiceOver.scheduledMessages
        case "secretTimer":
            return ChatInputActionsShared.secretTimerLabel(chatInteraction)
        default:
            return ""
        }
    }

    func anchor(_ id: String) -> ChatInputActionAnchor? {
        guard let frame = host.frame(of: id) else { return nil }
        var current = anchors[id]
        let anchor = ChatInputActionAnchor.place(&current, screen: host.screen, rect: frame)
        anchors[id] = current
        return anchor?.superview != nil ? anchor : nil
    }

    var emojiView: NSView? {
        anchor("entertainments")
    }

    func toggleKeyboard() {
        ChatInputActionsShared.toggleKeyboard(chatInteraction)
    }

    func secretTimerItems() -> [ContextMenuItem] {
        ChatInputActionsShared.secretTimerItems(chatInteraction)
    }

    func showMenu(_ menu: ContextMenu?, anchor: NSView?, fromPress: Bool = false) {
        guard let menu, let anchor = anchor ?? screen.menuAnchor else { return }
        guard let event = screen.menuEvent ?? (fromPress ? menuPressEvent(on: anchor) : NSApp.currentEvent) else { return }
        AppMenu.show(menu: menu, event: event, for: anchor)
    }

    private func menuPressEvent(on anchor: NSView) -> NSEvent? {
        guard let window = anchor.window else { return nil }
        if screen.menuView?.runtime.isHandlingDirectInput == true,
           let event = NSApp.currentEvent, event.window === window,
           [.leftMouseDown, .leftMouseUp, .rightMouseDown, .rightMouseUp].contains(event.type) {
            return event
        }
        let point = anchor.convert(NSPoint(x: anchor.bounds.midX, y: anchor.bounds.midY), to: nil)
        return NSEvent.mouseEvent(with: .leftMouseDown, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)
    }

    func shortcutsMenu(_ anchor: NSView?) -> ContextMenu? {
        guard let anchor, let items = shortcutsToggle?.menu(anchor) else { return nil }
        return ChatInputActionsShared.menu(items)
    }

    func secretTimerMenu() -> ContextMenu {
        let menu = ContextMenu()
        for item in secretTimerItems() {
            menu.addItem(item)
        }
        return menu
    }

    func refreshMute() {
        let image = ChatInputActionsShared.muteImage(chatInteraction, theme: theme)
        extras["mute"]?.image = image
        extras["mute"]?.height = image.backingSize.height
        updateLayout(size: size, transition: .immediate)
        onPlaceholderUpdate?()
    }

    func entertainmentClick(_ anchor: ChatInputActionAnchor?) {
        if !ChatInputActionsShared.usesEntertainmentPopover(chatInteraction), ChatInputUIHooks.shared.isEntertainmentSidebarAvailable(window) {
            anchor?.popover?.animates = false
            anchor?.popover?.hide()
            chatInteraction.toggleSidebar()
        } else {
            showEntertainment(anchor)
        }
    }

    func showEntertainment(_ anchor: ChatInputActionAnchor?) {
        guard let anchor, let frame = host.frame(of: "entertainments") else { return }
        ChatInputActionsShared.showEntertainment(chatInteraction, for: anchor, inset: NSMakePoint(size.width - frame.maxX + 38, 10))
    }
}
