import XCTest
@testable import PasscodeUI
import BuildConfig
import SwiftSignalKit

private extension String {
    var nsstring: NSString { self as NSString }
}

private final class ControllerMetadata {
    let basePath: String
    var challenge: PostboxAccessChallengeData
    private var pending: [() -> Void] = []

    init(root: URL, challenge: PostboxAccessChallengeData) {
        basePath = root.appendingPathComponent("accounts-metadata").path
        self.challenge = challenge
    }

    func getAccessChallengeData() -> PostboxAccessChallengeData { challenge }
    func setAccessChallengeData(_ value: PostboxAccessChallengeData) { challenge = value }
    func transaction<T>(_ body: @escaping (ControllerMetadata) -> T) -> Signal<T, NoError> {
        return Signal { subscriber in
            self.pending.append {
                subscriber.putNext(body(self))
                subscriber.putCompletion()
            }
            return EmptyDisposable
        }
    }

    func deliverPending() {
        let current = pending
        pending.removeAll()
        current.forEach { $0() }
    }
}

final class ControllerInput {
    var failures = 0
    func shake() { failures += 1 }
}

final class ControllerView {
    var isShowingRecovery = false
    var recoveryText: String?
    var isVerifying = false
    var retry: (() -> Void)?
    var actions: [(title: String, action: () -> Void)] = []
    var isLogoutVisible = true
    var showsPasscodeEntry: Bool { !isShowingRecovery }
    func setVerifying(_ value: Bool, animated: Bool) { isVerifying = value }
    func showRecovery(text: String, retryTitle: String?, retry: (() -> Void)?, actions: [(title: String, action: () -> Void)] = []) {
        recoveryText = text
        isShowingRecovery = true
        isVerifying = false
        self.retry = retryTitle == nil ? nil : retry
        self.actions = actions
    }
    func hideRecovery() { isShowingRecovery = false; retry = nil; actions = [] }
    func action(_ title: String) -> (() -> Void)? { actions.first(where: { $0.title == title })?.action }
    let input = ControllerInput()
    func rejectPasscode() { isVerifying = false; input.shake() }
}

final class ControllerWindow {
    var focused = false
    func makeFirstResponder(_ responder: ControllerInput?) { focused = responder != nil }
}

class ControllerBase {
    func viewWillDisappear(_ animated: Bool) {}
}

private final class ControllerFixture: ControllerBase {
    let accountManager: ControllerMetadata
    let genericView = ControllerView()
    let _doneValue = Promise<Bool>(false)
    let legacyCheckDisposable = MetaDisposable()
    let deviceKeyCheckDisposable = MetaDisposable()
    let clock = RecoveryClock()
    lazy var deviceKeyRecovery = DeviceKeyRecovery(now: { [clock] in clock.time }, schedule: clock.schedule)
    var passcodeCheckGeneration: UInt64 = 0
    let passcodeVerificationQueue = Queue(name: "ControllerFixture.verification")
    var completed = 0
    let updateCurrectController: () -> Void = {}

    init(accountManager: ControllerMetadata) { self.accountManager = accountManager }
    func close() { completed += 1 }
    func enter(_ passcode: String) { checkNextValue(passcode) }
    func submit(_ passcode: String) { submitPasscode(passcode) }
    var window: ControllerWindow? = ControllerWindow()
    func firstResponder() -> ControllerInput? { genericView.input }
    deinit { deviceKeyRecovery.cancel(); legacyCheckDisposable.dispose(); deviceKeyCheckDisposable.dispose() }

__PASSCODE_CHECK_METHODS__

__PASSCODE_DISAPPEAR_METHOD__
}

final class ActualPasscodeControllerTests: XCTestCase {
    private var directory: URL!
    private var originalKey: Data!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("passcode-controller-\(UUID().uuidString)")
        AppEncryptionParameters.setTransactionResolver { "" }
        IntegrationDeviceKeys.install()
        originalKey = try XCTUnwrap(AppEncryptionParameters(path: directory.path).decrypt()).key
        PasscodeCredentialHooks.install(PasscodeCredentialHooks())
    }

    override func tearDownWithError() throws {
        IntegrationDeviceKeys.uninstall()
        try? FileManager.default.removeItem(at: directory)
    }

    private func deliver(_ metadata: ControllerMetadata, _ controller: ControllerFixture) {
        for _ in 0 ..< 3 {
            controller.passcodeVerificationQueue.sync {}
            metadata.deliverPending()
            let drained = expectation(description: "main queue delivered")
            DispatchQueue.main.async { drained.fulfill() }
            wait(for: [drained], timeout: 5)
        }
    }

    func testDeviceKeyRetryResumesPendingPasscodeCheck() throws {
        XCTAssertTrue(AppEncryptionParameters(path: directory.path).change("1234"))
        IntegrationDeviceKeys.keychain.copyFailure = errSecInteractionNotAllowed
        let metadata = ControllerMetadata(root: directory, challenge: .plaintextPassword(value: ""))
        let controller = ControllerFixture(accountManager: metadata)
        controller.submit("1234")
        deliver(metadata, controller)
        XCTAssertFalse(controller.genericView.isShowingRecovery)
        controller.clock.advance(12)
        deliver(metadata, controller)
        XCTAssertTrue(controller.genericView.isShowingRecovery)
        IntegrationDeviceKeys.keychain.copyFailure = nil
        controller.genericView.retry?()
        deliver(metadata, controller)
        deliver(metadata, controller)
        XCTAssertFalse(controller.genericView.isShowingRecovery)
        XCTAssertEqual(controller.completed, 1)
    }

    func testRepeatedDeviceKeyFailuresKeepTheOriginalCheck() throws {
        XCTAssertTrue(AppEncryptionParameters(path: directory.path).change("1234"))
        IntegrationDeviceKeys.keychain.copyFailure = errSecInteractionNotAllowed
        let metadata = ControllerMetadata(root: directory, challenge: .plaintextPassword(value: ""))
        let controller = ControllerFixture(accountManager: metadata)
        controller.submit("0000")
        deliver(metadata, controller)
        controller.clock.advance(12)
        deliver(metadata, controller)
        controller.genericView.retry?()
        deliver(metadata, controller)
        XCTAssertTrue(controller.genericView.isShowingRecovery)
        IntegrationDeviceKeys.keychain.copyFailure = nil
        controller.genericView.retry?()
        deliver(metadata, controller)
        deliver(metadata, controller)
        XCTAssertEqual(controller.completed, 0)
        XCTAssertEqual(controller.genericView.input.failures, 1)
        XCTAssertFalse(controller.genericView.isVerifying)
    }

    func testDisappearingInvalidatesAVisibleDeviceKeyRetry() throws {
        XCTAssertTrue(AppEncryptionParameters(path: directory.path).change("1234"))
        IntegrationDeviceKeys.keychain.copyFailure = errSecInteractionNotAllowed
        let metadata = ControllerMetadata(root: directory, challenge: .plaintextPassword(value: ""))
        let controller = ControllerFixture(accountManager: metadata)
        controller.submit("1234")
        deliver(metadata, controller)
        controller.clock.advance(12)
        deliver(metadata, controller)
        let retry = controller.genericView.retry
        controller.viewWillDisappear(false)
        IntegrationDeviceKeys.keychain.copyFailure = nil
        retry?()
        deliver(metadata, controller)
        deliver(metadata, controller)
        XCTAssertEqual(controller.completed, 0)
    }

    func testUnavailableDuringPasscodeVerificationResumesThePendingCode() throws {
        XCTAssertTrue(AppEncryptionParameters(path: directory.path).change("1234"))
        let metadata = ControllerMetadata(root: directory, challenge: .plaintextPassword(value: ""))
        let controller = ControllerFixture(accountManager: metadata)
        IntegrationDeviceKeys.keychain.copyFailure = errSecInteractionNotAllowed
        controller.enter("1234")
        deliver(metadata, controller)
        XCTAssertTrue(controller.deviceKeyRecovery.isActive)
        XCTAssertEqual(controller.genericView.input.failures, 0)
        XCTAssertFalse(controller.genericView.isShowingRecovery)
        IntegrationDeviceKeys.keychain.copyFailure = nil
        controller.clock.advance(0.25)
        deliver(metadata, controller)
        deliver(metadata, controller)
        XCTAssertEqual(controller.completed, 1)
        XCTAssertEqual(controller.genericView.input.failures, 0)
    }

    func testQuietUnlockRecoversOnThirdAttemptWithoutAnotherSubmission() throws {
        XCTAssertTrue(AppEncryptionParameters(path: directory.path).change("1234"))
        let metadata = ControllerMetadata(root: directory, challenge: .plaintextPassword(value: ""))
        let controller = ControllerFixture(accountManager: metadata)
        IntegrationDeviceKeys.keychain.copyFailure = errSecInteractionNotAllowed
        controller.submit("1234")
        deliver(metadata, controller)
        controller.clock.advance(0.25)
        deliver(metadata, controller)
        XCTAssertFalse(controller.genericView.isShowingRecovery)
        XCTAssertEqual(controller.completed, 0)
        IntegrationDeviceKeys.keychain.copyFailure = nil
        controller.clock.advance(0.5)
        deliver(metadata, controller)
        deliver(metadata, controller)
        XCTAssertEqual(controller.completed, 1)
        XCTAssertFalse(controller.genericView.isShowingRecovery)
        XCTAssertEqual(controller.clock.pending, 0)
    }

    func testPublicDefaultKeyCannotBypassLegacyChallenge() {
        let metadata = ControllerMetadata(root: directory, challenge: .numericalPassword(value: "1234"))
        let controller = ControllerFixture(accountManager: metadata)
        controller.enter(AppEncryptionParameters.defaultKey())
        deliver(metadata, controller)
        XCTAssertEqual(controller.completed, 0)
        XCTAssertEqual(controller.genericView.input.failures, 1)
        XCTAssertEqual(metadata.challenge, .numericalPassword(value: "1234"))
        XCTAssertEqual(AppEncryptionParameters(path: directory.path).decrypt()?.key, originalKey)
    }

    func testNewAttemptCancelsEarlierLegacyResultAndCompletesOnlyOnce() {
        let metadata = ControllerMetadata(root: directory, challenge: .numericalPassword(value: "1234"))
        let controller = ControllerFixture(accountManager: metadata)
        controller.enter("0000")
        controller.enter("1234")
        deliver(metadata, controller)
        deliver(metadata, controller)
        XCTAssertEqual(controller.completed, 1)
        XCTAssertEqual(controller.genericView.input.failures, 0)
        XCTAssertEqual(metadata.challenge, .plaintextPassword(value: ""))
        let protected = AppEncryptionParameters(path: directory.path)
        protected.applyPasscode("1234")
        XCTAssertEqual(protected.decrypt()?.key, originalKey)
    }

    func testDisappearingCancelsLegacyUnlockBeforeItCanMigrateOrComplete() {
        let metadata = ControllerMetadata(root: directory, challenge: .plaintextPassword(value: "old password"))
        let controller = ControllerFixture(accountManager: metadata)
        controller.enter("old password")
        controller.viewWillDisappear(false)
        deliver(metadata, controller)
        XCTAssertEqual(controller.completed, 0)
        XCTAssertEqual(controller.genericView.input.failures, 0)
        XCTAssertEqual(metadata.challenge, .plaintextPassword(value: "old password"))
        let encryption = AppEncryptionParameters(path: directory.path)
        XCTAssertFalse(encryption.hasPasscode())
        XCTAssertEqual(encryption.decrypt()?.key, originalKey)
    }

    func testModernPasscodeIsVerifiedOffTheCallerAndHandsOverTheVerifiedEnvelope() throws {
        XCTAssertTrue(AppEncryptionParameters(path: directory.path).change("1234"))
        var handed: AppEncryptionParameters?
        var hooks = PasscodeCredentialHooks()
        hooks.passcodeUnlocked = { _, encryption in handed = encryption }
        PasscodeCredentialHooks.install(hooks)
        let metadata = ControllerMetadata(root: directory, challenge: .plaintextPassword(value: ""))
        let controller = ControllerFixture(accountManager: metadata)
        controller.enter("1234")
        XCTAssertEqual(controller.completed, 0)
        deliver(metadata, controller)
        XCTAssertEqual(controller.completed, 1)
        XCTAssertEqual(controller.genericView.input.failures, 0)
        let before = AppEncryptionParameters.keyDerivationCount()
        XCTAssertEqual(try XCTUnwrap(handed).decrypt()?.key, originalKey)
        XCTAssertEqual(AppEncryptionParameters.keyDerivationCount(), before)
        XCTAssertEqual(controller.clock.pending, 0)
    }

    func testWrongModernPasscodeShakesWithoutCompleting() throws {
        XCTAssertTrue(AppEncryptionParameters(path: directory.path).change("1234"))
        let metadata = ControllerMetadata(root: directory, challenge: .plaintextPassword(value: ""))
        let controller = ControllerFixture(accountManager: metadata)
        controller.enter("0000")
        deliver(metadata, controller)
        deliver(metadata, controller)
        XCTAssertEqual(controller.completed, 0)
        XCTAssertEqual(controller.genericView.input.failures, 1)
    }

    func testPublicDefaultKeyIsRejectedBeforeAnyVerification() throws {
        let metadata = ControllerMetadata(root: directory, challenge: .plaintextPassword(value: ""))
        let controller = ControllerFixture(accountManager: metadata)
        let before = AppEncryptionParameters.keyDerivationCount()
        controller.enter(AppEncryptionParameters.defaultKey())
        XCTAssertEqual(controller.genericView.input.failures, 1)
        deliver(metadata, controller)
        XCTAssertEqual(controller.completed, 0)
        XCTAssertEqual(AppEncryptionParameters.keyDerivationCount(), before)
        XCTAssertEqual(controller.clock.pending, 0)
    }
}
