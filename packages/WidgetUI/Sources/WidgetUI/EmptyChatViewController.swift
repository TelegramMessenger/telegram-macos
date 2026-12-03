import Cocoa
import TGUIKit
import TelegramCore

import SwiftSignalKit
import InAppSettings
import Localization
import TelegramTheme
import TelegramIconsTheme
import TelegramContext
import TelegramUtils
import InputDataUI
import LoomUI



private final class EmptyChatPlaceholderCaption: View {
    private let caption = LoomAttributedText(frame: .zero, alignment: .center, usesNativeFontSmoothing: true)
    private var visualEffect: VisualEffect?
    private var text = NSAttributedString()

    required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        isEventLess = true
        addSubview(caption)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func setText(_ text: NSAttributedString, theme: TelegramPresentationTheme, blur: Bool) {
        self.text = text
        let filter = theme.contentFilter
        caption.setContentFilter(filter.isIdentity ? nil : LoomHostTextContentFilter(id: filter, applyBGRA: filter.applyBGRA))
        updateVisualEffectBackground(for: self, visualEffect: &visualEffect, blurBackground: blur ? theme.chatServiceItemColor : nil)
        backgroundColor = blur ? .clear : theme.chatBackground
        layer?.masksToBounds = blur
    }

    func measure(width: CGFloat, padded: Bool) {
        caption.update(text, width: width, lineLimit: 1)
        let size = caption.frame.size
        setFrameSize(padded ? NSSize(width: size.width + 16, height: size.height + 6) : size)
        caption.setFrameOrigin(padded ? NSPoint(x: 8, y: 3) : .zero)
        visualEffect?.frame = bounds
    }

    override func isAccessibilityElement() -> Bool {
        TGUIKitAccessibility.isEnabled && !TGUIKitAccessibility.isVisuallyHidden(self) && accessibilityValue() != nil
    }

    override func accessibilityRole() -> NSAccessibility.Role? {
        TGUIKitAccessibility.isEnabled ? .staticText : super.accessibilityRole()
    }

    override func accessibilityLabel() -> String? { nil }

    override func accessibilityValue() -> Any? {
        let value = TGUIKitAccessibility.trimmingTrailingChevron(TGUIKitAccessibility.spokenText(text))
        return value.isEmpty ? nil : value
    }

    override func isAccessibilitySelectorAllowed(_ selector: Selector) -> Bool {
        selector == #selector(accessibilityPerformPress) ? !TGUIKitAccessibility.isEnabled : super.isAccessibilitySelectorAllowed(selector)
    }
}

public class EmptyChatView : View {
    private let containerView: View = View()
    private let label = EmptyChatPlaceholderCaption(frame: .zero)
    private let imageView:ImageView = ImageView()
    
    public let toggleTips: ImageButton = ImageButton()

    private var navigationOverflow: CGFloat = 0
    
    private var cards: NSView?
    
    public func toggleTips(_ isEnabled: Bool, animated: Bool, view: NSView) {
        if isEnabled {
            addSubview(view)
            self.cards = view
            view.frame = NSMakeRect(0, 0, frame.width, 370)
            view.center()
            if animated {
                view.layer?.animateAlpha(from: 0, to: 1, duration: 0.3, timingFunction: .spring)
                view.layer?.animateScaleSpring(from: 0.1, to: 1, duration: 0.3)
            }
        } else {
            performSubviewRemoval(view, animated: animated, duration: 0.3, timingFunction: .spring, checkCompletion: true)
            if animated {
                view.layer?.animateScaleSpring(from: 1, to: 0.1, duration: 0.3, bounce: false)
            }

            self.cards = nil
        }
        containerView.change(opacity: isEnabled ? 0 : 1, animated: animated)
        toggleTips.set(image: self.cards == nil ? TelegramThemeHooks.shared.image(.iconEmptyShowTips).precomposed(theme.colors.text) : theme.icons.glass_close, for: .Normal)
        updateToggleTipsAccessibility()

        
    }
    
    private func updateToggleTipsAccessibility() {
        if cards == nil {
            toggleTips.setAccessibilityLabel(L.voiceOver.commonShowTips)
        } else {
            toggleTips.setAccessibilityLabel(L.voiceOver.commonClose)
        }
    }
    
    public required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        self.layer = CAGradientLayer()
        self.layer?.disableActions()
        
        toggleTips.set(image: theme.icons.glass_close, for: .Normal)
        toggleTips.setGlassEffect(size: NSMakeSize(40, 40))
        toggleTips.sizeToFit(.zero, NSMakeSize(40, 40), thatFit: true)

        toggleTips.autohighlight = false
        toggleTips.scaleOnClick = true

        addSubview(containerView)
        containerView.addSubview(imageView)
        containerView.addSubview(label)
        imageView.isAccessibilityDecorative = true
        addSubview(toggleTips)
        updateLocalizationAndTheme(theme: theme)
    }
    
    public override func updateLocalizationAndTheme(theme: PresentationTheme) {
        super.updateLocalizationAndTheme(theme: theme)
        let theme = (theme as! TelegramPresentationTheme)
        imageView.image = theme.icons.chatEmpty
        switch theme.controllerBackgroundMode {
        case .plain:
            imageView.isHidden = false
        default:
            imageView.isHidden = true
        }
        
        toggleTips.set(image: cards == nil ? TelegramThemeHooks.shared.image(.iconEmptyShowTips).precomposed(theme.colors.text) : theme.icons.glass_close, for: .Normal)
        updateToggleTipsAccessibility()


        imageView.sizeToFit()
        let text = NSAttributedString.initialize(string: L.emptyPeer.description,
                                                 color: imageView.isHidden ? theme.chatServiceItemTextColor : theme.colors.grayText,
                                                 font: .medium(imageView.isHidden ? .text : .header))
        label.setText(text, theme: theme, blur: imageView.isHidden && theme.bubbled)
        needsLayout = true
    }
    
    public required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    public override func layout() {
        super.layout()
        label.measure(width: frame.width - 20, padded: imageView.isHidden)
        
        cards?.frame = NSMakeRect(0, 0, frame.width, 370)
        cards?.center()
        
        
        
        if imageView.isHidden {
            
            containerView.setFrameSize(label.frame.width + 20, 24)
            containerView.center()
            label.center()
            label.layer?.cornerRadius = label.frame.height / 2
            containerView.layer?.cornerRadius = containerView.frame.height / 2
        } else {
            containerView.setFrameSize(max(imageView.frame.width, label.frame.width) + 40, imageView.frame.size.height + label.frame.size.height + 70)
            imageView.centerX(y: 20)
            containerView.center()
            label.centerX(y: imageView.frame.maxY + 30)
            containerView.layer?.cornerRadius = 0
        }
        
        toggleTips.setFrameOrigin(NSMakePoint(frame.width - toggleTips.frame.width - 12, 12 + navigationOverflow))
    }

    public func updateNavigationOverflow(_ overflow: CGFloat, transition: ContainedViewLayoutTransition) {
        guard navigationOverflow != overflow else {
            return
        }
        navigationOverflow = overflow
        let origin = NSMakePoint(frame.width - toggleTips.frame.width - 12, 12 + overflow)
        transition.updateFrame(view: toggleTips, frame: CGRect(origin: origin, size: toggleTips.frame.size))
    }
}

open class EmptyChatViewController<Context: AccountContextProtocol>: TelegramGenericViewController<EmptyChatView, Context> {
    
    open override var defaultBarTitle: String {
        return localizedString("Telegram.EmptyChatViewController")
    }
    
    private let cards: LoomScreenController?
    public override var wantsContainerGlass: Bool {
        return false
    }

    private let hiddenSpace: WidgetHiddenSpaceCard?

    public init(_ context: Context, hiddenSpace: WidgetHiddenSpaceCard? = nil) {
        self.hiddenSpace = hiddenSpace
        var leading: [ViewController] = []
        if let hiddenSpace = hiddenSpace, let controller = LoomScreens.controller("widget.hiddenspace", context: context, native: ["card": hiddenSpace]) {
            controller.bar = .init(height: 0)
            leading.append(controller)
        }
        cards = widgetCarouselController(context, leading: leading)
        super.init(context)
        self.bar = NavigationBarStyle(height:0)
        self.insets = NSEdgeInsets()
    }

    
    public override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
    }
    
    public override func escapeKeyAction() -> KeyHandlerResult {
        return .rejected
    }

    public override func updateNavigationHeaderOverflow(_ overflow: CGFloat, transition: ContainedViewLayoutTransition) {
        super.updateNavigationHeaderOverflow(overflow, transition: transition)
        if isLoaded() {
            genericView.updateNavigationOverflow(overflow, transition: transition)
        }
    }
    public override func updateLocalizationAndTheme(theme: PresentationTheme) {
        super.updateLocalizationAndTheme(theme: theme)
        let theme = (theme as! TelegramPresentationTheme)
        self.backgroundColor = .clear
        self.cards?.updateLocalizationAndTheme(theme: theme)
    }
    
    public override var backdorColor: NSColor {
        return .clear
    }
    
    public override func updateBackgroundColor(_ backgroundMode: TableBackgroundMode) {
        super.updateBackgroundColor(backgroundMode)
        
    }
    
    override public var isOpaque: Bool {
        return false
    }
    
    public override var responderPriority: HandlerPriority {
        return .medium
    }
    
    public override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        let context = self.context
        context.globalPeerHandler.set(.single(nil))
        
        window?.set(handler: { _ in
            context.bindings.globalSearch("", nil, nil)
            return .invoked
        }, with: self, for: .F, priority: .modal, modifierFlags: [.command])
    }
    
    public override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        window?.removeAllHandlers(for: self)
    }
    
    public override func backKeyAction() -> KeyHandlerResult {
        return cards?.handle("key", [.string("left")]) == true ? .invoked : .rejected
    }
    public override func nextKeyAction() -> KeyHandlerResult {
        return cards?.handle("key", [.string("right")]) == true ? .invoked : .rejected
    }
    
    public override func viewDidLoad() {
        super.viewDidLoad()
        guard let cards else {
            genericView.toggleTips.isHidden = true
            readyOnce()
            return
        }
        cards.isEmbeddedPage = true
        cards.observe("firstReady") { [weak self] value in
            if value.isTruthy {
                self?.readyOnce()
            }
        }
        let cardsView = cards.view
        if cards.currentState["firstReady"]?.isTruthy == true {
            readyOnce()
        }
        
        if self.hiddenSpace != nil {
            self.genericView.toggleTips(true, animated: false, view: cardsView)
            self.genericView.toggleTips.isHidden = true
            return
        }
        
        self.genericView.toggleTips(FastSettings.emptyTips, animated: false, view: cardsView)
        
        self.genericView.toggleTips.set(handler: { [weak self] _ in
            guard let cards = self?.cards?.view else {
                return
            }
            FastSettings.updateEmptyTips(!FastSettings.emptyTips)
            self?.genericView.toggleTips(FastSettings.emptyTips, animated: true, view: cards)
        }, for: .Click)
    }
    
    
    
    public override var window: Window? {
        return context.window
    }
}
