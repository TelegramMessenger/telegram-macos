import SwiftSignalKit
import TelegramCore
import XCTest
@testable import InAppSettings

final class SettingsUpdateTests: XCTestCase {
    private typealias AppKeys = ApplicationSharedPreferencesKeys

    private let folder = FileManager.default.temporaryDirectory.appendingPathComponent("settings-update-" + UUID().uuidString)

    override func setUpWithError() throws {
        initializeAccountManagement()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() { TelegramEngine.waitForPendingWrites(until: .distantFuture); try? FileManager.default.removeItem(at: folder) }

    private func answers<T>(of signal: Signal<T, NoError>, line: UInt = #line) -> [T] {
        let finished = expectation(description: "finished")
        var answers: [T] = []
        let subscription = (signal |> deliverOnMainQueue).start(next: { answers.append($0) }, completed: { finished.fulfill() })
        defer { subscription.dispose() }
        wait(for: [finished], timeout: 10)
        return answers
    }

    private func app() -> AccountManager<TelegramAccountManagerTypes> {
        AccountManager(basePath: folder.path, isTemporary: true, isReadOnly: false, useCaches: true, removeDatabaseOnError: true,
                       accessChallenge: AccountManagerAccessChallenge(prepare: { _ in }, resolve: { value, _ in value }, finishInitialization: {}))
    }

    private func check<Setting: Codable, T>(_ stored: @escaping (EngineRawValueBoxKey) -> EnginePreferencesEntry?, _ key: EngineRawValueBoxKey, _ initial: Setting, _ first: @escaping (Setting) -> Setting, _ second: @escaping (Setting) -> Setting,
                                            line: UInt = #line, _ update: (@escaping (Setting) -> Setting) -> Signal<T, NoError>) -> () -> Void {
        XCTAssertNil(stored(key), line: line)
        for (change, expected) in [({ $0 }, initial), (first, first(initial)), (second, second(first(initial)))] as [((Setting) -> Setting, Setting)] {
            _ = answers(of: update(change))
            XCTAssertEqual(stored(key), EnginePreferencesEntry(expected), line: line)
        }
        XCTAssertNotEqual(stored(key), EnginePreferencesEntry(second(initial)), line: line)
        return { XCTAssertEqual(stored(key), EnginePreferencesEntry(second(first(initial))), line: line) }
    }

    func testStoredQRLoginTypeDefaultsToDisabled() {
        let accounts = app()
        for (value, expected) in [("primary", QRLoginType.primary), ("secondary", .secondary), ("disabled", .disabled), ("unknown", .disabled)] {
            var configuration = AppConfiguration.defaultValue
            configuration.data = .dictionary(["qr_login_code": .string(value)])
            _ = answers(of: accounts.updateSetting(AppKeys.appConfiguration, default: AppConfiguration.defaultValue) { _ in configuration })
            let observed = answers(of: unauthorizedConfiguration(accountManager: accounts) |> take(1))
            XCTAssertEqual(observed.first?.qr, expected)
        }
    }

    func testASettingOfTheAppStartsWithItsDefaultAndKeepsEveryOther() {
        let accounts = app()
        let stored: (EngineRawValueBoxKey) -> EnginePreferencesEntry? = { [self] key in answers(of: accounts.transaction { $0.getSharedData(key) }).first ?? nil }
        var kept: [() -> Void] = []
        kept.append(check(stored, AppKeys.additionalSettings, .defaultSettings, { $0.with(\.useTouchId, true) }, { $0.with(\.previewChats, true) }) { updateAdditionalSettingsInteractively(accountManager: accounts, $0) })
        kept.append(check(stored, AppKeys.baseAppSettings, .defaultSettings, { $0.with(\.showCallsTab, false) }, { $0.with(\.bigEmoji, false) }) { updateBaseAppSettingsInteractively(accountManager: accounts, $0) })
        kept.append(check(stored, AppKeys.dockSettings, .defaultSettings, { $0.with(\.iconSelected, "blue") }, { $0.with(\.iconSelected, ($0.iconSelected ?? "") + "2") }) { updateDockSettings(accountManager: accounts, $0) })
        kept.append(check(stored, AppKeys.inAppNotificationSettings, .defaultSettings, { $0.with(\.muteUntil, 5) }, { $0.with(\.displayPreviews, false) }) { updateInAppNotificationSettingsInteractively(accountManager: accounts, $0) })
        kept.append(check(stored, AppKeys.passcodeSettings, .defaultValue, { $0.with(\.timeout, 60) }, { $0.with(\.timeout, $0.timeout.map { $0 * 2 }) }) { updatePasscodeSettings(accounts, $0) })
        kept.append(check(stored, AppKeys.voiceCallSettings, .defaultSettings, { $0.with(\.noiseSuppression, false) }, { $0.with(\.audioInputDeviceId, "microphone") }) { updateVoiceCallSettingsSettingsInteractively(accountManager: accounts, $0) })
        kept.forEach { $0() }
    }
}
