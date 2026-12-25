import Foundation
import TelegramCore
import Postbox
import SwiftSignalKit
import BuildConfig
import InputDataUI
import LoomUI
import TelegramTheme
import PlatformServices

public final class PasscodeLock: PasscodeLockSession {
    let lockModel = ColdStartLockModel()
    weak var screen: LoomScreenController?
    var closeImpl: () -> Void = {}
    var touchIdCalled = false
    let accountManager: AccountManager<TelegramAccountManagerTypes>
    private let useTouchId: Bool
    private let legacyCheckDisposable = MetaDisposable(), deviceKeyCheckDisposable = MetaDisposable()
    private let deviceKeyRecovery = DeviceKeyRecovery(log: { Logger.shared.log("DeviceKeyRecovery", $0) })
    private var passcodeCheckGeneration: UInt64 = 0
    private let passcodeVerificationQueue = Queue(name: "PasscodeLockController.verification", qos: .userInitiated)
    private var verification: PlatformObservation?
    private let logoutImpl: () -> Signal<Bool, NoError>
    private var started = false
    private var keyObserver: NSObjectProtocol?
    public init(_ accountManager: AccountManager<TelegramAccountManagerTypes>, useTouchId: Bool, logoutImpl:@escaping()->Signal<Bool, NoError>) {
        (self.accountManager, self.useTouchId, self.logoutImpl) = (accountManager, useTouchId && Platform.current.userVerification.isAvailable, logoutImpl)
        lockModel.isTouchIdVisible = self.useTouchId
    }
    private func unlock() { lockModel.unlock() }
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
        deviceKeyCheckDisposable.set(check.start(next: { [weak self] status in self?.applyDeviceKeyStatus(status, generation: generation, completion) }))
    }

    private func applyDeviceKeyStatus(_ status: AppEncryptionStatus, generation: UInt64, _ completion: @escaping (AppEncryptionStatus) -> Void) {
        guard passcodeCheckGeneration == generation else { return }
        if self.deviceKeyRecovery.handle(status, retry: { [weak self] in
            guard let self, self.passcodeCheckGeneration == generation else { return }
            self.checkDeviceKey(retrying: true, completion)
        }, waiting: { [weak self] in self?.lockModel.showRecovery(.waiting, retry: { [weak self] in self?.deviceKeyRecovery.retryNow() }) }) {
            if !self.deviceKeyRecovery.isWaiting {
                self.lockModel.hideRecovery()
                self.lockModel.setVerifying(true)
            }
            return
        }
        switch status {
        case .deviceKeyUnavailable: break
        case .deviceKeyMissing: self.lockModel.showRecovery(.deviceKeyMissing)
        case .deviceKeyMismatch: self.lockModel.showRecovery(.deviceKeyMismatch)
        case .deviceKeyDamaged: self.lockModel.showRecovery(.deviceKeyDamaged)
        case .damaged:
            self.lockModel.showRecovery(.damaged, retry: { [weak self] in
                guard let self, self.passcodeCheckGeneration == generation else { return }
                self.checkDeviceKey(retrying: true, completion)
            })
        default:
            self.lockModel.hideRecovery()
            self.lockModel.setVerifying(true)
            self.lockModel.focusInput()
            completion(status)
        }
    }
    private func submitPasscode(_ passcode: String) {
        guard !lockModel.isShowingRecovery, !deviceKeyRecovery.isActive else { return }
        lockModel.setVerifying(true)
        checkDeviceKey { [weak self] _ in self?.checkNextValue(passcode) }
    }
    private func completePasscodeUnlock(_ passcode: String, encryption: AppEncryptionParameters) {
        deviceKeyRecovery.cancel()
        passcodeCheckGeneration &+= 1
        legacyCheckDisposable.set(nil)
        PasscodeCredentialHooks.shared.passcodeUnlocked(passcode, encryption)
        self.unlock()
    }

    private func checkNextValue(_ passcode: String) {
        passcodeCheckGeneration &+= 1
        let generation = passcodeCheckGeneration
        legacyCheckDisposable.set(nil)
        guard passcode != AppEncryptionParameters.defaultKey() else { return self.lockModel.rejectPasscode() }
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
            if verified { return .single((appEncryption, nil)) }
            return accountManager.transaction { $0.getAccessChallengeData() } |> take(1) |> map { (appEncryption, $0) }
        } |> deliverOn(passcodeVerificationQueue) |> map { appEncryption, challenge in
            let legacyResult = challenge.map { unlockLegacyPasscode(passcode, challenge: $0, encryption: appEncryption) }
            let status: AppEncryptionStatus? = if case .rejected? = legacyResult { appEncryption.status() } else { nil }
            return (appEncryption, challenge, legacyResult, status)
        } |> deliverOnMainQueue
        legacyCheckDisposable.set(check.start(next: { [weak self] appEncryption, challenge, legacyResult, status in
            guard let self, self.passcodeCheckGeneration == generation else { return }
            if let status {
                switch status {
                case .deviceKeyUnavailable, .deviceKeyMissing, .deviceKeyMismatch, .deviceKeyDamaged, .damaged:
                    self.applyDeviceKeyStatus(status, generation: generation) { [weak self] _ in self?.checkNextValue(passcode) }
                    return
                default: break
                }
            }
            guard let challenge, let legacyResult else { return self.completePasscodeUnlock(passcode, encryption: appEncryption) }
            switch legacyResult {
            case .rejected: self.lockModel.rejectPasscode()
            case let .accepted(migrated):
                if migrated {
                    _ = self.accountManager.transaction { transaction in
                        if transaction.getAccessChallengeData() == challenge { transaction.setAccessChallengeData(.plaintextPassword(value: "")) }
                    }.startStandalone()
                }
                self.completePasscodeUnlock(passcode, encryption: appEncryption)
            }
        }))
    }
    func callTouchId(tryAnotherWay: Bool = false) {
        verification = Platform.current.userVerification.verify(tryAnotherWay ? .deviceOwner : .biometrics, reason: L.passcode.unlockTouchIdReason) { [weak self] result in
            guard let self else { return }
            guard case .success = result else {
                if !tryAnotherWay { self.callTouchId(tryAnotherWay: true) } else { self.lockModel.isTouchIdVisible = Platform.current.userVerification.isAvailable }
                return
            }
            self.deviceKeyRecovery.cancel()
            self.passcodeCheckGeneration &+= 1
            self.legacyCheckDisposable.set(nil)
            self.unlock()
        }
    }

    func windowDidBecomeKey() {
        if Platform.current.application.isActive, useTouchId, !touchIdCalled {
            callTouchId()
            touchIdCalled = true
        }
    }
    private func stopTouchIdObserver() {
        if let keyObserver { NotificationCenter.default.removeObserver(keyObserver) }
        keyObserver = nil
    }
    func disappear() {
        deviceKeyRecovery.cancel()
        deviceKeyCheckDisposable.set(nil)
        passcodeCheckGeneration &+= 1
        legacyCheckDisposable.set(nil)
        stopTouchIdObserver()
    }

    func start() {
        guard !started else { return }
        started = true
        keyObserver = NotificationCenter.default.addObserver(forName: Platform.current.application.notification(.windowDidBecomeKey), object: nil, queue: .main, using: { [weak self] notification in
            guard let self, let window = self.screen?.window, notification.object as? PlatformWindow === window else { return }
            self.windowDidBecomeKey()
        })
        lockModel.logoutImpl = { [weak self] in
            guard let window = self?.screen?.window else { return }
            LoomAppUI.ask(L.passcode.lockControllerEraseConfirmation, ok: L.passcode.lockControllerLogOutAndErase, destructive: true, for: window) { [weak self] answer in
                guard answer.ok, let self else { return }
                self.deviceKeyRecovery.cancel()
                self.deviceKeyCheckDisposable.set(nil)
                self.passcodeCheckGeneration &+= 1
                self.legacyCheckDisposable.set(nil)
                self.lockModel.setVerifying(false)
                self.lockModel.setVerifying(true)
                _ = (self.logoutImpl() |> deliverOnMainQueue).start(next: { [weak self] loggedOut in
                    if loggedOut { delay(0.2, closure: { [weak self] in self?.closeImpl() }) } else if let self, let window = self.screen?.window {
                        self.lockModel.setVerifying(false)
                        LoomAppUI.info(L.passcode.lockControllerEraseFailed, for: window)
                    }
                })
            }
        }

        lockModel.touchIdImpl = { [weak self] in self?.callTouchId() }
        lockModel.onValue = { [weak self] value in self?.submitPasscode(value) }
    }
    deinit {
        deviceKeyRecovery.cancel()
        legacyCheckDisposable.dispose()
        deviceKeyCheckDisposable.dispose()
        stopTouchIdObserver()
    }
}
