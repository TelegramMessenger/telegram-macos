import Cocoa
import TGUIKit
import TelegramContext
import TelegramTheme
import InputDataUI
import Localization
import LoomCore
import LoomUI
import SwiftSignalKit

final class ChatInputSelectionMorphAnchor: Control, MorphHoldObserving {
    var onHold: ((Bool) -> Void)?

    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }

    override func isAccessibilityElement() -> Bool {
        false
    }

    func morphHoldDidChange(_ isHeld: Bool) {
        onHold?(isHeld)
    }
}

final class ChatInputSelectionLoomHost {
    private final class Images: LoomImageSource {
        var delete: CGImage?
        var forward: CGImage?

        func handles(_ name: String) -> Bool {
            name.hasPrefix("chatSelection:")
        }

        func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
            update(name.hasPrefix("chatSelection:delete") ? delete : forward, false)
            return nil
        }
    }

    struct Button: Equatable {
        var frame: NSRect
        var image: CGImage?
        var alpha: CGFloat
        var enabled: Bool
        var label: String

        static func == (lhs: Button, rhs: Button) -> Bool {
            lhs.frame == rhs.frame && lhs.image === rhs.image && lhs.alpha == rhs.alpha && lhs.enabled == rhs.enabled && lhs.label == rhs.label
        }
    }

    struct Count: Equatable {
        var frame: NSRect
        var text: String
        var color: NSColor
        var textFrame: NSRect
    }

    struct Layout: Equatable {
        var size: NSSize
        var delete: Button
        var forward: Button
        var count: Count
    }

    let screen: ChatInputPartScreen
    private let images: Images
    private var last: Value
    private var lastHeld = false
    private var lastGlass: Value?
    var onTap: ((String) -> Void)?

    var view: NSView { screen.view }

    init?(context: any AccountContextProtocol, layout: Layout) {
        guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
        let images = Images()
        images.delete = layout.delete.image
        images.forward = layout.forward.image
        let record = Self.record(layout, transition: .immediate)
        let frame = NSRect(origin: .zero, size: layout.size)
        weak var owner: ChatInputSelectionLoomHost?
        let libraries = ChatInputPartsLoomLibrary.selection { owner }
        guard let screen = ChatInputPartScreen(.bundled(id: "chat.input.selection", bundle: .module), environment: environment, account: nil, frame: frame, state: ["s": record], libraries: libraries, images: images) else { return nil }
        self.screen = screen
        self.images = images
        self.last = record
        owner = self
    }

    func update(_ layout: Layout, transition: ContainedViewLayoutTransition) {
        images.delete = layout.delete.image
        images.forward = layout.forward.image
        transition.updateFrame(view: screen.view, frame: NSRect(origin: .zero, size: layout.size))
        let value = Self.record(layout, transition: transition)
        guard value != last else { return }
        last = value
        CATransaction.begin()
        CATransaction.setDisableActions(!transition.isAnimated)
        _ = screen.handle("update", [value])
        CATransaction.commit()
    }

    func glass(on: Bool, hidden: Bool, tint: NSColor, appearance: String) {
        let value: Value = .record(LoomRecord([
            "on": .bool(on),
            "hidden": .bool(hidden),
            "tint": ChatInputRootGlassLoomHost.tintValue(tint),
            "appearance": .string(appearance),
        ]))
        guard value != lastGlass else { return }
        lastGlass = value
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        _ = screen.handle("glass", [value])
        CATransaction.commit()
    }

    func hold(_ held: Bool) {
        guard held != lastHeld else { return }
        lastHeld = held
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        _ = screen.handle("hold", [.bool(held)])
        CATransaction.commit()
    }

    static func motion(_ transition: ContainedViewLayoutTransition) -> Value {
        ChatInputButtonsLoomMotion.record(transition)
    }

    private static func imageName(_ key: String, _ image: CGImage?) -> String {
        guard let image else { return "" }
        return "chatSelection:\(key):\(UInt(bitPattern: ObjectIdentifier(image).hashValue))"
    }

    private static func button(_ button: Button, key: String) -> Value {
        let icon = button.image?.backingSize ?? .zero
        return .record(LoomRecord([
            "x": .double(Double(button.frame.minX)),
            "y": .double(Double(button.frame.minY)),
            "w": .double(Double(button.frame.width)),
            "h": .double(Double(button.frame.height)),
            "icon": .string(imageName(key, button.image)),
            "iconX": .double(Double((button.frame.width - icon.width) / 2)),
            "iconY": .double(Double((button.frame.height - icon.height) / 2)),
            "iconW": .double(Double(icon.width)),
            "iconH": .double(Double(icon.height)),
            "alpha": .double(Double(button.alpha)),
            "enabled": .bool(button.enabled),
            "label": .string(button.label),
        ]))
    }

    static func record(_ layout: Layout, transition: ContainedViewLayoutTransition) -> Value {
        let count = layout.count
        return .record(LoomRecord([
            "w": .double(Double(layout.size.width)),
            "h": .double(Double(layout.size.height)),
            "motion": motion(transition),
            "delete": button(layout.delete, key: "delete"),
            "forward": button(layout.forward, key: "forward"),
            "count": .record(LoomRecord([
                "x": .double(Double(count.frame.minX)),
                "y": .double(Double(count.frame.minY)),
                "w": .double(Double(count.frame.width)),
                "h": .double(Double(count.frame.height)),
                "text": .string(count.text),
                "color": .string(ChatInputAccessoryLoomContent.color(count.color)),
                "textX": .double(Double(count.textFrame.minX)),
                "textY": .double(Double(count.textFrame.minY)),
                "textW": .double(Double(count.textFrame.width)),
                "textH": .double(Double(count.textFrame.height)),
            ])),
        ]))
    }
}

enum ChatInputPanelAnchors {
    static func attach(_ view: NSView, to screen: ChatInputPartScreen, frame: NSRect) {
        guard let parent = screen.menuAnchor ?? (screen.view.superview != nil ? screen.view : nil) else { return }
        if view.superview !== parent {
            parent.addSubview(view)
        }
        if view.frame != frame {
            view.frame = frame
        }
    }

    static func showMenu(_ menu: ContextMenu?, screen: ChatInputPartScreen) {
        guard let menu, let anchor = screen.menuAnchor ?? (screen.view.window != nil ? screen.view : nil), let event = screen.menuEvent ?? NSApp.currentEvent else { return }
        AppMenu.show(menu: menu, event: event, for: anchor)
    }
}

final class ChatInputPanelAnchor: View {
    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }

    override func isAccessibilityElement() -> Bool {
        false
    }
}

struct ChatInputSelectionPresentation: Equatable {
    let canDelete: Bool
    let canForward: Bool
    let count: Int
    let restriction: String?

    init?(_ state: ChatPresentationInterfaceState) {
        guard let selection = state.selectionState else { return nil }
        count = selection.selectedIds.count
        if state.reportMode != nil {
            canDelete = true
            canForward = count > 0
            restriction = nil
        } else {
            canDelete = state.canInvokeBasicActions.delete
            canForward = state.canInvokeBasicActions.forward
            restriction = canForward ? nil : MessageActionsPanelView.restrictionText(for: state)
        }
    }
}

extension ChatInteraction {
    var selectionPanelUpdates: Signal<ChatInputSelectionPresentation?, NoError> {
        let selection = presentationUpdates
            |> deliverOnMainQueue
            |> map { ChatInputSelectionPresentation($0.value) }
            |> distinctUntilChanged
        let coalesced = selection |> mapToSignal { update in
            Signal<ChatInputSelectionPresentation?, NoError>.single(update) |> delay(0, queue: .mainQueue())
        }
        return coalesced |> distinctUntilChanged
    }
}

struct ChatInputSelectionDisplay {
    var canDelete: Bool
    var canForward: Bool
    var forwardEnabled: Bool
    var text: String
    var color: NSColor
    var restriction: String?

    static func make(_ presentation: ChatPresentationInterfaceState, theme: TelegramPresentationTheme) -> ChatInputSelectionDisplay? {
        guard let selection = ChatInputSelectionPresentation(presentation) else { return nil }
        return make(canDelete: selection.canDelete, canForward: selection.canForward, count: selection.count, restriction: selection.restriction, theme: theme)
    }

    static func make(canDelete: Bool, canForward: Bool, count: Int, restriction: String?, theme: TelegramPresentationTheme) -> ChatInputSelectionDisplay {
        let text = count == 0 ? L.message.actionsPanelEmptySelected : L.message.actionsPanelSelectedCount(count)
        let color = (!canForward && !canDelete) || count == 0
            ? theme.colors.grayText
            : theme.colors.text
        return ChatInputSelectionDisplay(canDelete: canDelete, canForward: canForward, forwardEnabled: canForward || (count > 0 && restriction != nil), text: text, color: color, restriction: restriction)
    }
}

final class ChatInputSelectionLayoutCache {
    private var icons: (ink: NSColor, delete: CGImage, forward: CGImage)?
    private var countLayout: (text: String, color: NSColor, layout: TextViewLayout)?

    static let edge: CGFloat = 12
    static let gap: CGFloat = 10
    static let button = NSMakeSize(40, 40)

    static func frames(size: NSSize) -> (delete: NSRect, forward: NSRect, maxTextWidth: CGFloat, contentHeight: CGFloat) {
        let contentHeight = size.height - ChatInputView.inputBottomInset
        let delete = NSMakeRect(edge, 0, button.width, button.height)
        let forward = NSMakeRect(size.width - edge - button.width, 0, button.width, button.height)
        return (delete, forward, forward.minX - gap - delete.maxX - gap - 20, contentHeight)
    }

    func images(ink: NSColor) -> (delete: CGImage, forward: CGImage) {
        if let icons, icons.ink == ink {
            return (icons.delete, icons.forward)
        }
        let delete = TelegramThemeHooks.shared.image(.iconMessageActionPanelDelete).precomposed(ink)
        let forward = TelegramThemeHooks.shared.image(.iconMessageActionPanelForward).precomposed(ink)
        icons = (ink, delete, forward)
        return (delete, forward)
    }

    func layout(size: NSSize, display: ChatInputSelectionDisplay, ink: NSColor, deleteFrame: NSRect, forwardFrame: NSRect, maxTextWidth: CGFloat, contentHeight: CGFloat) -> ChatInputSelectionLoomHost.Layout {
        let images = images(ink: ink)
        let layout: TextViewLayout
        if let current = countLayout, current.text == display.text, current.color == display.color {
            layout = current.layout
        } else {
            layout = TextViewLayout(.initialize(string: display.text, color: display.color, font: .medium(.title)), maximumNumberOfLines: 1, truncationType: .middle)
            countLayout = (display.text, display.color, layout)
        }
        layout.measure(width: maxTextWidth)
        let textSize = layout.layoutSize
        let containerWidth = textSize.width + 20
        let containerFrame = NSMakeRect((size.width - containerWidth) / 2, 0, containerWidth, contentHeight)
        let textFrame = NSMakeRect(round((containerFrame.width - textSize.width) / 2), round((containerFrame.height - textSize.height) / 2), textSize.width, textSize.height)
        return ChatInputSelectionLoomHost.Layout(
            size: size,
            delete: .init(frame: deleteFrame, image: images.delete, alpha: display.canDelete ? 1.0 : 0.3, enabled: display.canDelete, label: L.voiceOver.messageContextDelete),
            forward: .init(frame: forwardFrame, image: images.forward, alpha: display.canForward ? 1.0 : 0.3, enabled: display.forwardEnabled, label: L.voiceOver.messageContextForward),
            count: .init(frame: containerFrame, text: display.text, color: display.color, textFrame: textFrame)
        )
    }

    func layout(size: NSSize, display: ChatInputSelectionDisplay, ink: NSColor) -> ChatInputSelectionLoomHost.Layout {
        let frames = Self.frames(size: size)
        return layout(size: size, display: display, ink: ink, deleteFrame: frames.delete, forwardFrame: frames.forward, maxTextWidth: frames.maxTextWidth, contentHeight: frames.contentHeight)
    }

    static func perform(_ id: String, display: ChatInputSelectionDisplay, chatInteraction: ChatInteraction, morphSource: @escaping () -> NSView?) {
        switch id {
        case "delete":
            guard display.canDelete else { return }
            chatInteraction.deleteSelectedMessages(morphSource: morphSource)
        case "forward":
            guard display.forwardEnabled else { return }
            if !chatInteraction.presentation.canInvokeBasicActions.forward, let text = display.restriction {
                chatInteraction.showRestrictionToast(text)
            } else {
                chatInteraction.forwardSelectedMessages()
            }
        default:
            break
        }
    }
}

final class ChatInputSelectionProvider {
    private weak var chatInteraction: ChatInteraction?
    private let role: String
    let host: ChatInputSelectionLoomHost
    private let cache = ChatInputSelectionLayoutCache()
    private let deleteAnchor = ChatInputSelectionMorphAnchor(frame: .zero)
    private var display: ChatInputSelectionDisplay?
    private var chatTheme: TelegramPresentationTheme
    private var size: NSSize = .zero
    private var lastLayout: ChatInputSelectionLoomHost.Layout?
    private var morphGlassHidden = false
    private let selectionDisposable = MetaDisposable()

    var screen: ChatInputPartScreen { host.screen }
    var view: NSView { host.view }

    init?(chatInteraction: ChatInteraction, theme: TelegramPresentationTheme, role: String = "selection") {
        let display = ChatInputSelectionDisplay.make(chatInteraction.presentation, theme: theme) ?? ChatInputSelectionDisplay.make(canDelete: false, canForward: false, count: 0, restriction: nil, theme: theme)
        let cache = ChatInputSelectionLayoutCache()
        guard let host = ChatInputSelectionLoomHost(context: chatInteraction.context, layout: cache.layout(size: NSMakeSize(200, 52), display: display, ink: theme.colors.text)) else { return nil }
        self.host = host
        self.role = role
        self.chatInteraction = chatInteraction
        self.chatTheme = theme
        self.display = display
        host.view.wantsLayer = true
        host.screen.role = role
        host.onTap = { [weak self] id in
            self?.perform(id)
        }
        deleteAnchor.onHold = { [weak host] held in
            host?.hold(held)
        }
        selectionDisposable.set(chatInteraction.selectionPanelUpdates.start(next: { [weak self] selection in
            guard let self, let selection else { return }
            self.display = ChatInputSelectionDisplay.make(canDelete: selection.canDelete, canForward: selection.canForward, count: selection.count, restriction: selection.restriction, theme: self.chatTheme)
            self.updateLayout(size: self.size, transition: .immediate)
        }))
        syncGlass()
    }

    deinit {
        invalidate()
    }

    func attach(to document: ChatInputDocumentHost, animated: Bool) {
        guard !screen.isAttached else { return }
        screen.view.removeFromSuperview()
        screen.attach(to: document, role: role, frame: NSRect(origin: .zero, size: size), animated: animated)
    }

    func detach(animated: Bool) {
        invalidate()
        screen.detach(fade: animated ? 0.2 : 0)
    }

    func invalidate() {
        selectionDisposable.dispose()
    }

    func updateLocalizationAndTheme(theme: TelegramPresentationTheme) {
        chatTheme = theme
        refresh()
    }

    private func refresh() {
        if let presentation = chatInteraction?.presentation, let display = ChatInputSelectionDisplay.make(presentation, theme: chatTheme) {
            self.display = display
        }
        syncGlass()
        updateLayout(size: size, transition: .immediate)
    }

    func updateLayout(size: NSSize, transition: ContainedViewLayoutTransition) {
        self.size = size
        if screen.isAttached, screen.roleFrame != NSRect(origin: .zero, size: size) {
            screen.roleFrame = NSRect(origin: .zero, size: size)
        }
        guard let display, size.width > 0, size.height > 0 else { return }
        let layout = cache.layout(size: size, display: display, ink: chatTheme.colors.text)
        lastLayout = layout
        host.update(layout, transition: transition)
        ChatInputPanelAnchors.attach(deleteAnchor, to: screen, frame: layout.delete.frame)
    }

    private func perform(_ id: String) {
        guard let chatInteraction, let display else { return }
        if let layout = lastLayout {
            ChatInputPanelAnchors.attach(deleteAnchor, to: screen, frame: layout.delete.frame)
        }
        ChatInputSelectionLayoutCache.perform(id, display: display, chatInteraction: chatInteraction, morphSource: { [weak self] in self?.deleteAnchor })
    }

    private func syncGlass() {
        let tint = chatTheme.colors.background.withAlphaComponent(0.4)
        host.glass(on: true, hidden: morphGlassHidden, tint: tint, appearance: ChatInputRootGlassLoomHost.appearance(chatTheme))
    }

    func glassMorphSlots(visible: Bool) -> ChatInputGlassSlots? {
        guard let layout = lastLayout else { return nil }
        return ChatInputGlassSlots(attach: layout.delete.frame, text: layout.count.frame, voice: layout.forward.frame)
    }

    func setMorphGlassHidden(_ hidden: Bool) {
        morphGlassHidden = hidden
        syncGlass()
    }
}
