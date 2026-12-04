import AppKit
import LoomCore
import LoomTelegram

public enum AppEncryptionStatus: Int, CaseIterable {
    case ok, wrongPasscode, deviceKeyUnavailable, deviceKeyMissing, recoveryPending
    case damaged, deviceKeyMismatch, deviceKeyDamaged, databaseUnavailable, unknown
}

public enum FixturePasscodeState: Int { case notSet, set, unknown }

public enum FixtureBackgroundMode { case plain, color, gradient, background, tiled }

struct TelegramPresentationTheme {
    var bubbled: Bool
    var controllerBackgroundMode: FixtureBackgroundMode
    var chatBackground: NSColor
    var chatServiceItemColor: NSColor
}

struct Logger {
    static let shared = Logger()
    func log(_ tag: String, _ message: String) {}
}

final class RecoveryFixture {
    var isWaiting = false
    var effect: (String) -> Void = { _ in }

    func handle(_ status: AppEncryptionStatus, retry: () -> Void, waiting: () -> Void) -> Bool {
        guard status == .deviceKeyUnavailable else { return false }
        if isWaiting { waiting() }
        return true
    }

    func loggingOutcome(of retry: () -> AppEncryptionStatus) -> () -> AppEncryptionStatus {
        let result = retry()
        return { result }
    }

    func retryNow() { effect("retry") }
}

protocol LockFixture {
    var lockModel: ColdStartLockModel { get }
    var deviceKeyRecovery: RecoveryFixture { get }
    var effect: (String) -> Void { get set }
    func applyFixture(_ status: AppEncryptionStatus)
}

public func coldStartLockFixture(
    startup: Bool, status: AppEncryptionStatus?, passcode: FixturePasscodeState,
    waiting: Bool, verifying: Bool, touchId: Bool, bubbled: Bool, background: FixtureBackgroundMode,
    sameColors: Bool, effect: @escaping (String, [Value]) -> Void
) -> LoomLibraries {
    var fixture: any LockFixture
    if startup {
        let cold = StartupFixture()
        cold.passcode = passcode
        fixture = cold
    } else {
        fixture = AppLockFixture()
    }
    let log: (String) -> Void = { effect($0, []) }
    fixture.effect = log
    fixture.deviceKeyRecovery.effect = log
    fixture.deviceKeyRecovery.isWaiting = waiting
    let model = fixture.lockModel
    model.isTouchIdVisible = touchId
    model.setVerifying(verifying, animated: false)
    model.logoutImpl = { log("logOut") }
    model.touchIdImpl = { log("touchId") }
    let libraries = ColdStartLockLoomBridge.make(model: model, attach: { _ in }, start: {
        if let status { fixture.applyFixture(status) }
    })
    let theme = TelegramPresentationTheme(bubbled: bubbled, controllerBackgroundMode: background,
                                         chatBackground: .black, chatServiceItemColor: sameColors ? .black : .white)
    libraries.implementSource("coldStartLock.appearance") { _, _, update in
        update(ColdStartLockLoomLibrary.appearance(theme))
        return {}
    }
    return libraries
}
