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

final class LockEvents {
    let model: ColdStartLockModel
    private(set) var rejections = 0, focuses = 0, unlocks = 0

    init(_ model: ColdStartLockModel) {
        self.model = model
        model.onEvent = { [weak self] event in
            switch event {
            case .rejected: self?.rejections += 1
            case .focus: self?.focuses += 1
            case .unlocked: self?.unlocks += 1
            case .cleared: break
            }
        }
    }
}

func makeLockModel(coldStart: Bool = false) -> ColdStartLockModel {
    ColdStartLockModel(coldStart: coldStart, clock: { 0 }, schedule: { _, action in action() })
}

private final class ControllerFixture {
    let accountManager: ControllerMetadata
    let lockModel = makeLockModel()
    lazy var events = LockEvents(lockModel)
    let legacyCheckDisposable = MetaDisposable()
    let deviceKeyCheckDisposable = MetaDisposable()
    let clock = RecoveryClock()
    lazy var deviceKeyRecovery = DeviceKeyRecovery(now: { [clock] in clock.time }, schedule: clock.schedule)
    var passcodeCheckGeneration: UInt64 = 0
    let passcodeVerificationQueue = Queue(name: "ControllerFixture.verification")
    var completed = 0, dismissQuestion: (() -> Void)?

    init(accountManager: ControllerMetadata) {
        self.accountManager = accountManager
        _ = events
    }
    func unlock() { completed += 1 }
    func stopTouchIdObserver() {}
    func enter(_ passcode: String) { checkNextValue(passcode) }
    func submit(_ passcode: String) { submitPasscode(passcode) }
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
        XCTAssertFalse(controller.lockModel.isShowingRecovery)
        controller.clock.advance(12)
        deliver(metadata, controller)
        XCTAssertTrue(controller.lockModel.isShowingRecovery)
        IntegrationDeviceKeys.keychain.copyFailure = nil
        controller.lockModel.runRetry()
        deliver(metadata, controller)
        deliver(metadata, controller)
        XCTAssertFalse(controller.lockModel.isShowingRecovery)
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
        controller.lockModel.runRetry()
        deliver(metadata, controller)
        XCTAssertTrue(controller.lockModel.isShowingRecovery)
        IntegrationDeviceKeys.keychain.copyFailure = nil
        controller.lockModel.runRetry()
        deliver(metadata, controller)
        deliver(metadata, controller)
        XCTAssertEqual(controller.completed, 0)
        XCTAssertEqual(controller.events.rejections, 1)
        XCTAssertFalse(controller.lockModel.isVerifying)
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
        let retry = controller.lockModel.retry
        controller.disappear()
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
        XCTAssertEqual(controller.events.rejections, 0)
        XCTAssertFalse(controller.lockModel.isShowingRecovery)
        IntegrationDeviceKeys.keychain.copyFailure = nil
        controller.clock.advance(0.25)
        deliver(metadata, controller)
        deliver(metadata, controller)
        XCTAssertEqual(controller.completed, 1)
        XCTAssertEqual(controller.events.rejections, 0)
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
        XCTAssertFalse(controller.lockModel.isShowingRecovery)
        XCTAssertEqual(controller.completed, 0)
        IntegrationDeviceKeys.keychain.copyFailure = nil
        controller.clock.advance(0.5)
        deliver(metadata, controller)
        deliver(metadata, controller)
        XCTAssertEqual(controller.completed, 1)
        XCTAssertFalse(controller.lockModel.isShowingRecovery)
        XCTAssertEqual(controller.clock.pending, 0)
    }

    func testPublicDefaultKeyCannotBypassLegacyChallenge() {
        let metadata = ControllerMetadata(root: directory, challenge: .numericalPassword(value: "1234"))
        let controller = ControllerFixture(accountManager: metadata)
        controller.enter(AppEncryptionParameters.defaultKey())
        deliver(metadata, controller)
        XCTAssertEqual(controller.completed, 0)
        XCTAssertEqual(controller.events.rejections, 1)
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
        XCTAssertEqual(controller.events.rejections, 0)
        XCTAssertEqual(metadata.challenge, .plaintextPassword(value: ""))
        let protected = AppEncryptionParameters(path: directory.path)
        protected.applyPasscode("1234")
        XCTAssertEqual(protected.decrypt()?.key, originalKey)
    }

    func testDisappearingCancelsLegacyUnlockBeforeItCanMigrateOrComplete() {
        let metadata = ControllerMetadata(root: directory, challenge: .plaintextPassword(value: "old password"))
        let controller = ControllerFixture(accountManager: metadata)
        controller.enter("old password")
        controller.disappear()
        deliver(metadata, controller)
        XCTAssertEqual(controller.completed, 0)
        XCTAssertEqual(controller.events.rejections, 0)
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
        XCTAssertEqual(controller.events.rejections, 0)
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
        XCTAssertEqual(controller.events.rejections, 1)
    }

    func testPublicDefaultKeyIsRejectedBeforeAnyVerification() throws {
        let metadata = ControllerMetadata(root: directory, challenge: .plaintextPassword(value: ""))
        let controller = ControllerFixture(accountManager: metadata)
        let before = AppEncryptionParameters.keyDerivationCount()
        controller.enter(AppEncryptionParameters.defaultKey())
        XCTAssertEqual(controller.events.rejections, 1)
        deliver(metadata, controller)
        XCTAssertEqual(controller.completed, 0)
        XCTAssertEqual(AppEncryptionParameters.keyDerivationCount(), before)
        XCTAssertEqual(controller.clock.pending, 0)
    }
}
