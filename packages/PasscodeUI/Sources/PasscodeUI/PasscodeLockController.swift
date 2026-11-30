import Cocoa
import Foundation
import TGUIKit
import TelegramCore
import Postbox
import SwiftSignalKit
import Localization
import ColorPalette
import InAppSettings
import TelegramTheme
import TelegramContext
import TelegramUtils
import AlertsUI
import SystemPermissions
import BuildConfig
import LocalAuthentication
import InputDataUI
import GeneralRows

private class TouchIdContainerView : View {
    fileprivate let button: TextButton = TextButton()
    
    public required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        addSubview(button)
        
        button.scaleOnClick = true
        button.autohighlight = false
        button.style = ControlStyle(font: .medium(.title), foregroundColor: theme.colors.underSelectedColor, backgroundColor: theme.colors.accent, highlightColor: theme.colors.accent)
        button.set(font: .medium(.title), for: .Normal)
        button.set(color: theme.colors.underSelectedColor, for: .Normal)

        button.set(text: strings().passcodeUseTouchId, for: .Normal)
        button.set(image: theme.icons.passcodeTouchId, for: .Normal)
        button.layer?.cornerRadius = 18
    }
    
    public required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    public override func layout() {
        super.layout()
        _ = button.sizeToFit(NSMakeSize(16, 0), NSMakeSize(0, 36), thatFit: true)
        button.centerX(y: frame.height - button.frame.height)
        
    }
    
    public override func draw(_ layer: CALayer, in ctx: CGContext) {
        super.draw(layer, in: ctx)
        
        let (text, layout) = TextNode.layoutText(NSAttributedString.initialize(string: strings().passcodeOr, color: theme.chatServiceItemTextColor, font: .normal(.title)), theme.colors.background, 1, .end, NSMakeSize(.greatestFiniteMagnitude, .greatestFiniteMagnitude), nil, false, .center)
        
        let f = focus(text.size)
        layout.draw(NSMakeRect(f.minX, 0, f.width, f.height), in: ctx, backingScaleFactor: backingScaleFactor, backgroundColor: backgroundColor)
        
        ctx.setFillColor(theme.chatServiceItemTextColor.cgColor)
        ctx.fill(NSMakeRect(0, floorToScreenPixels(backingScaleFactor, f.height / 2), f.minX - 10, .borderSize))
        
        ctx.setFillColor(theme.chatServiceItemTextColor.cgColor)
        ctx.fill(NSMakeRect(f.maxX + 10, floorToScreenPixels(backingScaleFactor, f.height / 2), f.minX - 10, .borderSize))
    }
}

private final class PasscodeFieldCell: NSSecureTextFieldCell {
    var selectionAttributes: [NSAttributedString.Key: Any]?

    override func setUpFieldEditorAttributes(_ textObj: NSText) -> NSText {
        let editor = super.setUpFieldEditorAttributes(textObj)
        if let selectionAttributes, let textView = editor as? NSTextView {
            textView.selectedTextAttributes = selectionAttributes
        }
        return editor
    }
}

public final class PasscodeField : NSSecureTextField {
    public override class var cellClass: AnyClass? {
        get { PasscodeFieldCell.self }
        set { super.cellClass = newValue }
    }

    fileprivate func updateSelectionStyle(theme: TelegramPresentationTheme) {
        let attributes: [NSAttributedString.Key: Any]?
        if theme.colors.parent.isMonochrome {
            attributes = [.backgroundColor: theme.inputTheme.selectingColor, .foregroundColor: theme.colors.text]
        } else {
            attributes = nil
        }
        (cell as? PasscodeFieldCell)?.selectionAttributes = attributes
        if let editor = currentEditor() as? NSTextView {
            editor.selectedTextAttributes = attributes ?? [
                .backgroundColor: NSColor.selectedTextBackgroundColor,
                .foregroundColor: NSColor.selectedTextColor
            ]
        }
    }

    
    public override func resignFirstResponder() -> Bool {
        (self.delegate as? PasscodeLockView)?.controlTextDidBeginEditing(Notification(name: NSControl.textDidChangeNotification))
        return super.resignFirstResponder()
    }
    
    public override func becomeFirstResponder() -> Bool {
        (self.delegate as? PasscodeLockView)?.controlTextDidEndEditing(Notification(name: NSControl.textDidChangeNotification))
        let result = super.becomeFirstResponder()
        if result {
            currentEditor()?.selectedRange = NSMakeRange(currentEditor()?.string.length ?? 0, 0)
        }
        return result
    }
}


public class PasscodeLockView : Control, NSTextFieldDelegate {
    private let backgroundView: BackgroundView = BackgroundView(frame: .zero)
    private let visualEffect: NSVisualEffectView = NSVisualEffectView(frame: .zero)

    
    fileprivate let nameView:TextView = TextView()
    public let input:PasscodeField
    private let nextButton: Control = Control()
    private let submitIndicator = PasscodeSubmitIndicator(frame: NSMakeRect(0, 0, 26, 26))
    private var hasTouchId:Bool = false
    private let touchIdContainer:TouchIdContainerView = TouchIdContainerView(frame: NSMakeRect(0, 0, 240, 76))
    fileprivate let logoutTextView:TextView = TextView()
    public let value:ValuePromise<String> = ValuePromise(ignoreRepeated: false)
    public var logoutImpl:() -> Void = {}
    fileprivate var useTouchIdImpl:() -> Void = {}
    private let inputContainer: View = View()
    private let inputGlass: LiquidGlassView = LiquidGlassView(frame: NSZeroRect, cornerRadius: 18, hasShadow: true, hasBorder: true)
    private var fieldState: SearchFieldState = .Focus
    private let recoveryTextView: TextView = TextView()
    private let recoveryButton: TextButton = TextButton()
    private var recoveryText: String?
    private var recoveryRetry: (() -> Void)?
    private var recoveryActionButtons: [TextButton] = []
    public var isLogoutVisible: Bool = true {
        didSet {
            logoutTextView.isHidden = !isLogoutVisible
        }
    }

    private static let inputSize = NSMakeSize(240, 36)
    private static let buttonSize = NSMakeSize(26, 26)
    private static let buttonInset: CGFloat = 5
    private static let textInset: CGFloat = 14
    private static let textToButtonGap: CGFloat = 8
    private static let failedAttemptHold: CFTimeInterval = 1.0

    public required init(frame frameRect: NSRect) {
        input = PasscodeField(frame: NSZeroRect)
        input.stringValue = ""
        backgroundView.useSharedAnimationPhase = false
        super.init(frame: frameRect)
        
        addSubview(backgroundView)
       // addSubview(visualEffect)
        
        visualEffect.state = .active
        visualEffect.blendingMode = .withinWindow
        
        autoresizingMask = [.width, .height]
        self.backgroundColor = .clear
        
        nextButton.setFrameSize(PasscodeLockView.buttonSize)
        nextButton.scaleOnClick = true
        nextButton.addSubview(submitIndicator)
        nextButton.setAccessibilityLabel(strings().voiceOverCommonUnlock)

        nameView.userInteractionEnabled = false
        nameView.isSelectable = false

//        addSubview(nameView)
        addSubview(inputGlass)
        addSubview(inputContainer)
        addSubview(logoutTextView)
        addSubview(touchIdContainer)
        addSubview(recoveryTextView)
        addSubview(recoveryButton)
        recoveryTextView.userInteractionEnabled = false
        recoveryTextView.isSelectable = false
        recoveryTextView.disableBackgroundDrawing = true
        recoveryTextView.isHidden = true
        recoveryButton.isHidden = true
        recoveryButton.scaleOnClick = true
        recoveryButton.autohighlight = false
        recoveryButton.set(handler: { [weak self] _ in
            self?.recoveryRetry?()
        }, for: .SingleClick)
        input.isBordered = false
        input.usesSingleLineMode = true
        input.isBezeled = false
        input.focusRingType = .none
        input.delegate = self
        input.drawsBackground = false
        
        nameView.disableBackgroundDrawing = true
        logoutTextView.disableBackgroundDrawing = true

            
        inputContainer.backgroundColor = .clear
        inputContainer.layer?.masksToBounds = false
        inputContainer.addSubview(input)
        inputContainer.addSubview(nextButton)
        
        let attr = NSMutableAttributedString()
        _ = attr.append(string: strings().passcodeEnterPasscodePlaceholder, color: theme.colors.grayText, font: .medium(17))
        //attr.setAlignment(.center, range: attr.range)
        input.placeholderAttributedString = attr
        input.setAccessibilityLabel(strings().passcodeEnterPasscodePlaceholder)
        input.cell?.usesSingleLineMode = true
        input.cell?.wraps = false
        input.cell?.isScrollable = true
        input.font = .normal(.title)
        input.textView?.insertionPointColor = theme.colors.grayText
        
        input.sizeToFit()
        
       

        input.target = self
        input.action = #selector(checkPasscode)
        
        nextButton.set(handler: { [weak self] _ in
            self?.checkPasscode()
        }, for: .SingleClick)
        
        touchIdContainer.button.set(handler: { [weak self] _ in
            self?.useTouchIdImpl()
        }, for: .SingleClick)
        
        updateLocalizationAndTheme(theme: theme)
        layout()
    }
    
    public var secondaryColor: NSColor {
        switch theme.controllerBackgroundMode {
        case .gradient:
            return theme.chatServiceItemTextColor
        case .background:
            return theme.chatServiceItemTextColor
        default:
            if theme.chatBackground == theme.chatServiceItemColor {
                return theme.colors.text
            }
        }
        return theme.chatServiceItemTextColor
    }
    
    public override func updateLocalizationAndTheme(theme: PresentationTheme) {
        super.updateLocalizationAndTheme(theme: theme)
        let theme = theme as! TelegramPresentationTheme
        backgroundColor = theme.colors.background
        input.backgroundColor = .clear
        input.textView?.insertionPointColor = theme.colors.text
        input.textColor = theme.colors.text
        input.updateSelectionStyle(theme: theme)
        inputContainer.background = .clear
        submitIndicator.update(color: theme.colors.accentIcon, arrow: theme.icons.passcodeLogin, arrowSize: theme.icons.passcodeLogin.backingSize)
        backgroundView.backgroundMode = theme.controllerBackgroundMode


        let placeholder = NSMutableAttributedString()
        _ = placeholder.append(string: strings().passcodeEnterPasscodePlaceholder, color: theme.colors.grayText, font: .normal(.title))
        input.placeholderAttributedString = placeholder
        
        if #available(macOS 10.14, *) {
            visualEffect.material = .underWindowBackground
        } else {
            visualEffect.material = theme.colors.isDark ? .ultraDark : .light
        }
        
        let logoutAttr = parseMarkdownIntoAttributedString(strings().passcodeLostDescription, attributes: MarkdownAttributes(body: MarkdownAttributeSet(font: .normal(.text), textColor: theme.chatServiceItemTextColor), bold: MarkdownAttributeSet(font: .bold(.text), textColor: theme.chatServiceItemTextColor), link: MarkdownAttributeSet(font: .bold(.text), textColor: secondaryColor == theme.chatServiceItemTextColor ? theme.chatServiceItemTextColor : theme.colors.link), linkAttribute: { contents in
            return (NSAttributedString.Key.link.rawValue, LinkHooks.shared.callbackLink(contents,  {_ in}))
        }))
        
        logoutTextView.isSelectable = false
        
        let logoutLayout = TextViewLayout(logoutAttr, alignment: .center)
        
        logoutLayout.interactions = TextViewInteractions(processURL:{ [weak self] _ in
            self?.logoutImpl()
        })
        logoutLayout.measure(width: frame.width - 40)
        if theme.bubbled {
            logoutLayout.generateAutoBlock(backgroundColor: theme.chatServiceItemColor)
        }
        logoutTextView.set(layout: logoutLayout)
        
        let layout = TextViewLayout(.initialize(string: strings().passlockEnterYourPasscode, color: theme.chatServiceItemTextColor, font: .medium(17)), alignment: .center)
        
        layout.measure(width: frame.width - 40)
        if theme.bubbled {
            layout.generateAutoBlock(backgroundColor: theme.chatServiceItemColor)
        }
        nameView.update(layout)

        recoveryButton.set(font: .medium(.title), for: .Normal)
        recoveryButton.set(color: theme.colors.underSelectedColor, for: .Normal)
        recoveryButton.set(background: theme.colors.accent, for: .Normal)
        recoveryButton.layer?.cornerRadius = 18
        updateRecoveryLayout()
    }

    public var isShowingRecovery: Bool {
        return recoveryText != nil
    }

    public func showRecovery(text: String, retryTitle: String?, retry: (() -> Void)?, actions: [(title: String, action: () -> Void)] = []) {
        setVerifying(false, animated: false)
        recoveryText = text
        recoveryRetry = retry
        if let retryTitle {
            recoveryButton.set(text: retryTitle, for: .Normal)
        }
        setRecoveryActions(actions)
        recoveryTextView.isHidden = false
        recoveryButton.isHidden = retryTitle == nil || retry == nil
        inputGlass.isHidden = true
        inputContainer.isHidden = true
        touchIdContainer.isHidden = true
        updateRecoveryLayout()
        needsLayout = true
    }

    public func hideRecovery() {
        guard recoveryText != nil else {
            return
        }
        recoveryText = nil
        recoveryRetry = nil
        setRecoveryActions([])
        recoveryTextView.isHidden = true
        recoveryButton.isHidden = true
        inputGlass.isHidden = false
        inputContainer.isHidden = false
        touchIdContainer.isHidden = !hasTouchId
        input.stringValue = ""
        needsLayout = true
    }

    private func setRecoveryActions(_ actions: [(title: String, action: () -> Void)]) {
        recoveryActionButtons.forEach { $0.removeFromSuperview() }
        recoveryActionButtons = actions.map { item in
            let button = TextButton()
            button.autohighlight = false
            button.scaleOnClick = true
            button.set(font: .normal(.text), for: .Normal)
            button.set(color: secondaryColor == theme.chatServiceItemTextColor ? theme.chatServiceItemTextColor : theme.colors.link, for: .Normal)
            button.set(text: item.title, for: .Normal)
            button.set(handler: { _ in
                item.action()
            }, for: .SingleClick)
            addSubview(button)
            return button
        }
    }

    private func updateRecoveryLayout() {
        guard let recoveryText else {
            return
        }
        let layout = TextViewLayout(.initialize(string: recoveryText, color: theme.chatServiceItemTextColor, font: .normal(.text)), alignment: .center)
        layout.measure(width: min(frame.width - 40, 360))
        if theme.bubbled {
            layout.generateAutoBlock(backgroundColor: theme.chatServiceItemColor)
        }
        recoveryTextView.update(layout)
    }
    
    public override func mouseMoved(with event: NSEvent) {
        
    }
    
    public func controlTextDidChange(_ obj: Notification) {
        change(state: fieldState, animated: true)
        backgroundView.doAction()
    }
    

    
    public func controlTextDidBeginEditing(_ obj: Notification) {
        change(state: .Focus, animated: true)
        input.textView?.insertionPointColor = theme.colors.text
    }

    public func controlTextDidEndEditing(_ obj: Notification) {
        window?.makeFirstResponder(input)
        input.textView?.insertionPointColor = theme.colors.text
    }
    
    private func change(state: SearchFieldState, animated: Bool) {
        self.fieldState = state
        switch state {
        case .Focus:
            let width = nextButton.frame.minX - PasscodeLockView.textToButtonGap - PasscodeLockView.textInset
            input._change(size: NSMakeSize(width, input.frame.height), animated: animated)
            input._change(pos: NSMakePoint(PasscodeLockView.textInset, input.frame.minY), animated: animated)
            nextButton.change(opacity: 1, animated: animated)
        case .None:
            input.sizeToFit()
            let f = inputContainer.focus(input.frame.size)
            input._change(pos: NSMakePoint(f.minX, input.frame.minY), animated: animated)
            nextButton.change(opacity: 0, animated: animated)
        }
    }
    
    @objc public func checkPasscode() {
        guard !isVerifying else {
            return
        }
        value.set(input.stringValue)
    }

    public var isVerifying: Bool {
        return submitIndicator.isVerifying
    }

    public func setVerifying(_ verifying: Bool, animated: Bool) {
        submitIndicator.setVerifying(verifying, animated: animated)
        updateSubmitButton()
    }

    public func rejectPasscode() {
        submitIndicator.reject(after: PasscodeLockView.failedAttemptHold) { [weak self] in
            guard let self else {
                return
            }
            self.updateSubmitButton()
            self.input.shake()
        }
    }

    private func updateSubmitButton() {
        nextButton.userInteractionEnabled = !isVerifying
        nextButton.isEnabled = !isVerifying
        nextButton.setAccessibilityLabel(isVerifying ? strings().passcodeLockControllerCheckingPasscode : strings().voiceOverCommonUnlock)
    }
    
    public func update(hasTouchId: Bool) {
        self.hasTouchId = hasTouchId
        
        if hasTouchId {
            showTouchIdUI()
        } else {
            hideTouchIdUI()
        }
        
        input.stringValue = ""
       
        
        needsLayout = true

    }
    public func updateAndSetValue() {
        guard !isVerifying else {
            return
        }
        self.value.set(self.input.stringValue)
        self.backgroundView.doAction()
    }
    
    private func showTouchIdUI() {
        touchIdContainer.isHidden = recoveryText != nil
    }
    
    private func hideTouchIdUI() {
        touchIdContainer.isHidden = true
    }
    

    public override func layout() {
        super.layout()
        
        backgroundView.frame = bounds
        backgroundView.updateLayout(size: frame.size, transition: .immediate)
        
        visualEffect.frame = bounds

        inputContainer.setFrameSize(PasscodeLockView.inputSize)
        inputContainer.center()

        inputGlass.cornerRadius = inputContainer.frame.height / 2
        inputGlass.frame = inputContainer.frame

        nextButton.setFrameSize(PasscodeLockView.buttonSize)
        submitIndicator.frame = nextButton.bounds
        nextButton.centerY(x: inputContainer.frame.width - nextButton.frame.width - PasscodeLockView.buttonInset)

        input.sizeToFit()
        input.setFrameSize(NSMakeSize(nextButton.frame.minX - PasscodeLockView.textToButtonGap - PasscodeLockView.textInset, input.frame.height))
        input.centerY(x: PasscodeLockView.textInset)

        logoutTextView.resize(frame.width - 40, blockColor: theme.chatServiceItemColor)
        nameView.resize(frame.width - 40, blockColor: theme.chatServiceItemColor)

        touchIdContainer.centerX(y: inputContainer.frame.maxY + 10)

        nameView.centerX(y: inputContainer.frame.minY - nameView.frame.height - 10)
        logoutTextView.centerX(y: frame.height - logoutTextView.frame.height - 10)

        if recoveryText != nil {
            updateRecoveryLayout()
            _ = recoveryButton.sizeToFit(NSMakeSize(16, 0), NSMakeSize(0, 36), thatFit: true)
            let buttonHeight = recoveryButton.isHidden ? 0 : recoveryButton.frame.height + 16
            let actionsHeight: CGFloat = recoveryActionButtons.isEmpty ? 0 : CGFloat(recoveryActionButtons.count) * 32 + 12
            let top = floor((frame.height - recoveryTextView.frame.height - buttonHeight - actionsHeight) / 2)
            recoveryTextView.centerX(y: top)
            recoveryButton.centerX(y: recoveryTextView.frame.maxY + 16)
            var y = (recoveryButton.isHidden ? recoveryTextView.frame.maxY : recoveryButton.frame.maxY) + 12
            for button in recoveryActionButtons {
                _ = button.sizeToFit(NSMakeSize(8, 0), NSMakeSize(0, 28), thatFit: true)
                button.centerX(y: y)
                y = button.frame.maxY + 4
            }
        }
        
        
        change(state: fieldState, animated: false)
    }
    
    public required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}

public class PasscodeLockController: ModalViewController {
    public let accountManager: AccountManager<TelegramAccountManagerTypes>
    private let useTouchId: Bool
    private let appearanceDisposable = MetaDisposable()
    private let disposable:MetaDisposable = MetaDisposable()
    private let valueDisposable = MetaDisposable()
    private let logoutDisposable = MetaDisposable()
    private let legacyCheckDisposable = MetaDisposable()
    private let deviceKeyCheckDisposable = MetaDisposable()
    private let deviceKeyRecovery = DeviceKeyRecovery(log: { Logger.shared.log("DeviceKeyRecovery", $0) })
    private var passcodeCheckGeneration: UInt64 = 0
    private let passcodeVerificationQueue = Queue(name: "PasscodeLockController.verification", qos: .userInitiated)
    private let _doneValue:Promise<Bool> = Promise(false)
    private let laContext = LAContext()
    public var doneValue:Signal<Bool, NoError> {
        return _doneValue.get()
    }
    
    public override func updateLocalizationAndTheme(theme: PresentationTheme) {
        super.updateLocalizationAndTheme(theme: theme)
    }
    private let updateCurrectController: ()->Void
    private let logoutImpl:() -> Signal<Bool, NoError>
    public init(_ accountManager: AccountManager<TelegramAccountManagerTypes>, useTouchId: Bool, logoutImpl:@escaping()->Signal<Bool, NoError> = { .single(true) }, updateCurrectController: @escaping()->Void) {
        self.accountManager = accountManager
        self.logoutImpl = logoutImpl
        self.useTouchId = useTouchId
        self.updateCurrectController = updateCurrectController
        super.init(frame: NSMakeRect(0, 0, 350, 350))
        self.bar = .init(height: 0)
    }
    
    public override var isVisualEffectBackground: Bool {
        return false
    }
    
    public override var isFullScreen: Bool {
        return true
    }
    
    
    
    public override var background: NSColor {
        return self.containerBackground
    }
    
    private var genericView:PasscodeLockView {
        return self.view as! PasscodeLockView
    }
    
    private func checkDeviceKey(retrying: Bool = false, _ completion: @escaping (AppEncryptionStatus) -> Void) {
        passcodeCheckGeneration &+= 1
        let generation = passcodeCheckGeneration
        let rootPath = accountManager.basePath.nsstring.deletingLastPathComponent
        let operation = deviceKeyRecovery.loggingOutcome {
            let encryption = AppEncryptionParameters(path: rootPath)
            if retrying { encryption.retryAccess() }
            return encryption.status()
        }
        let check = Signal<AppEncryptionStatus, NoError> { subscriber in
            subscriber.putNext(operation())
            subscriber.putCompletion()
            return EmptyDisposable
        } |> runOn(passcodeVerificationQueue) |> deliverOnMainQueue
        deviceKeyCheckDisposable.set(check.start(next: { [weak self] status in
            self?.applyDeviceKeyStatus(status, generation: generation, completion)
        }))
    }

    private func applyDeviceKeyStatus(_ status: AppEncryptionStatus, generation: UInt64, _ completion: @escaping (AppEncryptionStatus) -> Void) {
        guard passcodeCheckGeneration == generation else { return }
        if self.deviceKeyRecovery.handle(status, retry: { [weak self] in
            guard let self, self.passcodeCheckGeneration == generation else { return }
            self.checkDeviceKey(retrying: true, completion)
        }, waiting: { [weak self] in
            self?.genericView.showRecovery(text: strings().deviceKeyRecoveryWaiting + "\n\n" + strings().deviceKeyRecoveryAutomaticContinuation, retryTitle: strings().passcodeLockControllerTryAgain, retry: { [weak self] in
                self?.deviceKeyRecovery.retryNow()
            })
        }) {
            if !self.deviceKeyRecovery.isWaiting {
                self.genericView.hideRecovery()
                self.genericView.setVerifying(true, animated: false)
            }
            return
        }
        switch status {
        case .deviceKeyUnavailable:
            break
        case .deviceKeyMissing:
            self.genericView.showRecovery(text: strings().passcodeLockControllerKeyMissing, retryTitle: nil, retry: nil)
        case .deviceKeyMismatch:
            self.genericView.showRecovery(text: strings().passcodeLockControllerKeyMismatch, retryTitle: nil, retry: nil)
        case .deviceKeyDamaged:
            self.genericView.showRecovery(text: strings().passcodeLockControllerKeyDamaged, retryTitle: nil, retry: nil)
        case .damaged:
            self.genericView.showRecovery(text: strings().passcodeLockControllerEncryptionKeyDamaged, retryTitle: strings().passcodeLockControllerTryAgain, retry: { [weak self] in
                guard let self, self.passcodeCheckGeneration == generation else { return }
                self.checkDeviceKey(retrying: true, completion)
            })
        default:
            self.genericView.hideRecovery()
            self.genericView.setVerifying(true, animated: true)
            if let window = self.window, let responder = self.firstResponder() {
                window.makeFirstResponder(responder)
            }
            completion(status)
        }
    }

    private func submitPasscode(_ passcode: String) {
        guard !genericView.isShowingRecovery, !deviceKeyRecovery.isActive else {
            return
        }
        genericView.setVerifying(true, animated: true)
        checkDeviceKey { [weak self] _ in
            self?.checkNextValue(passcode)
        }
    }

    private func completePasscodeUnlock(_ passcode: String, encryption: AppEncryptionParameters) {
        deviceKeyRecovery.cancel()
        passcodeCheckGeneration &+= 1
        legacyCheckDisposable.set(nil)
        PasscodeCredentialHooks.shared.passcodeUnlocked(passcode, encryption)
        self._doneValue.set(.single(true))
        self.close()
    }

    private func checkNextValue(_ passcode: String) {
        passcodeCheckGeneration &+= 1
        let generation = passcodeCheckGeneration
        legacyCheckDisposable.set(nil)
        guard passcode != AppEncryptionParameters.defaultKey() else {
            self.genericView.rejectPasscode()
            return
        }
        let accountManager = self.accountManager
        let rootPath = accountManager.basePath.nsstring.deletingLastPathComponent
        let verification = Signal<(AppEncryptionParameters, Bool), NoError> { subscriber in
            let appEncryption = AppEncryptionParameters(path: rootPath)
            appEncryption.applyPasscode(passcode)
            subscriber.putNext((appEncryption, appEncryption.hasPasscode() && appEncryption.decrypt() != nil))
            subscriber.putCompletion()
            return EmptyDisposable
        } |> runOn(passcodeVerificationQueue)
        let check = verification |> mapToSignal { appEncryption, verified -> Signal<(AppEncryptionParameters, PostboxAccessChallengeData?), NoError> in
            if verified {
                return .single((appEncryption, nil))
            }
            return accountManager.transaction { $0.getAccessChallengeData() } |> take(1) |> map { (appEncryption, $0) }
        } |> deliverOn(passcodeVerificationQueue) |> map { appEncryption, challenge in
            let legacyResult = challenge.map { unlockLegacyPasscode(passcode, challenge: $0, encryption: appEncryption) }
            let status: AppEncryptionStatus?
            if case .rejected? = legacyResult {
                status = appEncryption.status()
            } else {
                status = nil
            }
            return (appEncryption, challenge, legacyResult, status)
        } |> deliverOnMainQueue
        legacyCheckDisposable.set(check.start(next: { [weak self] appEncryption, challenge, legacyResult, status in
            guard let self, self.passcodeCheckGeneration == generation else { return }
            if let status {
                switch status {
                case .deviceKeyUnavailable, .deviceKeyMissing, .deviceKeyMismatch, .deviceKeyDamaged, .damaged:
                    self.applyDeviceKeyStatus(status, generation: generation) { [weak self] _ in
                        self?.checkNextValue(passcode)
                    }
                    return
                default:
                    break
                }
            }
            guard let challenge, let legacyResult else {
                self.completePasscodeUnlock(passcode, encryption: appEncryption)
                return
            }
            switch legacyResult {
            case .rejected:
                self.genericView.rejectPasscode()
            case let .accepted(migrated):
                if migrated {
                    _ = self.accountManager.transaction { transaction in
                        if transaction.getAccessChallengeData() == challenge {
                            transaction.setAccessChallengeData(.plaintextPassword(value: ""))
                        }
                    }.startStandalone()
                }
                self.completePasscodeUnlock(passcode, encryption: appEncryption)
            }
        }))
    }

    private var touchIdCalled = false
    
    public override func windowDidBecomeKey() {
        super.windowDidBecomeKey()

        if NSApp.isActive, useTouchId, !touchIdCalled {
            callTouchId()
            touchIdCalled = true
        }
    }
    
    public override func windowDidResignKey() {
        super.windowDidResignKey()
        if !NSApp.isActive, useTouchId {
        }
    }
    
    public func callTouchId(tryAnotherWay: Bool = false) {
        laContext.evaluatePolicy(tryAnotherWay ? .deviceOwnerAuthentication : .applicationPolicy, localizedReason: strings().passcodeUnlockTouchIdReason) { [weak self] (success, evaluateError) in
            if (success) {
                Queue.mainQueue().async {
                    self?.deviceKeyRecovery.cancel()
                    self?.passcodeCheckGeneration &+= 1
                    self?.legacyCheckDisposable.set(nil)
                    self?._doneValue.set(.single(true))
                    self?.close()
                }
            } else if evaluateError != nil, !tryAnotherWay {
                self?.callTouchId(tryAnotherWay: true)
            }
        }
    }
    
    public override var cornerRadius: CGFloat {
        return 0
    }
    
    
    public override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        deviceKeyRecovery.cancel()
        deviceKeyCheckDisposable.set(nil)
        passcodeCheckGeneration &+= 1
        legacyCheckDisposable.set(nil)
        self.updateCurrectController()
    }
    
    
    public override func viewDidLoad() {
        super.viewDidLoad()
        
        appearanceDisposable.set(appearanceSignal.start(next: { [weak self] appearance in
            self?.updateLocalizationAndTheme(theme: appearance.presentation)
        }))
        
        genericView.logoutImpl = { [weak self] in
            guard let window = self?.window else { return }
            
            verifyAlert(for: window, information: strings().passcodeLockControllerEraseConfirmation, ok: strings().passcodeLockControllerLogOutAndErase, isDestructive: true, successHandler: { [weak self] _ in
                guard let `self` = self else { return }
                self.deviceKeyRecovery.cancel()
                self.deviceKeyCheckDisposable.set(nil)
                self.passcodeCheckGeneration &+= 1
                self.legacyCheckDisposable.set(nil)
                self.genericView.setVerifying(false, animated: false)
                _ = showModalProgress(signal: self.logoutImpl(), for: window).start(next: { [weak self] loggedOut in
                    if loggedOut {
                        delay(0.2, closure: { [weak self] in
                            self?.close()
                        })
                    } else if let window = self?.window {
                        alert(for: window, info: strings().passcodeLockControllerEraseFailed)
                    }
                })
            })
           
        }
        
        genericView.useTouchIdImpl = { [weak self] in
            self?.callTouchId()
        }
                
        valueDisposable.set((genericView.value.get() |> deliverOnMainQueue).start(next: { [weak self] value in
            self?.submitPasscode(value)
        }))
        
        genericView.update(hasTouchId: useTouchId)
        readyOnce()
        
        
    }
    
    public override var closable: Bool {
        return false
    }

    
    public override func escapeKeyAction() -> KeyHandlerResult {
        return .invoked
    }
    
    public override func returnKeyAction() -> KeyHandlerResult {
        self.genericView.updateAndSetValue()
        return .invoked
    }
    
    public override func firstResponder() -> NSResponder? {
        if !(window?.firstResponder is NSText) {
            return genericView.input
        }
        let editor = self.window?.fieldEditor(true, for: genericView.input)
        if window?.firstResponder != editor {
            return genericView.input
        }
        return editor
        
    }
    
    public override var containerBackground: NSColor {
        return theme.colors.background.withAlphaComponent(1.0)
    }
    public override var handleEvents: Bool {
        return true
    }
    
    public override var handleAllEvents: Bool {
        return true
    }
    
    
    public override var responderPriority: HandlerPriority {
        return .supreme
    }
    
    public override var shouldCloseAllTheSameModals: Bool {
        return false
    }
    
    deinit {
        deviceKeyRecovery.cancel()
        disposable.dispose()
        logoutDisposable.dispose()
        legacyCheckDisposable.dispose()
        deviceKeyCheckDisposable.dispose()
        valueDisposable.dispose()
        appearanceDisposable.dispose()
        self.window?.removeAllHandlers(for: self)
    }
    
    public override func viewClass() -> AnyClass {
        return PasscodeLockView.self
    }
    
}

