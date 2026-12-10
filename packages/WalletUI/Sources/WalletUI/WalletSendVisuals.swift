import Cocoa
import TGUIKit
import PeerAvatarHooks
import InputDataUI
import LoomCore
import LoomUI
import Localization
import TelegramTheme
import WalletContext

@available(macOS 10.15, *)
private enum WalletSendRateFontCache {
    static let font = walletCardRoundedFont(13, monospacedDigits: false)
}

@available(macOS 10.15, *)
var walletSendRateFont: NSFont {
    return WalletSendRateFontCache.font
}

final class WalletSendMotionClock {
    var timing: WalletSendAmountMotionTiming?

    func sharedTiming(at now: Double) -> WalletSendAmountMotionTiming? {
        return self.timing.flatMap { now - $0.start < $0.duration ? $0 : nil }
    }
}

@available(macOS 10.15, *)
final class WalletSendVisuals {
    private struct Presentation: Equatable {
        let amount: WalletAmountInputModel

        init(_ state: WalletSendState) {
            amount = WalletAmountInputModel(amount: state.amount, mode: state.mode, rate: state.rate, currency: state.currency, revision: state.revision)
        }
    }

    private final class AmountControl: LoomNativeTextInput {
        let input: WalletAmountInputView
        let model: () -> WalletAmountInputModel?
        var onSubmit: ((String) -> Void)?
        var didApply: ((WalletAmountInputModel) -> Void)?
        private var applied: WalletAmountInputModel?
        private var appliedSize: CGSize = .zero
        private var appliedTheme: Int?

        init(input: WalletAmountInputView, model: @escaping () -> WalletAmountInputModel?) {
            self.input = input
            self.model = model
        }

        var view: NSView { input }
        var responder: NSResponder? { input.firstResponder }

        func shake() { input.shake(beep: true) }
        func shake(silent: Bool) { input.shake(beep: !silent) }

        func update(_ element: Element, theme loomTheme: LoomTheme, animated: Bool) {
            if let editor = responder as? NSTextView, editor.isEditable == element.style.disabled {
                editor.isEditable = !element.style.disabled
            }
            let size = element.frame.size
            guard let value = model(), size.width > 0, size.height > 0,
                  value != applied || size != appliedSize || loomTheme.identity != appliedTheme else { return }
            let contentChanged = applied != nil && applied != value
            applied = value
            appliedSize = size
            appliedTheme = loomTheme.identity
            input.update(value, animated: animated && contentChanged)
            didApply?(value)
        }
    }

    private struct RateTitleState {
        var pill: WalletSendRatePill?
        var shown = false
        var animates = false
        var revision = 0
    }

    private final class RateTitleControl: LoomHostFramedControl {
        private let title = WalletSendAnimatedTextView(frame: .zero)
        private let state: () -> RateTitleState
        private let clock: WalletSendMotionClock
        private let schedule: (@escaping () -> Void) -> Void
        private var applied: WalletSendRatePill?
        private var appliedTheme: Int?
        private var shown: Bool?
        private var hasFrame = false
        private var updateRevision = -1
        private var revisionChanged = false
        private var pivotX: CGFloat = 0

        init(clock: WalletSendMotionClock, state: @escaping () -> RateTitleState, schedule: @escaping (@escaping () -> Void) -> Void) {
            self.clock = clock
            self.state = state
            self.schedule = schedule
            title.wantsLayer = true
            title.layer?.opacity = 0
        }

        var view: NSView { title }

        private var duration: Double {
            return NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0.15 : 0.46
        }

        func update(_ element: Element, theme loomTheme: LoomTheme, animated: Bool) {
            var offset: CGFloat = 0
            var current: Element? = element
            while let node = current, node.style.id != "rate" {
                offset += node.frame.origin.x
                current = node.parent
            }
            pivotX = (current?.frame.width ?? element.frame.width) / 2 - offset
            let revision = state().revision
            if revision != updateRevision {
                updateRevision = revision
                revisionChanged = true
                DispatchQueue.main.async { [weak self] in self?.revisionChanged = false }
            }
            let identity = loomTheme.identity
            schedule { [weak self] in self?.apply(themeIdentity: identity) }
        }

        func slotChanged(_ frame: CGRect) {
            let current = state()
            let animate = hasFrame && current.animates && revisionChanged && title.window != nil && title.frame != frame
            hasFrame = true
            revisionChanged = false
            guard title.frame != frame else { return }
            if animate {
                NSAnimationContext.runAnimationGroup { context in
                    context.duration = duration
                    context.timingFunction = CAMediaTimingFunction(controlPoints: 0.4, 1, 0.78, 1)
                    context.allowsImplicitAnimation = true
                    title.animator().frame = frame
                }
            } else {
                title.layer?.removeAnimation(forKey: "position")
                title.layer?.removeAnimation(forKey: "bounds")
                title.frame = frame
            }
        }

        private func apply(themeIdentity: Int) {
            let current = state()
            if let pill = current.pill, pill != applied || themeIdentity != appliedTheme {
                let now = CACurrentMediaTime()
                let shared = clock.sharedTiming(at: now)
                let timing: WalletSendAmountMotionTiming?
                if let applied, current.animates, title.canAnimate {
                    timing = WalletSendAmountMotionTiming(spin: applied.mode != pill.mode, up: !(shared?.up ?? true), start: shared?.start ?? now)
                } else {
                    timing = nil
                }
                applied = pill
                appliedTheme = themeIdentity
                title.update(.init(text: pill.text, numberPrefix: nil, font: walletSendRateFont, color: theme.colors.grayText, isVisible: true, timing: timing, centered: false))
            }
            setShown(current.shown, animated: shown != nil && title.window != nil)
        }

        private func scaleTransform(_ scale: CGFloat) -> CATransform3D {
            let anchor = title.layer?.anchorPoint ?? CGPoint(x: 0.5, y: 0.5)
            let dx = pivotX - title.bounds.width * anchor.x
            let dy = title.bounds.height * (0.5 - anchor.y)
            return CATransform3DConcat(CATransform3DConcat(CATransform3DMakeTranslation(-dx, -dy, 0), CATransform3DMakeScale(scale, scale, 1)), CATransform3DMakeTranslation(dx, dy, 0))
        }

        private func setShown(_ value: Bool, animated: Bool) {
            guard shown != value else { return }
            shown = value
            guard let layer = title.layer else { return }
            if !value {
                title.finishMotion()
            }
            let fromOpacity = layer.presentation()?.opacity ?? layer.opacity
            let fromScale = layer.presentation()?.value(forKeyPath: "transform.scale.x") as? CGFloat ?? (value ? 0.01 : 1.0)
            let toScale: CGFloat = value ? 1.0 : 0.01
            layer.removeAnimation(forKey: "opacity")
            layer.removeAnimation(forKey: "transform")
            layer.opacity = value ? 1.0 : 0.0
            layer.transform = scaleTransform(toScale)
            guard animated else { return }
            let timing = CAMediaTimingFunction(name: .easeInEaseOut)
            let opacity = CABasicAnimation(keyPath: "opacity")
            opacity.fromValue = fromOpacity
            opacity.toValue = layer.opacity
            opacity.duration = 0.2
            opacity.timingFunction = timing
            layer.add(opacity, forKey: "opacity")
            let transform = CABasicAnimation(keyPath: "transform")
            transform.fromValue = NSValue(caTransform3D: scaleTransform(fromScale))
            transform.toValue = NSValue(caTransform3D: layer.transform)
            transform.duration = 0.2
            transform.timingFunction = timing
            layer.add(transform, forKey: "transform")
        }
    }

    private struct ButtonKey: Equatable {
        let title: String
        let subtitle: String
        let isPeerMode: Bool
        let isSending: Bool
        let mode: WalletSendInputMode
        let canSend: Bool

        init(_ state: WalletSendState) {
            title = WalletSendLoomLibrary.buttonTitle(state)
            subtitle = WalletSendLoomLibrary.buttonSubtitle(state)
            isPeerMode = state.isPeerMode
            isSending = state.isSending
            mode = state.mode
            canSend = walletCanSend(state)
        }
    }

    private static func buttonContent(_ current: WalletSendState, clock: WalletSendMotionClock) -> WalletSendButtonContentView.Content {
        let subtitle = WalletSendLoomLibrary.buttonSubtitle(current)
        return .init(
            title: WalletSendLoomLibrary.buttonTitle(current),
            titlePrefix: current.isPeerMode && !current.isSending ? L.wallet.sendControllerSendPrefix : nil,
            subtitle: subtitle.isEmpty ? nil : subtitle,
            color: walletClassicAccent.lightness > 0.8 ? .black : .white,
            isVisible: true,
            mode: current.mode,
            timing: clock.timing
        )
    }

    private final class ButtonTitleControl: LoomNativeControl {
        let content = WalletSendButtonContentView(frame: .zero)
        private let state: () -> WalletSendState?
        private let clock: WalletSendMotionClock

        init(clock: WalletSendMotionClock, state: @escaping () -> WalletSendState?) {
            self.clock = clock
            self.state = state
        }

        var view: NSView { content }

        func update(_ element: Element, theme loomTheme: LoomTheme, animated: Bool) {
            guard let current = state() else { return }
            content.alphaValue = walletCanSend(current) ? 1.0 : 0.5
            content.update(WalletSendVisuals.buttonContent(current, clock: clock))
        }
    }

    let opening = WalletSendOpening()
    private let clock = WalletSendMotionClock()
    private let environment: WalletUIEnvironment
    private let state: () -> WalletSendState
    private var presentation: Presentation
    private var presentationRevision = 0
    private var lastRatePill: WalletSendRatePill?
    private var rateSpinSince: Double = 1
    private var ratePillWasShown = false
    private var ratePillRevision = 0
    private var appliedAmount: WalletAmountInputModel?
    private var pendingTitleUpdate: (() -> Void)?
    private var rateTitleState = RateTitleState()
    private weak var amount: WalletAmountInputView?
    private weak var screen: LoomScreenController?
    private weak var button: TextButton?
    private weak var buttonTitle: WalletSendButtonContentView?
    private var buttonKey: ButtonKey
    private var buttonRevision = 0
    private var isPresented = false

    let presenter: WalletSendRecipientPresenter
    private let avatars: any FeaturePeerAvatarSource

    init(environment: WalletUIEnvironment, avatars: any FeaturePeerAvatarSource, state: @escaping () -> WalletSendState) {
        self.environment = environment
        self.avatars = avatars
        self.state = state
        presenter = WalletSendRecipientPresenter(environment: environment, opening: opening, avatars: avatars)
        self.presentation = Presentation(state())
        self.buttonKey = ButtonKey(state())
        opening.isReady = { [weak self] in
            guard let self, self.isPresented, let amount = self.amount else { return false }
            return amount.window != nil && !amount.bounds.isEmpty
        }
        opening.updateAmount = { [weak self] value in self?.amount?.updateOpening(value) }
        opening.updateRecipient = { [weak self] time in self?.presenter.updateOpening(time: time) }
        opening.recipientFinishing = { [weak self] start, time in self?.presenter.finishing(start: start, from: time) }
        presenter.loomView = { [weak self] in self?.screen?.loomView }
        opening.risingLayers = { [weak self] in
            guard let self else { return [] }
            let layout = self.screen?.loomView
            func mountedLayers(_ element: Element) -> [CALayer] {
                if let layer = element.renderObject as? CALayer, layer.superlayer != nil { return [layer] }
                return element.children.flatMap(mountedLayers)
            }
            let rising = ["balance", "deposit", "sendButton"].compactMap { layout?.element(id: $0) }.flatMap(mountedLayers)
            return rising + [self.buttonTitle?.layer, self.button?.layer].compactMap { $0 }
        }
    }

    func bind(_ screen: LoomScreenController) {
        self.screen = screen
        screen.hostedTextInputResponder = { [weak self] in
            guard let amount = self?.amount, amount.window != nil else { return nil }
            return amount.firstResponder
        }
        screen.decoratePrimaryButton = { [weak self] button in self?.applyPrimaryButton(button) }
    }

    func record(_ state: WalletSendState) -> Value {
        let next = Presentation(state)
        if next != presentation {
            presentation = next
            presentationRevision += 1
        }
        let nextButton = ButtonKey(state)
        if nextButton != buttonKey {
            buttonKey = nextButton
            buttonRevision += 1
        }
        let recipient = presenter.update(WalletSendLoomLibrary.recipientPresentation(state), themeKey: WalletSendLoomLibrary.themeKey())
        return WalletSendLoomLibrary.record(state, presentationRevision: presentationRevision, buttonRevision: buttonRevision, ratePill: ratePillRecord(state), recipient: recipient.record, recipientHeight: recipient.height)
    }

    private func ratePillRecord(_ state: WalletSendState) -> Value {
        let pill = WalletSendLoomLibrary.ratePill(state)
        let previous = lastRatePill
        if let pill {
            if ratePillWasShown, let previous, previous.mode != pill.mode {
                rateSpinSince = CACurrentMediaTime()
            }
            lastRatePill = pill
        }
        let animates = ratePillWasShown && pill != nil
        if lastRatePill != previous || (pill != nil) != ratePillWasShown {
            ratePillRevision += 1
        }
        ratePillWasShown = pill != nil
        rateTitleState = RateTitleState(pill: lastRatePill, shown: pill != nil, animates: animates, revision: ratePillRevision)
        let shown = lastRatePill ?? WalletSendRatePill(text: "", mode: state.mode)
        let line = WalletSendAnimatedTextLine(text: shown.text, font: walletSendRateFont, color: theme.colors.grayText, backingScale: 2)
        return .record([
            "shown": .bool(pill != nil),
            "animates": .bool(animates),
            "revision": .int(ratePillRevision),
            "text": .string(shown.text),
            "titleWidth": .double(Double(line.size.width)),
            "titleHeight": .double(Double(line.size.height)),
            "gram": .bool(shown.mode == .fiat),
            "a11y": .string(shown.mode == .fiat ? walletTonAccessibilityText(shown.text) : shown.text),
            "key": .string(WalletSendLoomLibrary.themeKey() + "-" + theme.colors.grayText.hexString),
            "spinSince": .double(rateSpinSince),
        ])
    }

    func present() {
        isPresented = true
        presenter.windowAvailable()
        amount?.focusWhenPresented()
        opening.update()
    }

    func dismiss() {
        isPresented = false
        pendingTitleUpdate = nil
        opening.finish(animated: false)
        presenter.invalidate()
        if let button {
            WalletSendButtonContentView.remove(from: button)
            button.setAccessibilityLabel(nil)
        }
        button = nil
    }

    func shakeAmount() {
        amount?.shake(beep: false)
    }

    func focusAmount() {
        guard isPresented, let amount, let responder = amount.firstResponder else { return }
        amount.window?.makeFirstResponder(responder)
    }

    func applyPrimaryButton(_ button: TextButton) {
        self.button = button
        let state = state()
        let content = WalletSendButtonContentView.install(in: button)
        content.alphaValue = button.isEnabled ? 1.0 : 0.5
        button.set(text: "", for: .Normal)
        button.set(subtext: nil, for: .Normal)
        content.update(Self.buttonContent(state, clock: clock))
        let subtitle = WalletSendLoomLibrary.buttonSubtitle(state)
        button.setAccessibilityLabel([WalletSendLoomLibrary.buttonTitle(state), subtitle].filter { !$0.isEmpty }.joined(separator: ", "))
    }

    #if arch(arm64)
    func spinForTransfer() { amount?.spinForTransfer() }
    func takeTransferDiamond() -> WalletSendTransferAnimationSource? { amount?.takeTransferDiamond() }
    #endif

    func makeControl(_ element: Element, changed: @escaping (Value) -> Void) -> LoomNativeControl? {
        let frame = NSRect(origin: .zero, size: element.frame.size)
        switch element.style.image {
        case "walletSend:amount":
            let input = WalletAmountInputView(frame: frame, clock: clock, opening: opening)
            amount = input
            appliedAmount = nil
            input.allowsAutofocus = { [weak self] in self?.isPresented == true }
            let control = AmountControl(input: input) { [weak self] in self?.presentation.amount }
            control.didApply = { [weak self] value in
                guard let self else { return }
                self.appliedAmount = value
                let pending = self.pendingTitleUpdate
                self.pendingTitleUpdate = nil
                pending?()
            }
            input.updated = { [weak input] _ in
                guard let input else { return }
                changed(.string(input.inputText))
            }
            input.onReturn = { [weak control] in
                control?.onSubmit?("")
            }
            return control
        case "walletSend:recipientIntro":
            return WalletSendRecipientIntroControl(presenter: presenter, avatars: avatars)
        case "walletSend:buttonTitle":
            let control = ButtonTitleControl(clock: clock, state: { [weak self] in self?.state() })
            buttonTitle = control.content
            return control
        case "walletSend:rateTitle":
            return RateTitleControl(clock: clock, state: { [weak self] in self?.rateTitleState ?? RateTitleState() }, schedule: { [weak self] apply in
                guard let self else { return }
                if self.amount?.window == nil || self.appliedAmount == self.presentation.amount {
                    self.pendingTitleUpdate = nil
                    apply()
                } else {
                    self.pendingTitleUpdate = apply
                }
            })
        default:
            return nil
        }
    }
}
