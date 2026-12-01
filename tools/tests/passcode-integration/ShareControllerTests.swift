import XCTest
import AppKit
@testable import PasscodeUI
import BuildConfig
import SwiftSignalKit
@testable import PasscodeCore

private enum L10n {
    static let deviceKeyRecoveryWaiting = "Waiting for macOS to unlock your keychain…"
    static let deviceKeyRecoveryAutomaticContinuation = "Telegram will continue automatically."
    static let coldStartPasslockControllerTryAgain = "Try Again"
    static let coldStartRecoveryOpening = "Opening Telegram…"
    static let coldStartRecoveryNotReady = "NotReady"
}

private enum ShareFixtureState {
    static let environment = PasscodeEnvironment()
    static var challenge = PostboxAccessChallengeData.none
    static var metadataOpens = 0
    static var onPresentation: (() -> Void)?
    static var onLaunch: (() -> Void)?
    static var databaseAvailable = true
    static var launches = 0
    static var launchedKey: Data?
    static var themeUpdates = 0
    static var onRecovery: (() -> Void)?
}

private class ShareTestView {
    var frame = NSZeroRect
    var bounds = NSZeroRect
    func addSubview(_ view: ShareTestView) {
        XCTAssertTrue(Thread.isMainThread)
        ShareFixtureState.onPresentation?()
    }
    func removeFromSuperview() { XCTAssertTrue(Thread.isMainThread) }
}
private class NSResponder: NSObject {}
private class NSText: NSResponder {}
private final class ShareInput: NSResponder {}
private final class ShareWindow {
    var firstResponder: NSResponder?
    func fieldEditor(_ value: Bool, for object: Any?) -> NSResponder? { firstResponder }
    func makeFirstResponder(_ value: NSResponder?) { XCTAssertTrue(Thread.isMainThread); firstResponder = value }
    func removeAllHandlers(for object: AnyObject) {}
}
private enum KeyHandlerResult { case invoked }
private enum HandlerPriority { case modal }
private enum ShareEvent { case Click }
private final class ShareButton {
    var handler: ((ShareButton) -> Void)?
    var isEnabled = true
    func set(handler: @escaping (ShareButton) -> Void, for event: ShareEvent) { self.handler = handler }
    func click() { handler?(self) }
}
private final class ShareInputContainer {
    var shakes = 0
    func shake() { XCTAssertTrue(Thread.isMainThread); shakes += 1 }
}
private final class PasscodeLockView: ShareTestView {
    let input = ShareInput()
    let inputContainer = ShareInputContainer()
    let cancel = ShareButton()
    let retryButton = ShareButton()
    let value = ValuePromise<String>(ignoreRepeated: false)
    var isShowingRecovery = false
    var recoveries = 0
    var recoveryText: String?
    func showRecovery(_ text: String, retryTitle: String?) {
        XCTAssertTrue(Thread.isMainThread)
        recoveryText = text
        isShowingRecovery = true
        recoveries += 1
        ShareFixtureState.onRecovery?()
    }
    func hideRecovery() { XCTAssertTrue(Thread.isMainThread); isShowingRecovery = false }
    func update() { XCTAssertTrue(Thread.isMainThread) }
}
private class ModalViewController {
    var view: ShareTestView {
        if storedView == nil {
            storedView = PasscodeLockView()
            viewDidLoad()
        }
        return storedView!
    }
    private var storedView: ShareTestView?
    var window: ShareWindow? = ShareWindow()
    init(frame: NSRect) {}
    func viewDidLoad() {}
    func viewWillDisappear(_ animated: Bool) {}
    func escapeKeyAction() -> KeyHandlerResult { .invoked }
    func firstResponder() -> NSResponder? { nil }
    var responderPriority: HandlerPriority { .modal }
    var isFullScreen: Bool { true }
    func viewClass() -> AnyClass { PasscodeLockView.self }
    func readyOnce() {}
    func loadViewForFixture() -> PasscodeLockView {
        return view as! PasscodeLockView
    }
}
private class ShareControllerBase {
    let view = ShareTestView()
    var extensionContext: ShareExtensionContext? = ShareExtensionContext()
    func viewDidLoad() {}
}
private final class ShareExtensionContext {
    var cancellations = 0
    func cancelRequest(withError error: Error) { XCTAssertTrue(Thread.isMainThread); cancellations += 1 }
}
private enum ApiEnvironment {
    static var containerURL: URL?
    static let group = "org.telegram.synthetic-passcode-tests"
    static let keychainScope: String? = nil
}
private final class Logger {
    static let shared = Logger(rootPath: "", basePath: "")
    static var messages: [String] = []
    var logToConsole = false
    var logToFile = false
    init(rootPath: String, basePath: String) {}
    static func setSharedLogger(_ value: Logger) {}
    func log(_ category: String, _ message: String) { Self.messages.append(category + ": " + message) }
}
private enum System {
    static var legacyMenu = false
    static func updateScaleFactor(_ value: CGFloat) {}
}
private enum NSScreen { static let main: NSScreen? = nil; var backingScaleFactor: CGFloat { 1 } }
private enum ImageDecodeClient { static func install(bundle: Bundle) {} }
private enum LottieRenderPool {
    static let shared: LottieRenderPool? = nil
    static func embeddedServiceName(bundle: Bundle) -> String { "fixture" }
    static func install(serviceName: String, log: @escaping (String) -> Void) -> LottieRenderPool? { nil }
    func prewarm() {}
}
private func setEnglishCatalogCopyDirectory(_ url: URL?) {}
private func installTelegramThemeHooks() {}
private func initializeAccountManagement() {}
private func configureDatabaseDeviceKey() {}
private struct ThemePaletteSettings { static let defaultTheme = ThemePaletteSettings() }
private struct LocalizationSettings {}
private enum SharedDataKeys { static let localizationSettings = 0 }
private struct SharedDataEntry { func get<T>(_ type: T.Type) -> T? { LocalizationSettings() as? T } }
private struct ShareTransaction {
    func getSharedData(_ key: Int) -> SharedDataEntry? { SharedDataEntry() }
    func getAccessChallengeData() -> PostboxAccessChallengeData { ShareFixtureState.challenge }
}
private final class MediaBox {
    static var encryptsNewMediaByDefault = false
    func protect(directory: String) { XCTAssertFalse(Thread.isMainThread) }
}
private struct TelegramAccountManagerTypes {}
private final class AccountManager<T> {
    let mediaBox = MediaBox()
    static func openReadOnly(basePath: String, useCaches: Bool, removeDatabaseOnError: Bool, accessChallenge: AccountManagerAccessChallenge, encryptionParameters: ValueBoxEncryptionParameters?) -> AccountManager<T>? {
        XCTAssertFalse(Thread.isMainThread)
        ShareFixtureState.metadataOpens += 1
        return ShareFixtureState.databaseAvailable ? AccountManager<T>() : nil
    }
    func transaction<R>(_ body: @escaping (ShareTransaction) -> R) -> Signal<R, NoError> {
        XCTAssertFalse(Thread.isMainThread)
        return .single(body(ShareTransaction()))
    }
}
private func themeSettingsView(accountManager: AccountManager<TelegramAccountManagerTypes>) -> Signal<ThemePaletteSettings, NoError> { .single(.defaultTheme) }
private func applyUILocalization(_ value: LocalizationSettings) { XCTAssertTrue(Thread.isMainThread) }
private func updateTheme(with value: ThemePaletteSettings) -> ThemePaletteSettings { XCTAssertTrue(Thread.isMainThread); return value }
private func telegramUpdateTheme(_ value: ThemePaletteSettings, window: ShareWindow?, animated: Bool) {
    XCTAssertTrue(Thread.isMainThread)
    ShareFixtureState.themeUpdates += 1
}
private struct ValueBoxEncryptionParameters {
    struct Key { let data: Data; init?(data: Data) { guard data.count == 32 else { return nil }; self.data = data } }
    struct Salt { let data: Data; init?(data: Data) { guard data.count == 16 else { return nil }; self.data = data } }
    struct Previous { let key: Key; let salt: Salt }
    let forceEncryptionIfNoSet: Bool
    let key: Key
    let salt: Salt
    let previous: Previous?
    init(forceEncryptionIfNoSet: Bool, key: Key, salt: Salt, previous: Previous? = nil) {
        self.forceEncryptionIfNoSet = forceEncryptionIfNoSet
        self.key = key
        self.salt = salt
        self.previous = previous
    }
}
private enum SqliteValueBox {
    static func probeDatabaseKeyState(basePath: String, encryptionParameters: ValueBoxEncryptionParameters) -> ValueBoxDatabaseKeyState { .current }
}

__SHARE_METADATA_PROBE__

private final class ShareViewController: ShareControllerBase {
__SHARE_METHODS__
    private func launchExtension(accountManager: AccountManager<TelegramAccountManagerTypes>, encryptionParameters: ValueBoxEncryptionParameters, appEncryption: AppEncryptionParameters) {
        XCTAssertTrue(Thread.isMainThread)
        ShareFixtureState.launches += 1
        ShareFixtureState.launchedKey = encryptionParameters.key.data
        ShareFixtureState.onLaunch?()
    }
    var lock: SEPasslockController? { passlock }
    var worker: Queue { preparationQueue }
}

__SHARE_PASSLOCK__

private extension SEPasslockController {
    var fixtureView: PasscodeLockView { loadViewForFixture() }
}

final class ActualShareControllerTests: XCTestCase {
    private var directory: URL!
    private var originalKey: Data!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("share-retry-\(UUID().uuidString)")
        ApiEnvironment.containerURL = directory
        ShareFixtureState.challenge = .none
        ShareFixtureState.metadataOpens = 0
        ShareFixtureState.databaseAvailable = true
        ShareFixtureState.launches = 0
        ShareFixtureState.launchedKey = nil
        ShareFixtureState.themeUpdates = 0
        AppEncryptionParameters.setTransactionResolver { "" }
        IntegrationDeviceKeys.install()
        originalKey = try XCTUnwrap(AppEncryptionParameters(path: directory.path).decrypt()).key
    }

    override func tearDownWithError() throws {
        ShareFixtureState.onLaunch = nil
        ShareFixtureState.onPresentation = nil
        ShareFixtureState.onRecovery = nil
        IntegrationDeviceKeys.uninstall()
        ApiEnvironment.containerURL = nil
        try? FileManager.default.removeItem(at: directory)
    }

    private func installBlockedProvider(controller: ShareViewController? = nil, onBlockedMain: (() -> Void)? = nil) {
        let keychain = IntegrationDeviceKeys.keychain.keychain
        var firstRead = true
        AppEncryptionParameters.setDeviceKeyProvider({ root, create in
            XCTAssertFalse(Thread.isMainThread)
            if let controller { XCTAssertTrue(controller.worker.isCurrent()) }
            if firstRead {
                firstRead = false
                let released = DispatchSemaphore(value: 0)
                DispatchQueue.main.async { onBlockedMain?(); released.signal() }
                XCTAssertEqual(released.wait(timeout: .now() + 1), .success, "Main must remain responsive while Keychain is blocked")
            }
            return readDatabaseDeviceKey(rootPath: root, create: false, environment: IntegrationDeviceKeys.environment, keychain: keychain)
        }, owner: false)
    }

    private func startLocked(_ controller: ShareViewController, quiet: Bool = true) {
        let presented = expectation(description: "recovery presented once on main")
        ShareFixtureState.onPresentation = { presented.fulfill() }
        controller.viewDidLoad()
        wait(for: [presented], timeout: 5)
        ShareFixtureState.onPresentation = nil
        XCTAssertEqual(controller.lock?.fixtureView.isShowingRecovery, true)
        if quiet {
            XCTAssertEqual(controller.lock?.fixtureView.recoveryText, "Opening Telegram…")
        }
    }

    private func drain(_ controller: ShareViewController) {
        let delivered = expectation(description: "worker and main drained")
        controller.worker.async {
            DispatchQueue.main.async { delivered.fulfill() }
        }
        wait(for: [delivered], timeout: 5)
    }

    func testShareQuietRecoveryOnThirdAttempt() {
        var attempts = 1
        let recovered = expectation(description: "share third attempt recovers")
        let controller = SEPasslockController(status: .deviceKeyUnavailable, verificationQueue: Queue(name: "share.quiet"), checkNextValue: { _ in .wrongPasscode }, retry: {
            XCTAssertFalse(Thread.isMainThread)
            attempts += 1
            if attempts == 3 { recovered.fulfill(); return .ok }
            return .deviceKeyUnavailable
        }, cancelImpl: {})
        let view = controller.fixtureView
        XCTAssertEqual(view.recoveryText, "Opening Telegram…")
        wait(for: [recovered], timeout: 2)
        XCTAssertEqual(attempts, 3)
        let delivered = expectation(description: "share recovery delivered")
        DispatchQueue.main.async { delivered.fulfill() }
        wait(for: [delivered], timeout: 5)
        XCTAssertFalse(view.isShowingRecovery)
    }

    func testShareSignalRetriesImmediately() {
        let recovered = expectation(description: "share signal recovers")
        let controller = SEPasslockController(status: .deviceKeyUnavailable, verificationQueue: Queue(name: "share.signal"), checkNextValue: { _ in .wrongPasscode }, retry: { recovered.fulfill(); return .ok }, cancelImpl: {})
        let view = controller.fixtureView
        XCTAssertEqual(view.recoveryText, "Opening Telegram…")
        NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.screensDidWakeNotification, object: nil)
        wait(for: [recovered], timeout: 0.2)
        let delivered = expectation(description: "share signal delivered")
        DispatchQueue.main.async { delivered.fulfill() }
        wait(for: [delivered], timeout: 5)
        XCTAssertFalse(view.isShowingRecovery)
    }

    func testShareCalmScreenAfterDeadlineAndLaterAutomaticContinuation() {
        let clock = RecoveryClock()
        let worker = Queue(name: "share.expiry")
        var status = AppEncryptionStatus.deviceKeyUnavailable
        let recovery = DeviceKeyRecovery(now: { clock.time }, schedule: clock.schedule)
        let controller = SEPasslockController(status: .deviceKeyUnavailable, verificationQueue: worker, deviceKeyRecovery: recovery, checkNextValue: { _ in .wrongPasscode }, retry: { status }, cancelImpl: {})
        let view = controller.fixtureView
        clock.advance(11.99)
        XCTAssertEqual(view.recoveryText, "Opening Telegram…")
        clock.advance(0.01)
        XCTAssertEqual(view.recoveryText, "Waiting for macOS to unlock your keychain…\n\nTelegram will continue automatically.")
        worker.sync {}
        let delivered = expectation(description: "failed share read delivered")
        DispatchQueue.main.async { delivered.fulfill() }
        wait(for: [delivered], timeout: 5)
        status = .ok
        clock.advance(30)
        worker.sync {}
        let recovered = expectation(description: "share recovered")
        DispatchQueue.main.async { recovered.fulfill() }
        wait(for: [recovered], timeout: 5)
        XCTAssertFalse(recovery.isActive)
        XCTAssertEqual(view.recoveries, 2)
    }

    func testShareShowsTheFieldOnlyWithARealPasscode() {
        for (passcode, field) in [(AppPasscodeState.set, true), (.notSet, false), (.unknown, false)] {
            for status in [AppEncryptionStatus.wrongPasscode, .recoveryPending] {
                let controller = SEPasslockController(status: status, verificationQueue: Queue(name: "share.passcode"), passcode: passcode, passcodeState: { passcode }, checkNextValue: { _ in .wrongPasscode }, retry: { status }, cancelImpl: {})
                let view = controller.fixtureView
                XCTAssertEqual(!view.isShowingRecovery, field, "\(passcode.rawValue) \(status.rawValue)")
                if !field {
                    XCTAssertEqual(view.recoveryText, "NotReady")
                }
            }
        }
    }

    func testShareNoPasscodeOkThatCannotLaunchWaitsForTheKeychain() throws {
        let encryption = AppEncryptionParameters(path: directory.path)
        AppEncryptionParameters.setTransactionResolver { nil }
        defer { AppEncryptionParameters.setTransactionResolver { "" } }
        XCTAssertFalse(encryption.change(AppEncryptionParameters.defaultKey(), credentialUpdate: { _ in true }))
        let controller = ShareViewController()
        let presented = expectation(description: "lock presented")
        ShareFixtureState.onPresentation = { presented.fulfill() }
        controller.viewDidLoad()
        wait(for: [presented], timeout: 5)
        ShareFixtureState.onPresentation = nil
        drain(controller)
        drain(controller)
        let lock = try XCTUnwrap(controller.lock)
        XCTAssertTrue(lock.fixtureView.isShowingRecovery)
        XCTAssertEqual(lock.fixtureView.recoveryText, "Opening Telegram…")
        XCTAssertEqual(ShareFixtureState.launches, 0)
        lock.viewWillDisappear(false)
    }

    func testShareTerminalStatusesStillShowRecoveryImmediately() {
        for status in [AppEncryptionStatus.deviceKeyMissing, .deviceKeyMismatch, .deviceKeyDamaged, .damaged] {
            let controller = SEPasslockController(status: status, verificationQueue: Queue(name: "share.terminal"), checkNextValue: { _ in .wrongPasscode }, retry: { XCTFail("terminal status retried"); return .ok }, cancelImpl: {})
            XCTAssertTrue(controller.fixtureView.isShowingRecovery)
        }
    }

    func testBlockedMetadataProviderDoesNotBlockLaunchAndContinuesOnceOnMain() {
        let controller = ShareViewController()
        installBlockedProvider(controller: controller)
        let launched = expectation(description: "launch once on main")
        ShareFixtureState.onLaunch = { launched.fulfill() }
        controller.viewDidLoad()
        wait(for: [launched], timeout: 5)
        XCTAssertEqual(ShareFixtureState.launches, 1)
        XCTAssertEqual(ShareFixtureState.metadataOpens, 1)
        XCTAssertEqual(ShareFixtureState.launchedKey, originalKey)
        XCTAssertNil(controller.lock)
    }

    func testMetadataAutomaticRecoveryLogsAfterTheLockControllerIsReleased() {
        IntegrationDeviceKeys.keychain.copyFailure = errSecNotAvailable
        let controller = ShareViewController()
        startLocked(controller)
        Logger.messages = []
        IntegrationDeviceKeys.keychain.copyFailure = nil
        let launched = expectation(description: "automatic metadata recovery launches")
        ShareFixtureState.onLaunch = { launched.fulfill() }
        NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.didWakeNotification, object: nil)
        wait(for: [launched], timeout: 5)
        drain(controller)
        XCTAssertNil(controller.lock)
        XCTAssertEqual(ShareFixtureState.launches, 1)
        XCTAssertTrue(Logger.messages.contains(where: { $0.contains("recovered after") }))
    }

    func testBlockedMetadataRetryDoesNotBlockMainAndContinuesOnce() throws {
        IntegrationDeviceKeys.keychain.copyFailure = errSecNotAvailable
        let controller = ShareViewController()
        startLocked(controller)
        IntegrationDeviceKeys.keychain.copyFailure = nil
        installBlockedProvider(controller: controller)
        let launched = expectation(description: "retry launch once on main")
        ShareFixtureState.onLaunch = { launched.fulfill() }
        let lock = try XCTUnwrap(controller.lock)
        lock.fixtureView.retryButton.click()
        lock.fixtureView.retryButton.click()
        wait(for: [launched], timeout: 5)
        XCTAssertEqual(ShareFixtureState.launches, 1)
        XCTAssertEqual(ShareFixtureState.metadataOpens, 1)
        XCTAssertEqual(ShareFixtureState.launchedKey, originalKey)
        drain(controller)
        lock.fixtureView.retryButton.click()
        drain(controller)
        XCTAssertEqual(ShareFixtureState.launches, 1)
    }

    func testBlockedPasscodeVerificationUsesThePreparationWorkerAndLaunchesOnce() throws {
        XCTAssertTrue(AppEncryptionParameters(path: directory.path).change("1234"))
        let controller = ShareViewController()
        let presented = expectation(description: "passcode presented")
        ShareFixtureState.onPresentation = { presented.fulfill() }
        controller.viewDidLoad()
        wait(for: [presented], timeout: 5)
        ShareFixtureState.onPresentation = nil
        let lock = try XCTUnwrap(controller.lock)
        XCTAssertFalse(lock.fixtureView.isShowingRecovery)
        installBlockedProvider(controller: controller)
        let launched = expectation(description: "verified once")
        ShareFixtureState.onLaunch = { launched.fulfill() }
        lock.fixtureView.value.set("1234")
        lock.fixtureView.value.set("1234")
        wait(for: [launched], timeout: 5)
        drain(controller)
        XCTAssertEqual(ShareFixtureState.launches, 1)
        XCTAssertEqual(ShareFixtureState.launchedKey, originalKey)
    }

    func testVerificationFailureRetryRestoresFocusedEntryThenUnlocks() throws {
        XCTAssertTrue(AppEncryptionParameters(path: directory.path).change("1234"))
        let controller = ShareViewController()
        let presented = expectation(description: "passcode presented")
        ShareFixtureState.onPresentation = { presented.fulfill() }
        controller.viewDidLoad()
        wait(for: [presented], timeout: 5)
        ShareFixtureState.onPresentation = nil
        let lock = try XCTUnwrap(controller.lock)
        IntegrationDeviceKeys.keychain.copyFailure = errSecNotAvailable
        lock.fixtureView.value.set("1234")
        drain(controller)
        XCTAssertEqual(lock.fixtureView.recoveryText, "Opening Telegram…")
        IntegrationDeviceKeys.keychain.copyFailure = nil
        installBlockedProvider(controller: controller)
        lock.fixtureView.retryButton.click()
        lock.fixtureView.retryButton.click()
        drain(controller)
        XCTAssertFalse(lock.fixtureView.isShowingRecovery)
        XCTAssertTrue(lock.window?.firstResponder === lock.fixtureView.input)
        XCTAssertEqual(ShareFixtureState.launches, 0)
        let launched = expectation(description: "launch after recovery")
        ShareFixtureState.onLaunch = { launched.fulfill() }
        lock.fixtureView.value.set("1234")
        wait(for: [launched], timeout: 5)
        XCTAssertEqual(ShareFixtureState.launches, 1)
        XCTAssertEqual(ShareFixtureState.launchedKey, originalKey)
    }

    func testCancellationDuringBlockedRetryDiscardsLaunchAndUIChanges() throws {
        IntegrationDeviceKeys.keychain.copyFailure = errSecNotAvailable
        let controller = ShareViewController()
        startLocked(controller)
        let lock = try XCTUnwrap(controller.lock)
        let recoveries = lock.fixtureView.recoveries
        IntegrationDeviceKeys.keychain.copyFailure = nil
        installBlockedProvider(controller: controller, onBlockedMain: { lock.fixtureView.cancel.click() })
        lock.fixtureView.retryButton.click()
        drain(controller)
        drain(controller)
        XCTAssertEqual(controller.extensionContext?.cancellations, 1)
        XCTAssertEqual(ShareFixtureState.launches, 0)
        XCTAssertEqual(ShareFixtureState.metadataOpens, 0)
        XCTAssertEqual(ShareFixtureState.themeUpdates, 1)
        XCTAssertEqual(lock.fixtureView.recoveryText, "Opening Telegram…")
        XCTAssertEqual(lock.fixtureView.recoveries, recoveries)
    }

    func testDatabaseOpenFailureCanRetryWithoutCachingTheFailedManager() throws {
        ShareFixtureState.databaseAvailable = false
        let controller = ShareViewController()
        startLocked(controller, quiet: false)
        XCTAssertEqual(ShareFixtureState.metadataOpens, 1)
        ShareFixtureState.databaseAvailable = true
        installBlockedProvider(controller: controller)
        let launched = expectation(description: "database reopened once")
        ShareFixtureState.onLaunch = { launched.fulfill() }
        controller.lock?.fixtureView.retryButton.click()
        wait(for: [launched], timeout: 5)
        XCTAssertEqual(ShareFixtureState.metadataOpens, 2)
        XCTAssertEqual(ShareFixtureState.launches, 1)
        XCTAssertEqual(ShareFixtureState.launchedKey, originalKey)
    }

    func testLegacyChallengesStayLockedUntilTheCorrectPasscode() throws {
        for challenge in [PostboxAccessChallengeData.numericalPassword(value: "1234"), .plaintextPassword(value: "1234")] {
            ShareFixtureState.challenge = challenge
            ShareFixtureState.launches = 0
            let controller = ShareViewController()
            installBlockedProvider(controller: controller)
            let presented = expectation(description: "legacy challenge presented")
            ShareFixtureState.onPresentation = { presented.fulfill() }
            controller.viewDidLoad()
            wait(for: [presented], timeout: 5)
            ShareFixtureState.onPresentation = nil
            drain(controller)
            let lock = try XCTUnwrap(controller.lock)
            lock.fixtureView.value.set(AppEncryptionParameters.defaultKey())
            drain(controller)
            XCTAssertEqual(ShareFixtureState.launches, 0)
            XCTAssertEqual(lock.fixtureView.inputContainer.shakes, 1)
            let launched = expectation(description: "legacy passcode verified")
            ShareFixtureState.onLaunch = { launched.fulfill() }
            lock.fixtureView.value.set("1234")
            wait(for: [launched], timeout: 5)
            drain(controller)
            XCTAssertEqual(ShareFixtureState.launches, 1)
            XCTAssertEqual(ShareFixtureState.launchedKey, originalKey)
        }
    }
}
