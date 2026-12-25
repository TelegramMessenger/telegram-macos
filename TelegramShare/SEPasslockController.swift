import Cocoa
import LoomAppKit; import FoundationUtils
import LoomCore
import LoomUI
import LoomTelegram
import TelegramCore
import SwiftSignalKit
import BuildConfig

final class SEPasslockScreen {
    private static let bundle = Bundle(for: SEPasslockScreen.self)
    private static let document: Document = {
        do {
            guard let url = bundle.url(forResource: "share.extension.passcode", withExtension: "loomb") else {
                NSLog("ShareLoom: missing share.extension.passcode.loomb")
                return Document(state: [], exprs: [], nodes: [])
            }
            return try Document(data: Data(contentsOf: url), limits: .bundled)
        } catch {
            NSLog("ShareLoom: failed to load share.extension.passcode.loomb: %@", String(describing: error))
            return Document(state: [], exprs: [], nodes: [])
        }
    }()

    let view: LoomView
    let value = ValuePromise<String>(ignoreRepeated: false)
    var cancelImpl: () -> Void = {}
    var retryImpl: () -> Void = {}
    private(set) var isShowingRecovery = false
    private var leaving: SEPasslockScreen?
    private let secret = LoomSecretField()
    private let animation = ShareUploadAnimationControl()

    init() {
        let libraries = LoomLibraries([LoomTelegramLibraries.ui])
        libraries.implementAction("ui.shakeWhole") { args, call in
            (call.origin as? LoomView)?.shakeWhole(id: args.first?.text ?? "")
        }
        let animation = self.animation
        view = LoomView(
            document: Self.document,
            context: shareExtensionLoomContext(theme, libraries: libraries),
            initialState: ["smoothText": .bool(System.backingScale == 1)],
            frame: NSMakeRect(0, 0, 340, 310),
            media: { element, _ in
                element.style.image == "shareExtension:passcodeAnimation" ? animation : nil
            },
            trust: .app
        )
        view.autoresizingMask = [.width, .height]
        view.bindSecretField("share.passcode", secret)
        secret.onSubmit = { [weak self] passcode in
            self?.value.set(passcode)
        }
        view.onEmit = { [weak self] name, _ in
            switch name {
            case "unlock":
                self?.secret.submit()
            case "cancel":
                self?.cancelImpl()
            case "retry":
                self?.retryImpl()
            case "left":
                self?.view.removeFromSuperview()
                self?.leaving = nil
            default:
                break
            }
        }
        view.onWindowChange = { [weak view] change in
            let window: NSWindow?
            switch change {
            case let .attachment(attached):
                window = attached
            case let .backingProperties(changed):
                window = changed
            }
            view?.publish("smoothText", .bool((window?.backingScaleFactor ?? System.backingScale) == 1))
        }
        animation.play("duck_passcode", policy: .onceEnd, bundle: Self.bundle)
    }

    func showRecovery(_ reason: String) {
        isShowingRecovery = true
        view.publish("recovery", .string(reason))
    }

    func hideRecovery() {
        isShowingRecovery = false
        view.publish("recovery", .null)
        secret.clear()
    }

    func leave() {
        leaving = self
        view.handle("leave")
    }

    func shake() {
        _ = view.handle("rejected")
    }

    func focusInput() {
        _ = secret.focus()
    }
}

final class SEPasslockController {

    let screen = SEPasslockScreen()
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
        start()
    }

    var view: LoomView {
        return screen.view
    }

    private func showRecovery(_ reason: String) {
        showingOpening = false
        screen.showRecovery(reason)
    }

    private func hideRecovery() {
        showingOpening = false
        screen.hideRecovery()
    }

    private func showOpening() {
        guard !showingOpening else {
            return
        }
        showingOpening = true
        screen.showRecovery("opening")
    }

    private func apply(_ status: AppEncryptionStatus) {
        if deviceKeyRecovery.handle(status, retry: { [weak self] in
            guard let self else { return }
            self.verify(self.deviceKeyRecovery.loggingOutcome(of: self.retry), passcode: false)
        }, waiting: { [weak self] in
            self?.showRecovery("waiting")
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
                screen.focusInput()
            } else {
                showRecovery("notReady")
            }
        case .deviceKeyUnavailable:
            break
        case .databaseUnavailable:
            showRecovery("diskUnavailable")
        case .deviceKeyMissing, .deviceKeyMismatch, .deviceKeyDamaged, .damaged:
            showRecovery("dataUnavailable")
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
                self.screen.shake()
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

    private func start() {
        screen.cancelImpl = { [weak self] in
            self?.cancelVerification()
            self?.cancelImpl()
        }

        screen.retryImpl = { [weak self] in
            guard let self, !self.unlocked else {
                return
            }
            if self.deviceKeyRecovery.isActive {
                self.deviceKeyRecovery.retryNow()
            } else {
                self.verify(self.retry, passcode: false)
            }
        }

        valueDisposable.set((screen.value.get() |> deliverOnMainQueue).start(next: { [weak self] value in
            guard let `self` = self, !self.unlocked, !self.deviceKeyRecovery.isActive, !self.screen.isShowingRecovery else {
                return
            }
            let check = self.checkNextValue
            self.verify({ check(value) }, passcode: true)
        }))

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
    }

    deinit {
        deviceKeyRecovery.cancel()
        valueDisposable.dispose()
        verificationDisposable.dispose()
    }
}
