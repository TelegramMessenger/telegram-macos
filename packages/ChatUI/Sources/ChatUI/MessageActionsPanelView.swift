import Cocoa
import TGUIKit
import SwiftSignalKit
import TelegramCore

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



public class MessageActionsPanelView: Control {

    private let deleteButton: ImageButton = ImageButton()
    private let forwardButton: ImageButton = ImageButton()
    private let countTitle: TextView = TextView()
    private let countContainer: Control = Control()

    private var glassContainer: (NSView & GlassEffectContainer)?
    private var glassContent: View?
    private var deleteGhost: LiquidGlassView?
    private var countGhost: LiquidGlassView?
    private var forwardGhost: LiquidGlassView?

    private var currentChatTheme: TelegramPresentationTheme?
    private let selectionDisposable = MetaDisposable()

    private var loomHost: ChatInputSelectionLoomHost?
    private var loomFailed = false
    private var loomDisplay: ChatInputSelectionDisplay?
    private let loomCache = ChatInputSelectionLayoutCache()
    private let deleteAnchor = ChatInputSelectionMorphAnchor(frame: .zero)
    private var loomGlass = false
    private var morphGlassHidden = false

    public required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)

        self.countTitle.userInteractionEnabled = false
        self.countTitle.isSelectable = false

        self.layer?.masksToBounds = false

        deleteButton.disableActions()
        forwardButton.disableActions()
        forwardButton.controlOpacityEventIgnored = true

        deleteButton.scaleOnClick = true
        forwardButton.scaleOnClick = true
        deleteButton.autohighlight = false
        forwardButton.autohighlight = false

        countContainer.layer?.cornerRadius = 20
        countContainer.layer?.masksToBounds = true
        countContainer.isAccessibilityDecorative = true
        deleteButton.setAccessibilityLabel(L.voiceOver.messageContextDelete)
        forwardButton.setAccessibilityLabel(L.voiceOver.messageContextForward)

        let container = makeGlassEffectContainer(frame: bounds, flipped: true, spacing: 0)
        container.wantsLayer = true
        container.layer?.masksToBounds = false
        let content = GlassContentView(frame: bounds)
        content.backgroundColor = .clear
        content.layer?.masksToBounds = false
        container.contentView = content
        self.glassContainer = container
        self.glassContent = content
        addSubview(container)

        let deleteGhost = LiquidGlassView(frame: .zero, cornerRadius: 20, hasShadow: true, hasBorder: true)
        let countGhost = LiquidGlassView(frame: .zero, cornerRadius: 20, hasShadow: true, hasBorder: true)
        let forwardGhost = LiquidGlassView(frame: .zero, cornerRadius: 20, hasShadow: true, hasBorder: true)
        self.deleteGhost = deleteGhost
        self.countGhost = countGhost
        self.forwardGhost = forwardGhost
        content.addSubview(deleteGhost)
        content.addSubview(countGhost)
        content.addSubview(forwardGhost)

        countContainer.interactiveGlassView = countContainer
        countContainer.additionalGlassEffectView = countGhost

        countContainer.addSubview(countTitle)

        addSubview(deleteButton)
        addSubview(forwardButton)
        addSubview(countContainer)

        deleteAnchor.additionalGlassEffectView = deleteGhost
        deleteAnchor.isHidden = true
        addSubview(deleteAnchor)

        updateLocalizationAndTheme(theme: theme)
    }

    public override func layout() {
        super.layout()
        updateLayout(size: frame.size, transition: .immediate)
    }

    public func updateLayout(size: NSSize, transition: ContainedViewLayoutTransition) {
        let edge: CGFloat = 12
        let gap: CGFloat = 10
        let contentHeight = size.height - ChatInputView.inputBottomInset

        let deleteFrame = NSMakeRect(edge, 0, deleteButton.frame.width, deleteButton.frame.height)
        let forwardFrame = NSMakeRect(size.width - edge - forwardButton.frame.width, 0, forwardButton.frame.width, forwardButton.frame.height)

        transition.updateFrame(view: deleteButton, frame: deleteFrame)
        transition.updateFrame(view: forwardButton, frame: forwardFrame)

        let maxTextWidth = forwardButton.frame.minX - gap - deleteButton.frame.maxX - gap - 20

        let containerFrame: NSRect
        if usesLoom(size: size) {
            containerFrame = updateLoom(size: size, deleteFrame: deleteFrame, forwardFrame: forwardFrame, maxTextWidth: maxTextWidth, contentHeight: contentHeight, transition: transition)
        } else {
            countTitle.resize(maxTextWidth)
            let containerWidth = countTitle.frame.width + 20
            let containerX = (size.width - containerWidth) / 2
            containerFrame = NSMakeRect(containerX, 0, containerWidth, contentHeight)

            transition.updateFrame(view: countContainer, frame: containerFrame)
            countTitle.center()
        }

        if let container = glassContainer, let content = glassContent {
            transition.updateFrame(view: container, frame: bounds)
            transition.updateFrame(view: content, frame: bounds)
            syncMessageActionsGhost(deleteGhost, frame: deleteFrame, transition: transition)
            syncMessageActionsGhost(countGhost, frame: containerFrame, transition: transition)
            syncMessageActionsGhost(forwardGhost, frame: forwardFrame, transition: transition)
        }
    }

    private func usesLoom(size: NSSize) -> Bool {
        if loomHost != nil {
            return true
        }
        guard !loomFailed, let context = chatInteraction?.context, let display = loomDisplay, size.width > 0, size.height > 0 else {
            return false
        }
        let frames = ChatInputSelectionLayoutCache.frames(size: size)
        let layout = loomLayout(size: size, display: display, deleteFrame: frames.delete, forwardFrame: frames.forward, maxTextWidth: frames.maxTextWidth, contentHeight: frames.contentHeight)
        guard let host = ChatInputSelectionLoomHost(context: context, layout: layout) else {
            loomFailed = true
            return false
        }
        host.onTap = { [weak self] id in
            self?.performLoomTap(id)
        }
        deleteAnchor.onHold = { [weak host] held in
            host?.hold(held)
        }
        loomHost = host
        host.view.frame = NSRect(origin: .zero, size: size)
        addSubview(host.view)
        loomGlass = true
        glassContainer?.isHidden = true
        syncLoomGlass()
        deleteButton.isHidden = true
        forwardButton.isHidden = true
        countContainer.isHidden = true
        deleteAnchor.isHidden = false
        countTitle.update(nil)
        return true
    }

    private func loomLayout(size: NSSize, display: ChatInputSelectionDisplay, deleteFrame: NSRect, forwardFrame: NSRect, maxTextWidth: CGFloat, contentHeight: CGFloat) -> ChatInputSelectionLoomHost.Layout {
        let activeTheme = currentChatTheme ?? theme
        return loomCache.layout(size: size, display: display, ink: activeTheme.colors.text, deleteFrame: deleteFrame, forwardFrame: forwardFrame, maxTextWidth: maxTextWidth, contentHeight: contentHeight)
    }

    private func updateLoom(size: NSSize, deleteFrame: NSRect, forwardFrame: NSRect, maxTextWidth: CGFloat, contentHeight: CGFloat, transition: ContainedViewLayoutTransition) -> NSRect {
        guard let host = loomHost, let display = loomDisplay else {
            return NSMakeRect(size.width / 2, 0, 0, contentHeight)
        }
        let layout = loomLayout(size: size, display: display, deleteFrame: deleteFrame, forwardFrame: forwardFrame, maxTextWidth: maxTextWidth, contentHeight: contentHeight)
        host.update(layout, transition: transition)
        transition.updateFrame(view: deleteAnchor, frame: deleteFrame)
        return layout.count.frame
    }

    private func performLoomTap(_ id: String) {
        guard let chatInteraction, let display = loomDisplay else {
            return
        }
        ChatInputSelectionLayoutCache.perform(id, display: display, chatInteraction: chatInteraction, morphSource: { [weak self] in self?.deleteAnchor })
    }

    private func syncMessageActionsGhost(_ ghost: LiquidGlassView?, frame: NSRect, transition: ContainedViewLayoutTransition) {
        guard let ghost = ghost else { return }
        transition.updateFrame(view: ghost, frame: frame)
        ghost.updateLayout(size: frame.size, transition: transition)
    }

    public required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private var chatInteraction:ChatInteraction?
    private var forwardingRestrictionText: String?
    
    public static func restrictionText(for presentation: ChatPresentationInterfaceState) -> String {
        if presentation.peer is TelegramGroup {
            return L.conversation.copyProtectionForwardingDisabledGroup
        }
        if let peer = presentation.peer as? TelegramChannel {
            if case .broadcast = peer.info {
                return L.conversation.copyProtectionForwardingDisabledChannel
            }
            return L.conversation.copyProtectionForwardingDisabledGroup
        }
        if let peer = presentation.peer as? TelegramUser, peer.botInfo != nil {
            return L.conversation.copyProtectionForwardingDisabledBot
        }
        return L.conversation.copyProtectionForwardingDisabledSecret
    }

    private func updateUI(_ canDelete:Bool , _ canForward:Bool, _ count:Int, forwardingRestrictionText: String? = nil) -> Void {
        deleteButton.isEnabled = canDelete
        forwardButton.isEnabled = canForward || (count > 0 && forwardingRestrictionText != nil)
        self.forwardingRestrictionText = forwardingRestrictionText

        deleteButton.alphaValue = canDelete ? 1.0 : 0.3
        deleteGhost?.alphaValue = canDelete ? 1.0 : 0.3
        forwardButton.alphaValue = canForward ? 1.0 : 0.3
        forwardGhost?.alphaValue = canForward ? 1.0 : 0.3

        // Resolve against the chat theme (stored via `updateLocalizationAndTheme`),
        // not the global app `theme` — `notify` fires this on every selection
        // change and previously clobbered any chat-theme styling already
        // applied.
        let activeTheme = currentChatTheme ?? theme

        let display = ChatInputSelectionDisplay.make(canDelete: canDelete, canForward: canForward, count: count, restriction: forwardingRestrictionText, theme: activeTheme)
        let text = display.text
        let color = display.color
        loomDisplay = display

        updateLocalizationAndTheme(theme: activeTheme)

        if loomHost == nil {
            let layout = TextViewLayout(.initialize(string: text, color: color, font: .medium(.title)), maximumNumberOfLines: 1, truncationType: .middle)
            countTitle.update(layout)
        }
        needsLayout = true
    }

    private func applySelection(_ selection: ChatInputSelectionPresentation) {
        updateUI(selection.canDelete, selection.canForward, selection.count, forwardingRestrictionText: selection.restriction)
    }

    deinit {
        selectionDisposable.dispose()
    }


    public func prepare(with chatInteraction:ChatInteraction) -> Void {
        self.chatInteraction = chatInteraction
        selectionDisposable.set(chatInteraction.selectionPanelUpdates.start(next: { [weak self] selection in
            if let selection { self?.applySelection(selection) }
        }))

        forwardButton.set(handler: { [weak chatInteraction, weak self] _ in
            guard let chatInteraction else {
                return
            }
            if !chatInteraction.presentation.canInvokeBasicActions.forward, let text = self?.forwardingRestrictionText {
                chatInteraction.showRestrictionToast(text)
            } else {
                chatInteraction.forwardSelectedMessages()
            }
        }, for: .Click)
        deleteButton.set(handler: { [weak chatInteraction, weak self] _ in
            chatInteraction?.deleteSelectedMessages(morphSource: { [weak self] in self?.deleteButton })
        }, for: .Click)

        if let selection = ChatInputSelectionPresentation(chatInteraction.presentation) {
            applySelection(selection)
        }
        
    }


    public override func updateLocalizationAndTheme(theme: PresentationTheme) {
        super.updateLocalizationAndTheme(theme: theme)
        let theme = (theme as! TelegramPresentationTheme)
        self.currentChatTheme = theme

        if loomHost == nil {
            let ink = theme.colors.text
            deleteButton.set(image: TelegramThemeHooks.shared.image(.iconMessageActionPanelDelete).precomposed(ink), for: .Normal)
            forwardButton.set(image: TelegramThemeHooks.shared.image(.iconMessageActionPanelForward).precomposed(ink), for: .Normal)

            deleteButton.setGlassEffect(size: NSMakeSize(40, 40), tintColor: theme.colors.background.withAlphaComponent(0.4))
            forwardButton.setGlassEffect(size: NSMakeSize(40, 40), tintColor: theme.colors.background.withAlphaComponent(0.4))
            deleteButton.setGlassEffectHidden(true)
            forwardButton.setGlassEffectHidden(true)
            deleteButton.additionalGlassEffectView = deleteGhost
            forwardButton.additionalGlassEffectView = forwardGhost


            deleteButton.sizeToFit(.zero, NSMakeSize(40, 40), thatFit: true)
            forwardButton.sizeToFit(.zero, NSMakeSize(40, 40), thatFit: true)
        } else {
            needsLayout = true
        }

        backgroundColor = .clear

        countContainer.backgroundColor = .clear

        // Forward to each ghost so its forceAppearance.didSet rebuilds the
        // inner NSGlassEffectView at the new dark/light boundary.
        deleteGhost?.updateLocalizationAndTheme(theme: theme)
        countGhost?.updateLocalizationAndTheme(theme: theme)
        forwardGhost?.updateLocalizationAndTheme(theme: theme)

        // Install the chat-theme tint on every glass surface. Without this
        // each ghost's `applyAppearance` falls back to the global
        // `presentation.colors.background`, so a chat on a custom palette
        // gets the wrong tint on its delete / count / forward pills. The
        // `deleteButton` / `forwardButton` internal glass needs the same
        // tint via `glassTintColor` since those pills are still visible on
        // the legacy (pre-glassContainer) path.
        let chatGlassTint = theme.colors.background.withAlphaComponent(0.4)
        deleteGhost?.customTint = chatGlassTint
        countGhost?.customTint = chatGlassTint
        forwardGhost?.customTint = chatGlassTint
        deleteButton.glassTintColor = chatGlassTint
        forwardButton.glassTintColor = chatGlassTint
        syncLoomGlass()
    }

    private func syncLoomGlass() {
        guard loomGlass, let host = loomHost else {
            return
        }
        let activeTheme = currentChatTheme ?? theme
        let tint = activeTheme.colors.background.withAlphaComponent(0.4)
        host.glass(on: true, hidden: morphGlassHidden, tint: tint, appearance: ChatInputRootGlassLoomHost.appearance(activeTheme))
    }

    public override func viewDidMoveToWindow() {
        if window == nil {
            selectionDisposable.set(nil)
            self.resignFirstResponder()
        }
    }

}

extension MessageActionsPanelView: ChatInputGlassMorphing {
    func glassMorphSlots(visible: Bool) -> ChatInputGlassSlots? {
        guard let deleteGhost, let countGhost, let forwardGhost else {
            return nil
        }
        func rect(_ ghost: LiquidGlassView) -> NSRect {
            return convert(visible ? visibleFrame(ghost) : ghost.frame, from: ghost.superview)
        }
        return ChatInputGlassSlots(attach: rect(deleteGhost), text: rect(countGhost), voice: rect(forwardGhost))
    }

    func setMorphGlassHidden(_ hidden: Bool) {
        deleteGhost?.isHidden = hidden
        countGhost?.isHidden = hidden
        forwardGhost?.isHidden = hidden
        morphGlassHidden = hidden
        syncLoomGlass()
    }
}
