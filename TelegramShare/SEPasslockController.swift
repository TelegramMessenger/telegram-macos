import Cocoa
import TGUIKit
import LoomCore
import LoomUI
import TelegramCore
import Localization
import Postbox
import SwiftSignalKit
import BuildConfig
//import TelegramMedia



private final class ShareRecoveryTextLabel: Control {
    private static let inkInset = CGSize(width: 2, height: 3)
    private static let document = Document(
        state: [StateSlot(name: "content", initial: .list([]))],
        exprs: [Expr(code: [.slot(0)])],
        nodes: [Node(kind: .text, props: [
            Prop(.spans, .expr(0)), Prop(.paddingH, .constant(.double(Double(inkInset.width)))),
            Prop(.paddingV, .constant(.double(Double(inkInset.height)))), Prop(.accessibilityRole, .constant(.string("none")))
        ])]
    )

    private let registry: LoomHostText
    private let loom: LoomView
    private var text = NSAttributedString(string: "")
    private var measuredWidth: CGFloat?
    private var spokenText: String?

    required init(frame frameRect: NSRect) {
        let registry = LoomHostText(limit: 1, keepsTextForRegistration: true)
        self.registry = registry
        loom = LoomView(document: Self.document, frame: .zero, trust: .app, rendersInitially: false, hostTextRegistry: registry)
        super.init(frame: frameRect)
        userInteractionEnabled = false
        if #available(macOS 14.0, *) {
            clipsToBounds = false
        }
        layer?.masksToBounds = false
        loom.acceptsFocus = false
        loom.backgroundToken = "clear"
        addSubview(loom)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func update(_ text: NSAttributedString) {
        guard self.text != text else { return }
        self.text = text
        let spoken = TGUIKitAccessibility.trimmingTrailingChevron(TGUIKitAccessibility.spokenText(text))
        spokenText = spoken.isEmpty ? nil : spoken
        measuredWidth = nil
    }

    func measure(width: CGFloat) {
        guard measuredWidth != width else { return }
        measuredWidth = width
        let layout = TextSystem.shapeAttributedText(text, maxWidth: width, alignment: .center)
        let content: Value
        if let layout {
            let generation = registry.register("message", layout.withPaletteIdentity(loom.theme.identity))
            content = .list([.record(["text": .string(text.string), "host": .string("message"), "gen": .int(Int(generation))])])
        } else {
            registry.unregister("message")
            content = .list([])
        }
        loom.performPresentationUpdate {
            setFrameSize(layout?.size ?? .zero)
            loom.frame = layout == nil ? .zero : bounds.insetBy(dx: -Self.inkInset.width, dy: -Self.inkInset.height)
            loom.runtime.set("content", content)
        }
        loom.updateNow()
    }

    override func isAccessibilityElement() -> Bool {
        TGUIKitAccessibility.isEnabled && !TGUIKitAccessibility.isVisuallyHidden(self) && spokenText != nil
    }

    override func accessibilityRole() -> NSAccessibility.Role? {
        TGUIKitAccessibility.isEnabled ? .staticText : super.accessibilityRole()
    }

    override func accessibilityLabel() -> String? { nil }

    override func accessibilityValue() -> Any? { spokenText }

    override func isAccessibilitySelectorAllowed(_ selector: Selector) -> Bool {
        if selector == #selector(accessibilityPerformPress) {
            return !TGUIKitAccessibility.isEnabled || userInteractionEnabled
        }
        return super.isAccessibilitySelectorAllowed(selector)
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard bounds.contains(convert(point, from: superview)) else { return nil }
        return super.hitTest(point) == nil ? nil : self
    }
}

private class PasscodeLockView : Control, NSTextFieldDelegate {
    fileprivate let input = NSSecureTextField(frame: NSZeroRect)
    fileprivate let inputContainer = View()
    private let nextButton = ImageButton()
    
    fileprivate var cancel:ImageButton = ImageButton()
    private let animationView: SE_LottiePlayerView = .init(frame: NSMakeRect(0, 0, 150, 150))
    private let recoveryTextView = ShareRecoveryTextLabel(frame: .zero)
    fileprivate let retryButton: TextButton = {
        let caption = LoomAttributedText(frame: NSMakeRect(0, 0, 16, 14), alignment: .center, usesNativeFontSmoothing: true)
        return TextButton(titleView: caption, updateTitle: { text in
            let filter = PresentationTheme.current.contentFilter
            caption.setContentFilter(filter.isIdentity ? nil : LoomHostTextContentFilter(id: filter, applyBGRA: filter.applyBGRA))
            caption.update(text, width: .greatestFiniteMagnitude, lineLimit: 1)
        })
    }()
    fileprivate private(set) var isShowingRecovery = false
        
    fileprivate let value:ValuePromise<String> = ValuePromise(ignoreRepeated: false)
    required init(frame frameRect: NSRect) {
        input.stringValue = ""
        super.init(frame: frameRect)
        
        self.backgroundColor = theme.colors.background
        
        cancel.set(image: theme.icons.modalClose, for: .Normal)
        cancel.setAccessibilityLabel(L.voiceOver.commonClose)
        _ = cancel.sizeToFit(.zero, NSMakeSize(30, 30), thatFit: true)

        
        inputContainer.addSubview(input)
        addSubview(animationView)
        addSubview(inputContainer)
        addSubview(nextButton)
        addSubview(cancel)
        addSubview(recoveryTextView)
        addSubview(retryButton)
        recoveryTextView.isHidden = true
        retryButton.isHidden = true
        retryButton.autohighlight = false
        retryButton.scaleOnClick = true
        
        input.isBordered = false
        input.isBezeled = false
        input.focusRingType = .none
        input.alignment = .left
        input.delegate = self
        
        let path = Bundle.main.path(forResource: "duck_passcode", ofType: "tgs")
        if let path = path {
            let data = try? Data(contentsOf: URL(fileURLWithPath: path))
            if let data = data {
                animationView.set(SE_LottieAnimation(compressed: data, key: .init(key: .bundle("duck_passcode"), size: NSMakeSize(150, 150)), playPolicy: .onceEnd))
            }
        }
        
        let attr = NSMutableAttributedString()
        _ = attr.append(string: L.shareExtension.passcodePlaceholder, color: theme.colors.grayText, font: NSFont.normal(FontSize.text))
        attr.setAlignment(.left, range: attr.range)
        input.placeholderAttributedString = attr
        input.backgroundColor = .clear
        input.font = NSFont.normal(FontSize.text)
        input.textColor = theme.colors.text
        input.textView?.insertionPointColor = theme.colors.text
        input.sizeToFit()
        
        input.target = self
        input.action = #selector(checkPasscode)
        
        nextButton.set(handler: { [weak self] _ in
            self?.checkPasscode()
        }, for: .SingleClick)
    }
    
    override func mouseMoved(with event: NSEvent) {
        
    }
    
    
    
    @objc func checkPasscode() {
        value.set(input.stringValue)
    }

    func showRecovery(_ text: String, retryTitle: String?) {
        isShowingRecovery = true
        recoveryTextView.update(.initialize(string: text, color: theme.colors.text, font: .normal(.text)))
        recoveryTextView.isHidden = false
        if let retryTitle {
            retryButton.set(text: retryTitle, for: .Normal)
        }
        retryButton.isHidden = retryTitle == nil
        inputContainer.isHidden = true
        nextButton.isHidden = true
        needsLayout = true
    }

    func hideRecovery() {
        isShowingRecovery = false
        recoveryTextView.isHidden = true
        retryButton.isHidden = true
        inputContainer.isHidden = false
        nextButton.isHidden = false
        input.stringValue = ""
        needsLayout = true
    }
    
    func update() {
        inputContainer.backgroundColor = theme.colors.grayBackground
        
        
        nextButton.setAccessibilityLabel(L.voiceOver.commonUnlock)
        nextButton.autohighlight = false
        nextButton.scaleOnClick = true
        nextButton.set(background: theme.colors.accentIcon, for: .Normal)
        nextButton.set(image: theme.icons.passcodeLogin, for: .Normal)
        nextButton.setFrameSize(26, 26)
        nextButton.scaleOnClick = true
        nextButton.layer?.cornerRadius = nextButton.frame.height / 2

        retryButton.set(font: .medium(.text), for: .Normal)
        retryButton.set(color: theme.colors.underSelectedColor, for: .Normal)
        retryButton.set(background: theme.colors.accent, for: .Normal)
        retryButton.layer?.cornerRadius = 15
        
        needsLayout = true
        
    }
    
    

    override func layout() {
        super.layout()
        
        animationView.centerX(y: 90)

        inputContainer.setFrameSize(NSMakeSize(frame.width - 80 - 30 - 10, 34))
        inputContainer.layer?.cornerRadius = inputContainer.frame.height / 2
        
        input.frame = inputContainer.focus(NSMakeSize(inputContainer.frame.width - 20, input.frame.height)).offsetBy(dx: 0, dy: -2)
        
        inputContainer.setFrameOrigin(NSMakePoint(40, animationView.frame.maxY + 20))
        
        
        nextButton.setFrameOrigin(NSMakePoint(inputContainer.frame.maxX + 10, inputContainer.frame.minY + 4))
        
        cancel.setFrameOrigin(10, 10)

        if isShowingRecovery {
            recoveryTextView.measure(width: frame.width - 60)
            recoveryTextView.centerX(y: animationView.frame.maxY + 10)
            _ = retryButton.sizeToFit(NSMakeSize(14, 0), NSMakeSize(0, 30), thatFit: true)
            retryButton.centerX(y: recoveryTextView.frame.maxY + 10)
        }
    }
    
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}

class SEPasslockController: ModalViewController {

    private let valueDisposable = MetaDisposable()
    private let deviceKeyRecovery: DeviceKeyRecovery
    private let cancelImpl:()->Void
    private let checkNextValue: (String) -> AppEncryptionStatus
    private let retry: () -> AppEncryptionStatus
    private let initialStatus: AppEncryptionStatus
    private let verificationQueue: Queue
    private let verificationDisposable = MetaDisposable()
    private var verificationInProgress = false
    private var cancelled = false
    private var unlocked = false
    private var passcode: AppPasscodeState
    private let passcodeState: () -> AppPasscodeState
    private var showingOpening = false
    init(status: AppEncryptionStatus, verificationQueue: Queue, deviceKeyRecovery: DeviceKeyRecovery = DeviceKeyRecovery(log: { Logger.shared.log("DeviceKeyRecovery", $0) }), passcode: AppPasscodeState = .unknown, passcodeState: @escaping () -> AppPasscodeState = { .unknown }, checkNextValue: @escaping (String) -> AppEncryptionStatus, retry: @escaping () -> AppEncryptionStatus, cancelImpl:@escaping()->Void) {
        self.deviceKeyRecovery = deviceKeyRecovery
        self.passcode = passcode
        self.passcodeState = passcodeState
        self.cancelImpl = cancelImpl
        self.checkNextValue = checkNextValue
        self.retry = retry
        self.initialStatus = status
        self.verificationQueue = verificationQueue
        super.init(frame: NSMakeRect(0, 0, 340, 310))
    }

    private func showRecovery(_ text: String, retryTitle: String?) {
        showingOpening = false
        genericView.showRecovery(text, retryTitle: retryTitle)
    }

    private func hideRecovery() {
        showingOpening = false
        genericView.hideRecovery()
    }

    private func showOpening() {
        guard !showingOpening else {
            return
        }
        showingOpening = true
        genericView.showRecovery(L.coldStart.recoveryOpening, retryTitle: nil)
    }

    private func apply(_ status: AppEncryptionStatus) {
        if deviceKeyRecovery.handle(status, retry: { [weak self] in
            guard let self else { return }
            self.verify(self.deviceKeyRecovery.loggingOutcome(of: self.retry), passcode: false)
        }, waiting: { [weak self] in
            self?.showRecovery(L.deviceKeyRecovery.waiting + "\n\n" + L.deviceKeyRecovery.automaticContinuation, retryTitle: L.coldStart.passlockControllerTryAgain)
        }) {
            if !deviceKeyRecovery.isWaiting {
                showOpening()
            }
            return
        }
        switch status {
        case .ok:
            hideRecovery()
            unlocked = true
        case .wrongPasscode, .recoveryPending:
            if passcode == .set {
                hideRecovery()
                window?.makeFirstResponder(firstResponder())
            } else {
                showRecovery(L.coldStart.recoveryNotReady, retryTitle: L.coldStart.passlockControllerTryAgain)
            }
        case .deviceKeyUnavailable:
            break
        case .databaseUnavailable:
            showRecovery(L.coldStart.shareExtensionDiskUnavailable, retryTitle: L.coldStart.passlockControllerTryAgain)
        case .deviceKeyMissing, .deviceKeyMismatch, .deviceKeyDamaged, .damaged:
            showRecovery(L.coldStart.shareExtensionDataUnavailable, retryTitle: nil)
        @unknown default:
            showRecovery(L.coldStart.recoveryNotReady, retryTitle: L.coldStart.passlockControllerTryAgain)
        }
    }

    private func verify(_ operation: @escaping () -> AppEncryptionStatus, passcode: Bool) {
        guard !cancelled, !unlocked, !verificationInProgress else {
            return
        }
        verificationInProgress = true
        let passcodeState = self.passcodeState
        let result = Signal<(AppEncryptionStatus, AppPasscodeState?), NoError> { subscriber in
            let status = operation()
            subscriber.putNext((status, status == .ok ? nil : passcodeState()))
            subscriber.putCompletion()
            return EmptyDisposable
        } |> runOn(verificationQueue) |> deliverOnMainQueue
        verificationDisposable.set(result.start(next: { [weak self] status, state in
            guard let self, !self.cancelled else {
                return
            }
            self.verificationInProgress = false
            if let state {
                self.passcode = state
            }
            if passcode, self.passcode == .set, status == .wrongPasscode || status == .recoveryPending {
                self.genericView.inputContainer.shake()
            } else {
                self.apply(status)
            }
        }))
    }

    private func cancelVerification() {
        cancelled = true
        deviceKeyRecovery.cancel()
        verificationDisposable.set(nil)
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        cancelVerification()
    }
    
    override var isFullScreen: Bool {
        return true
    }
    
    private var genericView:PasscodeLockView {
        return self.view as! PasscodeLockView
    }
    
    override func viewDidLoad() {
        super.viewDidLoad()
        genericView.cancel.set(handler: { [weak self] _ in
            self?.cancelVerification()
            self?.cancelImpl()
        }, for: .Click)
        
        genericView.retryButton.set(handler: { [weak self] _ in
            guard let self, !self.unlocked else {
                return
            }
            if self.deviceKeyRecovery.isActive {
                self.deviceKeyRecovery.retryNow()
            } else {
                self.verify(self.retry, passcode: false)
            }
        }, for: .Click)

        valueDisposable.set((genericView.value.get() |> deliverOnMainQueue).start(next: { [weak self] value in
            guard let `self` = self, !self.unlocked, !self.deviceKeyRecovery.isActive, !self.genericView.isShowingRecovery else {
                return
            }
            let check = self.checkNextValue
            self.verify({ check(value) }, passcode: true)
        }))
        
        genericView.update()
        if initialStatus == .ok {
            showOpening()
            Queue.mainQueue().async { [weak self] in
                guard let self, !self.unlocked else {
                    return
                }
                self.verify(self.retry, passcode: false)
            }
        } else {
            apply(initialStatus)
        }
        readyOnce()
        
    }
    
    
    override func escapeKeyAction() -> KeyHandlerResult {
        return .invoked
    }
    
    override func firstResponder() -> NSResponder? {
        if !(window?.firstResponder is NSText) {
            return genericView.input
        }
        let editor = self.window?.fieldEditor(true, for: genericView.input)
        if window?.firstResponder != editor {
            return genericView.input
        }
        return editor
        
    }
    
    override var responderPriority: HandlerPriority {
        return .modal
    }
    
    deinit {
        deviceKeyRecovery.cancel()
        valueDisposable.dispose()
        verificationDisposable.dispose()
        self.window?.removeAllHandlers(for: self)
    }
    
    override func viewClass() -> AnyClass {
        return PasscodeLockView.self
    }
    
}

