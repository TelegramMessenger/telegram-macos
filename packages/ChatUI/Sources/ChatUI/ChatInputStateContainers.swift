import AppAnalytics
import AlertsUI
import Cocoa
import TGUIKit
import TelegramCore
import Postbox
import SwiftSignalKit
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
import PremiumUI
import LocalAnimations
import ChatModeTypes

private extension ChatState.AdditionIcon {
    var accessibilityLabel: String {
        switch self {
        case .gigagroup_info:
            return strings().voiceOverCommonInfo
        case .monoforum_suggestion:
            return strings().voiceOverSuggestPost
        case .channel_gift:
            return strings().voiceOverCommonGift
        }
    }
}

public class ChatInputStateView: View {

    public let containerView: Control = Control()

    internal var glassEffect: LiquidGlassView?

    /// Latest chat theme used to render this state container. Stored so
    /// subclasses' `applyUpdate` / `applyText` helpers (which run from both
    /// caller-driven `update(...)` flows and from `updateLocalizationAndTheme`)
    /// can resolve tints/colours against the chat's palette instead of
    /// falling through to the global app `theme` singleton — a chat on a
    /// custom palette would otherwise show the wrong glass tint on its
    /// state pills.
    internal var currentChatTheme: TelegramPresentationTheme?

    public required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        backgroundColor = .clear

        self.layer?.masksToBounds = false

        containerView.layer?.cornerRadius = 20
        containerView.layer?.masksToBounds = false
        containerView.isAccessibilityDecorative = true

        let glass = LiquidGlassView(frame: NSZeroRect, cornerRadius: 20, hasShadow: true, hasBorder: true)
        glassEffect = glass
        containerView.addSubview(glass)
        containerView.backgroundColor = .clear
        containerView.interactiveGlassView = containerView

        addSubview(containerView)
    }

    public required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    public override func updateLocalizationAndTheme(theme: PresentationTheme) {
        super.updateLocalizationAndTheme(theme: theme)
        let chatTheme = (theme as! TelegramPresentationTheme)
        self.currentChatTheme = chatTheme
        containerView.backgroundColor = .clear

        // Forward to the glass so its forceAppearance.didSet rebuilds the
        // inner NSGlassEffectView at the new dark/light boundary — Apple's
        // glass bakes its appearance at construction time, so toggling
        // .appearance on the existing instance leaves it visually stale.
        glassEffect?.updateLocalizationAndTheme(theme: theme)

        // Install the chat-theme tint explicitly. The default tint inside
        // `LiquidGlassView.applyAppearance` reads from the global
        // `presentation` theme; a chat on a custom palette / wallpaper
        // would otherwise show the wrong tint on this state container's
        // pill.
        glassEffect?.customTint = chatTheme.colors.background.withAlphaComponent(0.4)
    }

    public override func layout() {
        super.layout()
        updateLayout(size: frame.size, transition: .immediate)
    }

    public func updateLayout(size: NSSize, transition: ContainedViewLayoutTransition) {
        let edge: CGFloat = 12
        let contentHeight = size.height - ChatInputView.inputBottomInset
        let containerFrame = NSMakeRect(edge, 0, size.width - edge * 2, contentHeight)
        transition.updateFrame(view: containerView, frame: containerFrame)
        if let glass = glassEffect {
            transition.updateFrame(view: glass, frame: containerView.bounds)
            glass.updateLayout(size: containerView.bounds.size, transition: transition)
        }
    }

    func glassMorphSlots(visible: Bool) -> ChatInputGlassSlots? {
        guard let glass = glassEffect else {
            return nil
        }
        let frame = convert(visible ? visibleFrame(glass) : glass.frame, from: glass.superview)
        return ChatInputGlassSlots(attach: frame, text: frame, voice: frame)
    }

    func setMorphGlassHidden(_ hidden: Bool) {
        glassEffect?.isHidden = hidden
    }
}

extension ChatInputStateView: ChatInputGlassMorphing {
}


public final class ChatInputBlockView: ChatInputStateView {

    private let textView: TextView = TextView()
    private var pendingText: (text: String, context: any AccountContextProtocol)?

    public required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        textView.isSelectable = false
        textView.userInteractionEnabled = true
        containerView.addSubview(textView)
    }

    public required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    public func update(text: String, context: any AccountContextProtocol) {
        pendingText = (text, context)
        applyText()
    }

    private func applyText() {
        guard let (text, context) = pendingText else { return }
        let activeTheme = currentChatTheme ?? theme
        let parsed = parseMarkdownIntoAttributedString(text, attributes: MarkdownAttributes(
            body: MarkdownAttributeSet(font: .normal(.text), textColor: activeTheme.colors.grayText),
            bold: MarkdownAttributeSet(font: .medium(.text), textColor: activeTheme.colors.grayText),
            link: MarkdownAttributeSet(font: .medium(.text), textColor: activeTheme.colors.link),
            linkAttribute: { link in
                return (NSAttributedString.Key.link.rawValue, LinkHooks.shared.callbackLink(link, { value in
                    if value == "premium" {
                        prem(with: PremiumBoardingController(context: context), for: context.window)
                    }
                }))
            }
        )).detectBold(with: .medium(.text))

        let layout = TextViewLayout(parsed, alignment: .center)
        layout.measure(width: frame.width - 80)
        layout.interactions = LinkHooks.shared.globalLinkExecutor()
        textView.update(layout)
    }

    public override func updateLocalizationAndTheme(theme: PresentationTheme) {
        super.updateLocalizationAndTheme(theme: theme)
        applyText()
    }

    public override func updateLayout(size: NSSize, transition: ContainedViewLayoutTransition) {
        super.updateLayout(size: size, transition: transition)
        textView.center()
    }
}


private let actionTransitionDuration: Double = 0.2
private let actionTransitionCurve = CAMediaTimingFunction(name: .easeInEaseOut)
private let actionTitleBlurRadius: CGFloat = 8

private func animateActionTitle(_ layer: CALayer?, alphaFrom: CGFloat, alphaTo: CGFloat, blurFrom: CGFloat, blurTo: CGFloat, completion: (() -> Void)? = nil) {
    guard let layer else {
        return
    }
    layer.opacity = Float(alphaTo)
    let opacity = CABasicAnimation(keyPath: "opacity")
    opacity.fromValue = alphaFrom
    opacity.toValue = alphaTo
    opacity.duration = actionTransitionDuration
    opacity.timingFunction = actionTransitionCurve
    opacity.completion = { _ in
        completion?()
    }
    layer.add(opacity, forKey: "actionTitleOpacity")

    guard let blur = ee2_makeBlurFilter() else {
        return
    }
    blur.setValue(blurTo as NSNumber, forKey: "inputRadius")
    layer.filters = [blur]
    let radius = CABasicAnimation(keyPath: "filters.gaussianBlur.inputRadius")
    radius.fromValue = blurFrom
    radius.toValue = blurTo
    radius.duration = actionTransitionDuration
    radius.timingFunction = CAMediaTimingFunction(name: .easeOut)
    radius.completion = { [weak layer] completed in
        if completed, blurTo == 0 {
            layer?.filters = nil
        }
    }
    layer.add(radius, forKey: "actionTitleBlur")
}

func visibleFrame(_ view: NSView) -> NSRect {
    if let layer = view.layer, layer.animationKeys()?.isEmpty == false, let presentation = layer.presentation() {
        return presentation.frame
    }
    return view.frame
}

public final class ChatInputActionButtonView: ChatInputStateView {

    private let button: TextButton = TextButton()
    private var rightAddition: ImageButton?
    private var leftAddition: ImageButton?
    private var shimmerView: ShimmerEffectView?
    private var isBot: Bool = false

    /// Latest data passed to `update(...)`. Captured so `updateLocalizationAndTheme`
    /// can re-render the button text/colors and re-resolve the side icons
    /// against the new theme without needing the caller to push the data again.
    private struct PendingUpdate {
        let text: String
        let action: (ChatInteraction) -> Void
        let chatInteraction: ChatInteraction
        let isBot: Bool
        let rightAdditionData: ChatState.AdditionAction?
        let leftAdditionData: ChatState.AdditionAction?
        let accent: Bool
    }
    private var pending: PendingUpdate?

    public required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        button.autoSizeToFit = false
        containerView.scaleOnClick = true
        containerView.addSubview(button)
        if let glass = glassEffect {
            button.interactiveGlassTransformView = containerView
            button.interactiveGlassView = glass
        }
    }

    public required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private var accentButton: TextButton?
    private var outgoingTitles: [TextView] = []

    public func canUpdateInPlace(accent: Bool, rightAdditionData: ChatState.AdditionAction?, leftAdditionData: ChatState.AdditionAction?) -> Bool {
        guard let pending, !pending.isBot, !pending.accent, !accent else {
            return false
        }
        return pending.rightAdditionData?.icon == rightAdditionData?.icon && pending.leftAdditionData?.icon == leftAdditionData?.icon
    }

    override func glassMorphSlots(visible: Bool) -> ChatInputGlassSlots? {
        guard !isBot, var slots = super.glassMorphSlots(visible: visible) else {
            return nil
        }
        if let view = leftAddition {
            slots.attach = visible ? visibleFrame(view) : view.frame
        }
        if let view = rightAddition {
            slots.voice = visible ? visibleFrame(view) : view.frame
        }
        return slots
    }

    override func setMorphGlassHidden(_ hidden: Bool) {
        super.setMorphGlassHidden(hidden)
        leftAddition?.setGlassEffectHidden(hidden)
        rightAddition?.setGlassEffectHidden(hidden)
    }

    public func update(text: String, action: @escaping (ChatInteraction) -> Void, chatInteraction: ChatInteraction, isBot: Bool = false, rightAdditionData: ChatState.AdditionAction? = nil, leftAdditionData: ChatState.AdditionAction? = nil, accent: Bool = false, animated: Bool = false) {
        let previousText = pending?.text
        pending = PendingUpdate(text: text, action: action, chatInteraction: chatInteraction, isBot: isBot, rightAdditionData: rightAdditionData, leftAdditionData: leftAdditionData, accent: accent)
        if animated, let previousText, previousText != text {
            applyTitleChange(from: previousText)
        } else {
            applyUpdate()
        }
    }

    private func bindAddition(_ button: ImageButton, data: ChatState.AdditionAction, chatInteraction: ChatInteraction) {
        button.removeAllHandlers()
        button.set(handler: { [weak chatInteraction] control in
            if let chatInteraction {
                data.action(chatInteraction, control)
            }
        }, for: .Click)
    }

    private func applyTitleChange(from previousText: String) {
        guard let pending else { return }

        let activeTheme = currentChatTheme ?? theme
        let action = pending.action
        let chatInteraction = pending.chatInteraction

        button.set(text: pending.text, for: .Normal)
        button.removeAllHandlers()
        button.set(handler: { _ in
            action(chatInteraction)
        }, for: .Click)

        if let view = rightAddition, let data = pending.rightAdditionData {
            bindAddition(view, data: data, chatInteraction: chatInteraction)
        }
        if let view = leftAddition, let data = pending.leftAdditionData {
            bindAddition(view, data: data, chatInteraction: chatInteraction)
        }

        let previousContainerFrame = containerView.frame
        let visibleGlassFrame = (glassEffect?.effectView).map(visibleFrame)
        let titleAlpha: CGFloat = button.layer?.animation(forKey: "actionTitleOpacity") != nil ? CGFloat(button.layer?.presentation()?.opacity ?? 1) : 1

        updateLayout(size: frame.size, transition: .immediate)
        let containerFrame = containerView.frame
        let shift = previousContainerFrame.minX - containerFrame.minX

        for view in outgoingTitles {
            view.setFrameOrigin(NSMakePoint(view.frame.minX + shift, view.frame.minY))
        }

        if let effectView = glassEffect?.effectView, let start = visibleGlassFrame?.offsetBy(dx: shift, dy: 0), start != containerFrame.size.bounds {
            effectView.frame = start
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = actionTransitionDuration
                ctx.timingFunction = actionTransitionCurve
                ctx.allowsImplicitAnimation = true
                effectView.animator().frame = containerFrame.size.bounds
            }
        }

        let outgoing = TextView()
        outgoing.userInteractionEnabled = false
        outgoing.isSelectable = false
        outgoing.isEventLess = true
        outgoing.disableBackgroundDrawing = true
        outgoing.backgroundColor = .clear
        let layout = TextViewLayout(.initialize(string: previousText, color: activeTheme.colors.text, font: .normal(.title)), maximumNumberOfLines: 1, truncationType: .end, alignment: .center)
        layout.measure(width: .greatestFiniteMagnitude)
        outgoing.update(layout)
        outgoing.setFrameOrigin(NSMakePoint(round((containerFrame.width - outgoing.frame.width) / 2), floor((containerFrame.height - outgoing.frame.height) / 2)))
        containerView.addSubview(outgoing, positioned: .below, relativeTo: button)
        outgoingTitles.append(outgoing)

        animateActionTitle(button.layer, alphaFrom: 0, alphaTo: 1, blurFrom: actionTitleBlurRadius, blurTo: 0)
        animateActionTitle(outgoing.layer, alphaFrom: titleAlpha, alphaTo: 0, blurFrom: 0, blurTo: actionTitleBlurRadius, completion: { [weak self, weak outgoing] in
            outgoing?.removeFromSuperview()
            self?.outgoingTitles.removeAll(where: { $0 === outgoing })
        })
    }

    private func applyUpdate() {
        guard let pending else { return }

        let activeTheme = currentChatTheme ?? theme
        let chatGlassTint = activeTheme.colors.background.withAlphaComponent(0.4)

        let text = pending.text
        let action = pending.action
        let chatInteraction = pending.chatInteraction
        let isBot = pending.isBot
        let accent = pending.accent
        self.isBot = isBot

        accentButton?.removeFromSuperview()
        accentButton = nil
        shimmerView?.removeFromSuperview()
        shimmerView = nil
        rightAddition?.removeFromSuperview()
        rightAddition = nil
        leftAddition?.removeFromSuperview()
        leftAddition = nil
        button.isHidden = false
        button.removeAllHandlers()

        if isBot {
            button.style = ControlStyle(font: .medium(.title), foregroundColor: activeTheme.colors.underSelectedColor)
            button.set(text: text, for: .Normal)
            button.set(background: .clear, for: .Normal)
            button.set(background: .clear, for: .Highlight)
            button.scaleOnClick = true
            button.layer?.cornerRadius = 0

            glassEffect?.customTint = activeTheme.colors.accent

            let shimmer = ShimmerEffectView()
            shimmer.isStatic = true
            button.addSubview(shimmer)
            self.shimmerView = shimmer
        } else if accent {
            button.isHidden = true
            let ab = TextButton()
            ab.autoSizeToFit = false
            ab.set(color: activeTheme.colors.underSelectedColor, for: .Normal)
            ab.set(font: .medium(.title), for: .Normal)
            ab.set(text: text, for: .Normal)
            ab.set(background: activeTheme.colors.accent, for: .Normal)
            ab.set(background: activeTheme.colors.accent.withAlphaComponent(0.8), for: .Highlight)
            ab.scaleOnClick = true
            containerView.addSubview(ab)
            self.accentButton = ab
            if let glass = glassEffect {
                ab.interactiveGlassTransformView = containerView
                ab.interactiveGlassView = glass
            }
            ab.set(handler: { _ in
                action(chatInteraction)
            }, for: .Click)
            // The accent button's bg covers the pill; keep the underlying
            // glass tinted to the chat background so any borders/shadows
            // around it still match.
            glassEffect?.customTint = chatGlassTint
        } else {
            glassEffect?.customTint = chatGlassTint
            button.set(color: activeTheme.colors.text, for: .Normal)
            button.set(font: .normal(.title), for: .Normal)
            button.set(text: text, for: .Normal)
            button.scaleOnClick = true
            button.set(background: .clear, for: .Normal)
        }

        button.set(handler: { _ in
            action(chatInteraction)
        }, for: .Click)

        if let data = pending.rightAdditionData {
            let btn = ImageButton()
            btn.animates = false
            btn.scaleOnClick = true
            btn.set(image: data.icon.resolve(activeTheme), for: .Normal)
            btn.setAccessibilityLabel(data.icon.accessibilityLabel)
            btn.setGlassEffect(size: NSMakeSize(40, 40))
            btn.glassTintColor = chatGlassTint

            btn.sizeToFit(.zero, NSMakeSize(40, 40), thatFit: true)
            addSubview(btn)
            self.rightAddition = btn
            bindAddition(btn, data: data, chatInteraction: chatInteraction)
        }

        if let data = pending.leftAdditionData {
            let btn = ImageButton()
            btn.animates = false
            btn.scaleOnClick = true
            btn.set(image: data.icon.resolve(activeTheme), for: .Normal)
            btn.setAccessibilityLabel(data.icon.accessibilityLabel)
            btn.setGlassEffect(size: NSMakeSize(40, 40))
            btn.glassTintColor = chatGlassTint

            btn.sizeToFit(.zero, NSMakeSize(40, 40), thatFit: true)
            addSubview(btn)
            self.leftAddition = btn
            bindAddition(btn, data: data, chatInteraction: chatInteraction)
        }

        needsLayout = true
    }

    public override func updateLocalizationAndTheme(theme: PresentationTheme) {
        super.updateLocalizationAndTheme(theme: theme)
        applyUpdate()
    }

    public override func updateLayout(size: NSSize, transition: ContainedViewLayoutTransition) {
        let edge = ChatInputView.inputSideInset
        let contentHeight = size.height - ChatInputView.inputBottomInset

        if let view = leftAddition {
            transition.updateFrame(view: view, frame: NSMakeRect(edge, 0, view.frame.width, view.frame.height))
        }
        if let view = rightAddition {
            transition.updateFrame(view: view, frame: NSMakeRect(size.width - edge - view.frame.width, 0, view.frame.width, view.frame.height))
        }

        _ = button.sizeToFit()
        _ = accentButton?.sizeToFit()

        let containerFrame: NSRect
        if isBot {
            let botInset: CGFloat = 10
            containerFrame = NSMakeRect(botInset, 0, size.width - botInset * 2, contentHeight)
        } else {
            let accentExtra: CGFloat = accentButton != nil ? 80 : 0
            let textWidth = accentButton?.frame.width ?? button.frame.width
            let containerWidth = textWidth + 80 + accentExtra
            let containerX = (size.width - containerWidth) / 2
            containerFrame = NSMakeRect(containerX, 0, containerWidth, contentHeight)
        }

        transition.updateFrame(view: containerView, frame: containerFrame)
        if let glass = glassEffect {
            transition.updateFrame(view: glass, frame: containerView.bounds)
            glass.updateLayout(size: containerView.bounds.size, transition: transition)
        }

        button.sizeToFit(.zero, NSMakeSize(containerFrame.width, contentHeight), thatFit: true)
        button.center()

        if let ab = accentButton {
            let inset: CGFloat = 2
            let abFrame = NSMakeRect(inset, inset, containerFrame.width - inset * 2, containerFrame.height - inset * 2)
            transition.updateFrame(view: ab, frame: abFrame)
            ab.layer?.cornerRadius = abFrame.height / 2
        }

        if let shimmer = shimmerView {
            shimmer.frame = button.bounds
            shimmer.updateAbsoluteRect(button.bounds, within: button.frame.size)
            let shimmerRadius: CGFloat = isBot ? containerFrame.height / 2 : 10
            shimmer.layer?.cornerRadius = shimmerRadius
            shimmer.layer?.masksToBounds = true
            shimmer.update(backgroundColor: .clear, foregroundColor: .clear, shimmeringColor: NSColor.white.withAlphaComponent(0.3), shapes: [.roundedRect(rect: button.bounds, cornerRadius: shimmerRadius)], horizontal: true, size: button.frame.size)
        }
    }
}


public final class ChatInputFrozenView: ChatInputStateView {

    private let textView: TextView = TextView()
    private var pending: (action: (ChatInteraction) -> Void, chatInteraction: ChatInteraction)?

    public required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        textView.isSelectable = false
        containerView.addSubview(textView)
    }

    public required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    public func update(action: @escaping (ChatInteraction) -> Void, chatInteraction: ChatInteraction) {
        pending = (action, chatInteraction)
        applyUpdate()
    }

    private func applyUpdate() {
        guard let pending else { return }
        let activeTheme = currentChatTheme ?? theme
        let frozenText = NSMutableAttributedString()
        frozenText.append(string: strings().freezeAccountTitle, color: activeTheme.colors.redUI, font: .medium(.text))
        frozenText.append(string: "\n")
        frozenText.append(string: strings().freezeAccountClickDetails, color: activeTheme.colors.grayText, font: .normal(.small))

        let layout = TextViewLayout(frozenText, alignment: .center)
        layout.measure(width: frame.width - 80)
        textView.update(layout)

        textView.removeAllHandlers()
        textView.set(handler: { [action = pending.action, chatInteraction = pending.chatInteraction] _ in
            action(chatInteraction)
        }, for: .Click)
    }

    public override func updateLocalizationAndTheme(theme: PresentationTheme) {
        super.updateLocalizationAndTheme(theme: theme)
        applyUpdate()
    }

    public override func updateLayout(size: NSSize, transition: ContainedViewLayoutTransition) {
        super.updateLayout(size: size, transition: transition)
        textView.resize(containerView.frame.width - 40)
        textView.center()
    }
}


public final class ChatInputSetupView: ChatInputStateView {
    static let verticalInset: CGFloat = 7

    private let titleView = TextView()
    private let textView = TextView()
    private let button = TextButton()
    private let track = View()
    private let fill = View()
    private var panel: ChatCustomSetupPanel?
    private var buttonWidth: CGFloat = 0

    public required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        for view in [titleView, textView] {
            view.isSelectable = false
            view.userInteractionEnabled = false
            containerView.addSubview(view)
        }
        track.isEventLess = true
        fill.isEventLess = true
        track.layer?.cornerRadius = 1.5
        fill.layer?.cornerRadius = 1.5
        track.addSubview(fill)
        containerView.addSubview(track)
        button.autoSizeToFit = false
        button.scaleOnClick = true
        button.set(font: .medium(.text), for: .Normal)
        button.set(handler: { [weak self] _ in
            self?.panel?.action()
        }, for: .Click)
        containerView.addSubview(button)
    }

    public required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    public func update(panel: ChatCustomSetupPanel, animated: Bool) {
        let previous = self.panel
        self.panel = panel
        applyUpdate()
        if animated, previous != nil, previous?.title != panel.title {
            for view in [titleView, textView] {
                view.layer?.animateAlpha(from: 0, to: 1, duration: 0.2)
            }
        }
        updateLayout(size: frame.size, transition: animated && previous?.progress != nil ? .animated(duration: 0.3, curve: .easeOut) : .immediate)
    }

    private func applyUpdate() {
        guard let panel else { return }
        let activeTheme = currentChatTheme ?? theme
        titleView.update(TextViewLayout(.initialize(string: panel.title, color: activeTheme.colors.text, font: .medium(.text)), maximumNumberOfLines: 1, truncationType: .end))
        textView.update(TextViewLayout(.initialize(string: panel.text, color: activeTheme.colors.grayText, font: .normal(.small)), maximumNumberOfLines: 2, truncationType: .end))
        let full = panel.text.isEmpty ? panel.title : panel.title + "\n" + panel.text
        toolTip = full
        containerView.toolTip = full
        button.set(text: panel.actionTitle, for: .Normal)
        _ = button.sizeToFit()
        buttonWidth = ceil(button.frame.width) + 28
        button.set(color: activeTheme.colors.underSelectedColor, for: .Normal)
        button.set(background: activeTheme.colors.accent, for: .Normal)
        button.set(background: activeTheme.colors.accent.withAlphaComponent(0.8), for: .Highlight)
        track.backgroundColor = activeTheme.colors.grayText.withAlphaComponent(0.2)
        fill.backgroundColor = activeTheme.colors.accent
        track.isHidden = panel.progress == nil
    }

    public override func updateLocalizationAndTheme(theme: PresentationTheme) {
        super.updateLocalizationAndTheme(theme: theme)
        applyUpdate()
        needsLayout = true
    }

    public override func updateLayout(size: NSSize, transition: ContainedViewLayoutTransition) {
        super.updateLayout(size: size, transition: transition)
        let bounds = containerView.bounds
        let inset: CGFloat = 16
        let buttonSize = NSMakeSize(buttonWidth, 30)
        let buttonFrame = NSMakeRect(bounds.width - inset + 4 - buttonSize.width, floor((bounds.height - buttonSize.height) / 2), buttonSize.width, buttonSize.height)
        transition.updateFrame(view: button, frame: buttonFrame)
        button.layer?.cornerRadius = buttonFrame.height / 2
        let width = max(40, buttonFrame.minX - inset * 2)
        let progressHeight: CGFloat = track.isHidden ? 0 : 9
        let room = bounds.height - ChatInputSetupView.verticalInset * 2
        titleView.textLayout?.measure(width: width)
        titleView.update(titleView.textLayout)
        for lines in [2, 1] {
            if let panel, textView.textLayout?.maximumNumberOfLines != Int32(lines) {
                let activeTheme = currentChatTheme ?? theme
                textView.update(TextViewLayout(.initialize(string: panel.text, color: activeTheme.colors.grayText, font: .normal(.small)), maximumNumberOfLines: Int32(lines), truncationType: .end))
            }
            textView.textLayout?.measure(width: width)
            textView.update(textView.textLayout)
            if titleView.frame.height + 2 + textView.frame.height + progressHeight <= room {
                break
            }
        }
        let total = titleView.frame.height + 2 + textView.frame.height + progressHeight
        var y = floor((bounds.height - total) / 2)
        transition.updateFrame(view: titleView, frame: NSMakeRect(inset, y, titleView.frame.width, titleView.frame.height))
        y += titleView.frame.height + 2
        transition.updateFrame(view: textView, frame: NSMakeRect(inset, y, textView.frame.width, textView.frame.height))
        y += textView.frame.height + 6
        let trackFrame = NSMakeRect(inset, y, width, 3)
        transition.updateFrame(view: track, frame: trackFrame)
        let progress = CGFloat(min(max(panel?.progress ?? 0, 0), 1))
        transition.updateFrame(view: fill, frame: NSMakeRect(0, 0, max(3, trackFrame.width * progress), 3))
    }
}


public final class ChatInputRestrictedView: ChatInputStateView {

    private let textView: TextView = TextView()
    private var pendingText: String?

    public required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        textView.isSelectable = false
        textView.userInteractionEnabled = false
        containerView.addSubview(textView)
    }

    public required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    public func update(text: String) {
        pendingText = text
        applyText()
    }

    private func applyText() {
        guard let text = pendingText else { return }
        let activeTheme = currentChatTheme ?? theme
        let layout = TextViewLayout(.initialize(string: text, color: activeTheme.colors.grayText, font: .normal(.text)), alignment: .center)
        layout.measure(width: frame.width - 80)
        textView.update(layout)
    }

    public override func updateLocalizationAndTheme(theme: PresentationTheme) {
        super.updateLocalizationAndTheme(theme: theme)
        applyText()
    }

    public override func updateLayout(size: NSSize, transition: ContainedViewLayoutTransition) {
        super.updateLayout(size: size, transition: transition)
        textView.center()
    }
}


public final class ChatInputDiscussionView: ChatInputStateView {

    private let discussionView: ChannelDiscussionInputView

    public required init(frame frameRect: NSRect) {
        self.discussionView = ChannelDiscussionInputView(frame: frameRect.size.bounds)
        super.init(frame: frameRect)
        discussionView.backgroundColor = .clear
        containerView.addSubview(discussionView)
    }

    public required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    public func update(chatInteraction: ChatInteraction, discussionGroupId: PeerId?, leftAction: String, rightAction: String) {
        discussionView.update(with: chatInteraction, discussionGroupId: discussionGroupId, leftAction: leftAction, rightAction: rightAction)
    }

    public override func updateLocalizationAndTheme(theme: PresentationTheme) {
        super.updateLocalizationAndTheme(theme: theme)
        discussionView.updateLocalizationAndTheme(theme: theme)
    }

    public override func updateLayout(size: NSSize, transition: ContainedViewLayoutTransition) {
        super.updateLayout(size: size, transition: transition)
        transition.updateFrame(view: discussionView, frame: containerView.bounds)
        discussionView.needsLayout = true
    }
}


private func newsChannelPlusIcon(_ color: NSColor) -> CGImage {
    return generateImage(NSMakeSize(14, 14), rotatedContext: { size, ctx in
        ctx.clear(CGRect(origin: CGPoint(), size: size))
        ctx.setFillColor(color.cgColor)
        ctx.addPath(CGPath(roundedRect: NSMakeRect(6, 0.5, 2, 13), cornerWidth: 1, cornerHeight: 1, transform: nil))
        ctx.addPath(CGPath(roundedRect: NSMakeRect(0.5, 6, 13, 2), cornerWidth: 1, cornerHeight: 1, transform: nil))
        ctx.fillPath()
    })!
}

public final class ChatInputNewsChannelView: ChatInputStateView {

    private enum Mode: Equatable {
        case add
        case addedToNews
        case addedToChats(muted: Bool)
    }

    private static let transitionDuration: Double = 0.35

    private let accentView = View()
    private let contentView = View()
    private let iconView = ImageView()
    private let titleView = DynamicCounterTextView(frame: .zero)
    private let chevronView = ImageView()
    private var rightAddition: ImageButton?
    private var leftAddition: ImageButton?

    private var data: ChatState.NewsChannelData?
    private weak var chatInteraction: ChatInteraction?
    private var rightAdditionData: ChatState.AdditionAction?
    private var leftAdditionData: ChatState.AdditionAction?
    private var isAddingToNews: Bool = false
    private var isArchived: Bool = false
    private var observedPeerId: PeerId?
    private var newsActionGeneration: UInt64 = 0
    private var appliedMode: Mode?
    private var appliedPalette: ColorPalette?
    private let newsDisposable = MetaDisposable()
    private let groupDisposable = MetaDisposable()
    private let actionDisposable = MetaDisposable()
    private let menuActionDisposable = MetaDisposable()

    public required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        containerView.scaleOnClick = true

        accentView.isEventLess = true
        contentView.isEventLess = true
        titleView.isEventLess = true
        titleView.layer?.masksToBounds = false
        iconView.isEventLess = true
        chevronView.isEventLess = true
        iconView.isAccessibilityDecorative = true
        chevronView.isAccessibilityDecorative = true
        iconView.contentGravity = .resizeAspect
        chevronView.contentGravity = .resizeAspect

        containerView.addSubview(accentView)
        containerView.addSubview(contentView)
        contentView.addSubview(iconView)
        contentView.addSubview(titleView)
        contentView.addSubview(chevronView)
    }

    public required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        newsDisposable.dispose()
        groupDisposable.dispose()
        actionDisposable.dispose()
        menuActionDisposable.dispose()
    }

    private var mode: Mode {
        guard let data = data else {
            return .add
        }
        if data.isMember {
            return .addedToChats(muted: data.isMuted)
        }
        return data.isInNews || isAddingToNews ? .addedToNews : .add
    }

    override func glassMorphSlots(visible: Bool) -> ChatInputGlassSlots? {
        guard var slots = super.glassMorphSlots(visible: visible) else {
            return nil
        }
        if let view = leftAddition {
            slots.attach = visible ? visibleFrame(view) : view.frame
        }
        if let view = rightAddition {
            slots.voice = visible ? visibleFrame(view) : view.frame
        }
        return slots
    }

    override func setMorphGlassHidden(_ hidden: Bool) {
        super.setMorphGlassHidden(hidden)
        leftAddition?.setGlassEffectHidden(hidden)
        rightAddition?.setGlassEffectHidden(hidden)
    }

    private struct NewsActionContext {
        let context: any AccountContextProtocol
        let data: ChatState.NewsChannelData
        let analyticsContext: AnalyticsContext
        let isCurrent: () -> Bool
    }

    private func bindNewsTarget(data: ChatState.NewsChannelData, chatInteraction: ChatInteraction) {
        if self.chatInteraction !== chatInteraction || self.data?.peerId != data.peerId {
            newsActionGeneration &+= 1
            menuActionDisposable.set(nil)
            newsDisposable.set(nil)
            actionDisposable.set(nil)
            groupDisposable.set(nil)
            observedPeerId = nil
            isAddingToNews = false
            isArchived = false
        }
        self.data = data
        self.chatInteraction = chatInteraction
    }

    private func captureNewsAction() -> NewsActionContext? {
        guard let data, let chatInteraction else { return nil }
        let context = chatInteraction.context
        let generation = newsActionGeneration
        let location = chatInteraction.chatLocation
        let analyticsContext = chatInteraction.captureAnalyticsContext(sourcePeerId: data.peerId)
        return NewsActionContext(context: context, data: data, analyticsContext: analyticsContext, isCurrent: { [weak self, weak chatInteraction] in
            guard let self, let chatInteraction else { return false }
            return self.newsActionGeneration == generation && self.chatInteraction === chatInteraction && self.data?.peerId == data.peerId && chatInteraction.chatLocation == location
        })
    }

    public func update(data: ChatState.NewsChannelData, chatInteraction: ChatInteraction, rightAdditionData: ChatState.AdditionAction?, leftAdditionData: ChatState.AdditionAction?, animated: Bool) {
        let additionsChanged = self.rightAdditionData?.icon != rightAdditionData?.icon || self.leftAdditionData?.icon != leftAdditionData?.icon || (self.rightAddition == nil) != (rightAdditionData == nil) || (self.leftAddition == nil) != (leftAdditionData == nil)
        bindNewsTarget(data: data, chatInteraction: chatInteraction)
        self.rightAdditionData = rightAdditionData
        self.leftAdditionData = leftAdditionData

        let context = chatInteraction.context
        if data.isInNews || data.isMember {
            isAddingToNews = false
        }
        if observedPeerId != data.peerId {
            observedPeerId = data.peerId
            isAddingToNews = false
            let generation = newsActionGeneration
            groupDisposable.set((context.engine.data.subscribe(TelegramEngine.EngineData.Item.Messages.ChatListGroup(id: data.peerId)) |> deliverOnMainQueue).start(next: { [weak self] group in
                guard let self, self.newsActionGeneration == generation else { return }
                self.isArchived = group == .archive
            }))
        }

        if additionsChanged {
            rebuildAdditions(animated: animated)
        } else {
            rebindAdditions()
        }
        applyUpdate(animated: animated)
    }

    private func makeAdditionButton(_ data: ChatState.AdditionAction, chatInteraction: ChatInteraction) -> ImageButton {
        let activeTheme = currentChatTheme ?? theme
        let button = ImageButton()
        button.animates = false
        button.scaleOnClick = true
        button.set(image: data.icon.resolve(activeTheme), for: .Normal)
        button.setAccessibilityLabel(data.icon.accessibilityLabel)
        button.setGlassEffect(size: NSMakeSize(40, 40))
        button.glassTintColor = activeTheme.colors.background.withAlphaComponent(0.4)
        button.sizeToFit(.zero, NSMakeSize(40, 40), thatFit: true)
        bindAddition(button, data: data, chatInteraction: chatInteraction)
        return button
    }

    private func bindAddition(_ button: ImageButton, data: ChatState.AdditionAction, chatInteraction: ChatInteraction) {
        button.removeAllHandlers()
        button.set(handler: { [weak chatInteraction] control in
            if let chatInteraction = chatInteraction {
                data.action(chatInteraction, control)
            }
        }, for: .Click)
    }

    private func rebuildAdditions(animated: Bool) {
        if let view = rightAddition {
            performSubviewRemoval(view, animated: animated)
        }
        rightAddition = nil
        if let view = leftAddition {
            performSubviewRemoval(view, animated: animated)
        }
        leftAddition = nil
        guard let chatInteraction = chatInteraction else {
            return
        }
        if let data = rightAdditionData {
            let button = makeAdditionButton(data, chatInteraction: chatInteraction)
            addSubview(button)
            rightAddition = button
        }
        if let data = leftAdditionData {
            let button = makeAdditionButton(data, chatInteraction: chatInteraction)
            addSubview(button)
            leftAddition = button
        }
        layoutAdditions(size: frame.size, transition: .immediate)
        if animated {
            rightAddition?.layer?.animateAlpha(from: 0, to: 1, duration: 0.2)
            leftAddition?.layer?.animateAlpha(from: 0, to: 1, duration: 0.2)
        }
    }

    private func rebindAdditions() {
        guard let chatInteraction = chatInteraction else {
            return
        }
        if let view = rightAddition, let data = rightAdditionData {
            bindAddition(view, data: data, chatInteraction: chatInteraction)
        }
        if let view = leftAddition, let data = leftAdditionData {
            bindAddition(view, data: data, chatInteraction: chatInteraction)
        }
    }

    private func fadeOut(_ view: ImageView) {
        guard !view.isHidden, let image = view.image else {
            return
        }
        let ghost = ImageView(frame: view.frame)
        ghost.isEventLess = true
        ghost.isAccessibilityDecorative = true
        ghost.contentGravity = view.contentGravity
        ghost.image = image
        contentView.addSubview(ghost)
        ghost.layer?.animateAlpha(from: 1, to: 0, duration: 0.2, removeOnCompletion: false, completion: { [weak ghost] _ in
            ghost?.removeFromSuperview()
        })
    }

    private func applyUpdate(animated: Bool) {
        guard data != nil else {
            return
        }
        let activeTheme = currentChatTheme ?? theme
        glassEffect?.customTint = activeTheme.colors.background.withAlphaComponent(0.4)

        let mode = self.mode
        let previousMode = appliedMode
        guard previousMode != mode else {
            return
        }
        appliedMode = mode
        appliedPalette = activeTheme.colors
        let animated = animated && previousMode != nil
        let transition: ContainedViewLayoutTransition = animated ? .animated(duration: ChatInputNewsChannelView.transitionDuration, curve: .spring) : .immediate
        let previousContainerBounds = containerView.bounds

        let text: String
        let font: NSFont
        let textColor: NSColor
        let icon: CGImage?
        let hasChevron: Bool
        switch mode {
        case .add:
            text = strings().chatInputStateContainersAddToNews
            font = .medium(.title)
            textColor = activeTheme.colors.underSelectedColor
            icon = newsChannelPlusIcon(textColor)
            hasChevron = false
        case .addedToNews:
            text = strings().chatInputStateContainersAddedToNews
            font = .normal(.title)
            textColor = activeTheme.colors.text
            icon = nil
            hasChevron = true
        case let .addedToChats(muted):
            text = strings().chatInputStateContainersAddedToChats
            font = .normal(.title)
            textColor = activeTheme.colors.text
            icon = (muted ? activeTheme.icons.chat_filter_muted : activeTheme.icons.chat_filter_unmuted).highlight(color: textColor)
            hasChevron = true
        }
        setAccessibilityLabel(text)

        let value = DynamicCounterTextView.make(for: text, count: text, font: font, textColor: textColor, width: .greatestFiniteMagnitude, kerned: true, rolling: true)
        titleView.update(value, animated: animated)
        titleView.setFrameSize(value.size)

        if animated {
            fadeOut(iconView)
        }
        let iconWasHidden = iconView.isHidden
        iconView.image = icon
        iconView.isHidden = icon == nil
        iconView.setFrameSize(mode == .add ? NSMakeSize(14, 14) : NSMakeSize(20, 20))

        if animated, !hasChevron {
            fadeOut(chevronView)
        }
        let chevronWasHidden = chevronView.isHidden
        chevronView.image = hasChevron ? activeTheme.icons.general_chevron_down.highlight(color: textColor) : nil
        chevronView.isHidden = !hasChevron
        chevronView.setFrameSize(NSMakeSize(14, 14))

        accentView.backgroundColor = activeTheme.colors.accent
        let showsAccent = mode == .add
        accentView.change(opacity: showsAccent ? 1 : 0, animated: animated, duration: showsAccent ? 0.18 : ChatInputNewsChannelView.transitionDuration)

        containerView.removeAllHandlers()
        containerView.contextMenu = nil
        switch mode {
        case .add:
            containerView.set(handler: { [weak self] _ in
                self?.addToNews()
            }, for: .Click)
        case .addedToNews, .addedToChats:
            containerView.contextMenu = { [weak self] in
                return self?.makeMenu()
            }
        }

        if animated {
            let contentHeight = frame.height - ChatInputView.inputBottomInset
            let titleX: CGFloat = iconView.isHidden ? 0 : iconView.frame.width + 6
            if !iconView.isHidden, iconWasHidden {
                iconView.setFrameOrigin(NSMakePoint(0, floorToScreenPixels(backingScaleFactor, (contentHeight - iconView.frame.height) / 2)))
            }
            if !chevronView.isHidden, chevronWasHidden {
                chevronView.setFrameOrigin(NSMakePoint(titleX + titleView.frame.width + 6, floorToScreenPixels(backingScaleFactor, (contentHeight - chevronView.frame.height) / 2)))
            }
        }

        updateLayout(size: frame.size, transition: transition)

        if animated {
            if !iconView.isHidden {
                iconView.layer?.animateAlpha(from: 0, to: 1, duration: 0.2)
            }
            if !chevronView.isHidden, chevronWasHidden {
                chevronView.layer?.animateAlpha(from: 0, to: 1, duration: 0.2)
            }
            if previousMode == .add || mode == .add {
                runGlare(from: previousContainerBounds, transition: transition)
            }
        }
    }

    private func runGlare(from previousBounds: NSRect, transition: ContainedViewLayoutTransition) {
        let bounds = containerView.bounds
        guard bounds.width > 0, bounds.height > 0, previousBounds.width > 0 else {
            return
        }
        let clip = View(frame: previousBounds)
        clip.isEventLess = true
        clip.layer?.cornerRadius = bounds.height / 2
        clip.layer?.masksToBounds = true
        containerView.addSubview(clip, positioned: .below, relativeTo: contentView)
        transition.updateFrame(view: clip, frame: bounds)

        let bandWidth = bounds.height * 1.1
        let gradient = CAGradientLayer()
        gradient.colors = [NSColor.white.withAlphaComponent(0).cgColor, NSColor.white.withAlphaComponent(0.9).cgColor, NSColor.white.withAlphaComponent(0).cgColor]
        gradient.locations = [0, 0.5, 1]
        gradient.startPoint = CGPoint(x: 0, y: 0.5)
        gradient.endPoint = CGPoint(x: 1, y: 0.5)
        gradient.bounds = CGRect(x: 0, y: 0, width: bandWidth, height: bounds.height * 2.5)
        gradient.position = CGPoint(x: bounds.width + bandWidth, y: bounds.height / 2)
        gradient.transform = CATransform3DMakeRotation(-0.45, 0, 0, 1)
        clip.layer?.addSublayer(gradient)

        let animation = CABasicAnimation(keyPath: "position.x")
        animation.fromValue = -bandWidth
        animation.toValue = bounds.width + bandWidth
        animation.duration = ChatInputNewsChannelView.transitionDuration + 0.1
        animation.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        animation.completion = { [weak clip] _ in
            clip?.removeFromSuperview()
        }
        gradient.add(animation, forKey: "glare")
    }

    private func afterMenuCloses(_ origin: NewsActionContext, isCurrent: @escaping () -> Bool, action: @escaping (NewsActionContext) -> Void) {
        guard isCurrent() else { return }
        let signal = Signal<Void, NoError>.single(Void()) |> delay(0.2, queue: Queue.mainQueue())
        menuActionDisposable.set(origin.analyticsContext.preservingPresentation(signal).start(next: {
            guard isCurrent() else { return }
            action(origin)
        }))
    }

    private func makeMenu() -> ContextMenu? {
        guard mode != .add, let origin = captureNewsAction() else { return nil }
        let presentation = origin.analyticsContext.beginPresentation()
        defer { presentation.end() }
        let selectedMode = mode
        let archived = isArchived
        var consumed = false
        let isCurrent: () -> Bool = { [weak self] in
            guard let self else { return false }
            return origin.isCurrent() && self.mode == selectedMode && self.isArchived == archived
        }
        let schedule: (@escaping (NewsActionContext) -> Void) -> Void = { [weak self] action in
            guard !consumed, isCurrent(), let self else { return }
            consumed = true
            self.afterMenuCloses(origin, isCurrent: isCurrent, action: action)
        }
        let menu = ContextMenu(betterInside: true)
        menu.delegate = menu
        var menuPresentation: AnalyticsPresentation? = origin.analyticsContext.beginPresentation()
        menu.onShow = { _ in menuPresentation = origin.analyticsContext.beginPresentation() }
        menu.onClose = {
            menuPresentation?.end()
            menuPresentation = nil
        }
        switch selectedMode {
        case .add:
            return nil
        case .addedToNews:
            menu.addItem(ContextMenuItem(strings().chatInputStateContainersAddToChats, handler: { [weak self] in
                schedule { [weak self] origin in self?.addToChats(origin) }
            }, itemImage: MenuAnimation.menu_message.value))
            menu.addItem(ContextMenuItem(strings().chatInputStateContainersRemoveFromNews, handler: { [weak self] in
                schedule { [weak self] origin in self?.removeFromNews(origin) }
            }, itemMode: .destruct, itemImage: MenuAnimation.menu_delete.value))
        case let .addedToChats(muted):
            menu.addItem(ContextMenuItem(muted ? strings().chatInputStateContainersNotify : strings().chatInputStateContainersDoNotNotify, handler: { [weak self] in
                schedule { [weak self] origin in self?.toggleMute(origin) }
            }, itemImage: muted ? MenuAnimation.menu_unmuted.value : MenuAnimation.menu_mute.value))
            menu.addItem(ContextMenuItem(isArchived ? strings().chatContextUnarchive : strings().chatContextArchive, handler: { [weak self] in
                schedule { [weak self] origin in self?.toggleArchive(origin, archived: archived) }
            }, itemImage: isArchived ? MenuAnimation.menu_unarchive.value : MenuAnimation.menu_archive.value))
            menu.addItem(ContextMenuItem(strings().chatInputStateContainersRemoveFromChats, handler: { [weak self] in
                schedule { [weak self] origin in self?.removeFromChats(origin) }
            }, itemMode: .destruct, itemImage: MenuAnimation.menu_leave.value))
        }
        return menu
    }

    private func presentJoinError(_ error: JoinChannelError, origin: NewsActionContext) {
        guard origin.isCurrent() else { return }
        let context = origin.context
        switch error {
        case .tooMuchJoined:
            ChatNavigationHooks.shared.showInactiveChannelsOnJoinObserved(context, analyticsContext: origin.analyticsContext)
        case .inviteRequestSent:
            showModalText(for: context.window, text: strings().chatSendJoinRequestInfo, title: strings().chatSendJoinRequestTitle)
        default:
            showModalText(for: context.window, text: strings().unknownError)
        }
    }

    private func addToNews() {
        if let chatInteraction = self.chatInteraction, chatInteraction.hiddenChatsFloor != nil {
            chatInteraction.joinChannel()
            return
        }
        guard mode == .add, !isAddingToNews, let origin = captureNewsAction() else { return }
        let presentation = origin.analyticsContext.beginPresentation()
        defer { presentation.end() }
        let context = origin.context
        let peerId = origin.data.peerId
        let title = origin.data.title
        let request = MetaDisposable()
        newsDisposable.set(request)
        isAddingToNews = true
        applyUpdate(animated: window != nil)
        guard origin.isCurrent() else { return }
        var received = false
        let signal = context.engine.peers.joinChannel(peerId: peerId, hash: nil, forNews: true) |> take(1) |> deliverOnMainQueue
        request.set(origin.analyticsContext.preservingPresentation(signal).start(next: { [weak self] result in
            guard let self, origin.isCurrent() else { return }
            received = true
            switch result {
            case .joined:
                showModalText(for: context.window, text: strings().chatInputStateContainersAddedToNewsConfirmation(title))
            case let .webView(webView):
                self.isAddingToNews = false
                self.applyUpdate(animated: self.window != nil)
                guard origin.isCurrent() else { return }
                ChatNavigationHooks.shared.openJoinChatBotWebViewObserved(context, webView.botPeer.id, webView.url, webView.queryId, peerId, analyticsContext: origin.analyticsContext)
            }
        }, error: { [weak self] error in
            guard let self, origin.isCurrent() else { return }
            self.isAddingToNews = false
            self.applyUpdate(animated: self.window != nil)
            self.presentJoinError(error, origin: origin)
        }, completed: { [weak self] in
            guard !received, let self, origin.isCurrent() else { return }
            self.isAddingToNews = false
            self.applyUpdate(animated: self.window != nil)
        }))
    }

    private func removeFromNews(_ origin: NewsActionContext) {
        guard origin.isCurrent(), !origin.data.isMember else { return }
        let presentation = origin.analyticsContext.beginPresentation()
        defer { presentation.end() }
        let context = origin.context
        confirmLockdownDestructiveAction(for: context.window, scope: .extended, title: strings().confirmDelete, information: origin.data.title, action: strings().confirmDelete) { [weak self] confirmed in
            guard confirmed, origin.isCurrent() else { return }
            self?.actionDisposable.set(origin.analyticsContext.preservingPresentation(context.engine.peers.removePeerChat(peerId: origin.data.peerId, reportChatSpam: false)).start())
            showModalText(for: context.window, text: strings().chatInputStateContainersRemovedFromNewsConfirmation(origin.data.title))
        }
    }

    private func addToChats(_ origin: NewsActionContext) {
        if let chatInteraction = self.chatInteraction, chatInteraction.hiddenChatsFloor != nil {
            chatInteraction.joinChannel()
            return
        }
        guard origin.isCurrent() else { return }
        let presentation = origin.analyticsContext.beginPresentation()
        defer { presentation.end() }
        let context = origin.context
        let peerId = origin.data.peerId
        let title = origin.data.title
        let request = MetaDisposable()
        actionDisposable.set(request)
        let signal = showModalProgress(signal: context.engine.peers.joinChannel(peerId: peerId, hash: nil) |> take(1) |> deliverOnMainQueue, for: context.window)
        guard origin.isCurrent() else { request.dispose(); return }
        request.set(origin.analyticsContext.preservingPresentation(signal).start(next: { result in
            guard origin.isCurrent() else { return }
            switch result {
            case .joined:
                _ = origin.analyticsContext.preservingPresentation(context.engine.peers.updatePeerMuteSetting(peerId: peerId, threadId: nil, muteInterval: Int32.max)).start()
                showModalText(for: context.window, text: strings().chatInputStateContainersAddedToChatsConfirmation(title))
            case let .webView(webView):
                ChatNavigationHooks.shared.openJoinChatBotWebViewObserved(context, webView.botPeer.id, webView.url, webView.queryId, peerId, analyticsContext: origin.analyticsContext)
            }
        }, error: { [weak self] error in
            self?.presentJoinError(error, origin: origin)
        }))
    }

    private func toggleMute(_ origin: NewsActionContext) {
        guard origin.isCurrent() else { return }
        let presentation = origin.analyticsContext.beginPresentation()
        defer { presentation.end() }
        actionDisposable.set(origin.analyticsContext.preservingPresentation(origin.context.engine.peers.togglePeerMuted(peerId: origin.data.peerId, threadId: nil)).start())
    }

    private func toggleArchive(_ origin: NewsActionContext, archived: Bool) {
        guard origin.isCurrent() else { return }
        let presentation = origin.analyticsContext.beginPresentation()
        defer { presentation.end() }
        actionDisposable.set(origin.analyticsContext.preservingPresentation(origin.context.engine.peers.updatePeersGroupIdInteractively(peerIds: [origin.data.peerId], groupId: archived ? .root : .archive)).start())
    }

    private func removeFromChats(_ origin: NewsActionContext) {
        guard origin.isCurrent() else { return }
        let presentation = origin.analyticsContext.beginPresentation()
        defer { presentation.end() }
        let context = origin.context
        let title = origin.data.title
        let request = MetaDisposable()
        actionDisposable.set(request)
        let signal = confirmLockdownDestructiveActionSignal(for: context.window, scope: .extended, title: strings().confirmDelete, information: title, action: strings().confirmDelete)
            |> mapToSignal { confirmed -> Signal<Bool, NoError> in
                guard confirmed, origin.isCurrent() else { return .single(false) }
                return showModalProgress(signal: context.engine.peers.removePeerChat(peerId: origin.data.peerId, reportChatSpam: false), for: context.window)
                    |> map { _ in true }
            }
        guard origin.isCurrent() else { request.dispose(); return }
        request.set(origin.analyticsContext.preservingPresentation(signal).start(next: { removed in
            guard removed, origin.isCurrent() else { return }
            showModalText(for: context.window, text: strings().chatInputStateContainersRemovedFromChatsConfirmation(title))
        }))
    }

    public override func updateLocalizationAndTheme(theme: PresentationTheme) {
        super.updateLocalizationAndTheme(theme: theme)
        let activeTheme = currentChatTheme ?? (theme as! TelegramPresentationTheme)
        if let data = rightAdditionData, let view = rightAddition {
            view.set(image: data.icon.resolve(activeTheme), for: .Normal)
            view.glassTintColor = activeTheme.colors.background.withAlphaComponent(0.4)
        }
        if let data = leftAdditionData, let view = leftAddition {
            view.set(image: data.icon.resolve(activeTheme), for: .Normal)
            view.glassTintColor = activeTheme.colors.background.withAlphaComponent(0.4)
        }
        if appliedPalette != activeTheme.colors {
            appliedMode = nil
            applyUpdate(animated: false)
        }
    }

    private func layoutAdditions(size: NSSize, transition: ContainedViewLayoutTransition) {
        let edge = ChatInputView.inputSideInset
        if let view = leftAddition {
            transition.updateFrame(view: view, frame: NSMakeRect(edge, 0, view.frame.width, view.frame.height))
        }
        if let view = rightAddition {
            transition.updateFrame(view: view, frame: NSMakeRect(size.width - edge - view.frame.width, 0, view.frame.width, view.frame.height))
        }
    }

    private func updateContainerFrame(_ frame: NSRect, transition: ContainedViewLayoutTransition) {
        let previousFrame = containerView.frame
        guard previousFrame != frame else {
            return
        }
        containerView.frame = frame
        guard case let .animated(duration, curve) = transition, previousFrame.origin != frame.origin else {
            return
        }
        let animation: CABasicAnimation
        if curve.timingFunction == .spring {
            animation = makeSpringAnimation("position")
            animation.speed = Float(animation.duration / duration)
        } else {
            animation = CABasicAnimation(keyPath: "position")
            animation.duration = duration
            animation.timingFunction = CAMediaTimingFunction(name: curve.timingFunction)
        }
        animation.fromValue = NSValue(point: NSMakePoint(previousFrame.minX - frame.minX, previousFrame.minY - frame.minY))
        animation.toValue = NSValue(point: .zero)
        animation.isAdditive = true
        containerView.layer?.add(animation, forKey: nil)
    }

    public override func updateLayout(size: NSSize, transition: ContainedViewLayoutTransition) {
        let edge: CGFloat = 10
        let contentHeight = size.height - ChatInputView.inputBottomInset

        layoutAdditions(size: size, transition: transition)

        let iconWidth: CGFloat = iconView.isHidden ? 0 : iconView.frame.width + 6
        let chevronWidth: CGFloat = chevronView.isHidden ? 0 : chevronView.frame.width + 6
        let contentWidth = iconWidth + titleView.frame.width + chevronWidth
        let padding: CGFloat = mode == .add ? 96 : 64
        let containerWidth = min(contentWidth + padding, size.width - edge * 2)
        let containerFrame = NSMakeRect(floorToScreenPixels(backingScaleFactor, (size.width - containerWidth) / 2), 0, containerWidth, contentHeight)

        updateContainerFrame(containerFrame, transition: transition)
        if let glass = glassEffect {
            transition.updateFrame(view: glass, frame: containerView.bounds)
            glass.updateLayout(size: containerView.bounds.size, transition: transition)
        }

        let inset: CGFloat = 2
        let accentFrame = NSMakeRect(inset, inset, containerFrame.width - inset * 2, containerFrame.height - inset * 2)
        transition.updateFrame(view: accentView, frame: accentFrame)
        accentView.layer?.cornerRadius = accentFrame.height / 2

        let contentFrame = NSMakeRect(floorToScreenPixels(backingScaleFactor, (containerFrame.width - contentWidth) / 2), 0, contentWidth, containerFrame.height)
        transition.updateFrame(view: contentView, frame: contentFrame)

        var x: CGFloat = 0
        if !iconView.isHidden {
            transition.updateFrame(view: iconView, frame: CGRect(origin: NSMakePoint(x, floorToScreenPixels(backingScaleFactor, (contentFrame.height - iconView.frame.height) / 2)), size: iconView.frame.size))
            x += iconView.frame.width + 6
        }
        transition.updateFrame(view: titleView, frame: CGRect(origin: NSMakePoint(x, floorToScreenPixels(backingScaleFactor, (contentFrame.height - titleView.frame.height) / 2)), size: titleView.frame.size))
        x += titleView.frame.width
        if !chevronView.isHidden {
            transition.updateFrame(view: chevronView, frame: CGRect(origin: NSMakePoint(x + 6, floorToScreenPixels(backingScaleFactor, (contentFrame.height - chevronView.frame.height) / 2)), size: chevronView.frame.size))
        }
    }
}
