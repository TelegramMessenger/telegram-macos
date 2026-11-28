import Cocoa
@testable import PasscodeUI
import BuildConfig
import SwiftSignalKit
import PasscodeCore
import LocalAuthentication

enum L10n {
    static let deviceKeyRecoveryWaiting = "synthetic"
    static let deviceKeyRecoveryAutomaticContinuation = "synthetic"
    static let coldStartPasslockControllerTryAgain = "synthetic"
}

extension String { var nsstring: NSString { self as NSString } }
public enum KeyHandlerResult { case invoked }
public enum HandlerPriority { case supreme, modal }
public struct PresentationTheme {}
public struct ControllerBar { let height: CGFloat }
public class Window: NSWindow { func removeAllHandlers(for object: AnyObject) {} }
public class ModalViewController: NSObject {
    var view = NSView()
    var window: Window?
    var bar = ControllerBar(height: 0)
    init(frame: NSRect) {}
    public func viewDidLoad() {}
    public func viewWillDisappear(_ animated: Bool) {}
    public func windowDidBecomeKey() {}
    public func windowDidResignKey() {}
    public func updateLocalizationAndTheme(theme: PresentationTheme) {}
    public func firstResponder() -> NSResponder? { nil }
    public func escapeKeyAction() -> KeyHandlerResult { .invoked }
    public func returnKeyAction() -> KeyHandlerResult { .invoked }
    public func viewClass() -> AnyClass { NSView.self }
    public var isVisualEffectBackground: Bool { false }
    public var isFullScreen: Bool { true }
    public var background: NSColor { .black }
    public var containerBackground: NSColor { .black }
    public var closable: Bool { false }
    public var handleEvents: Bool { true }
    public var handleAllEvents: Bool { true }
    public var shouldCloseAllTheSameModals: Bool { false }
    public var cornerRadius: CGFloat { 0 }
    public var responderPriority: HandlerPriority { .supreme }
    func readyOnce() {}
    func close() {}
}
final class PasscodeLockView: NSView {
    var logoutImpl: (() -> Void)?
    var useTouchIdImpl: (() -> Void)?
    let value = Promise<String>()
    let input = NSTextField()
    let inputContainer = NSView()
    let cancel = CompatibilityButton()
    let retryButton = CompatibilityButton()
    var isShowingRecovery = false
    func update(hasTouchId: Bool) {}
    func update() {}
    func updateAndSetValue() {}
    func showRecovery(text: String, retryTitle: String?, retry: (() -> Void)?) {}
    func showRecovery(_ text: String, retryTitle: String?) {}
    func hideRecovery() {}
    func setVerifying(_ value: Bool, animated: Bool) {}
    func rejectPasscode() {}
}
enum CompatibilityEvent { case Click }
final class CompatibilityButton {
    func set(handler: @escaping (CompatibilityButton) -> Void, for event: CompatibilityEvent) {}
}
extension NSView { func shake() {} }
struct CompatibilityColors { let background = NSColor.black }
struct CompatibilityTheme { let colors = CompatibilityColors() }
let theme = CompatibilityTheme()
struct CompatibilityAppearance { let presentation = PresentationTheme() }
let appearanceSignal = Signal<CompatibilityAppearance, NoError>.single(CompatibilityAppearance())
extension LAPolicy { static var applicationPolicy: LAPolicy { .deviceOwnerAuthenticationWithBiometrics } }
extension TestStrings {
    var passcodeUnlockTouchIdReason: String { "synthetic" }
    var passcodeLockControllerEraseConfirmation: String { "synthetic" }
    var passcodeLockControllerLogOutAndErase: String { "synthetic" }
    var passcodeLockControllerEraseFailed: String { "synthetic" }
    var coldStartPasslockControllerEraseConfirmation: String { "synthetic" }
    var coldStartPasslockControllerLogOutAndErase: String { "synthetic" }
    var coldStartPasslockControllerEraseFailed: String { "synthetic" }
}
func verifyAlert(for window: Window, information: String, ok: String, isDestructive: Bool, successHandler: @escaping (Bool) -> Void) {}
func showModalProgress(signal: Signal<Bool, NoError>, for window: Window) -> Signal<Bool, NoError> { signal }
func delay(_ value: Double, closure: @escaping () -> Void) {}
func alert(for window: Window, info: String) {}

final class MediaBox {
    static var encryptsNewMediaByDefault = false
    var isEncryptionConfigured = true
    func protect(directory: String) {}
}
enum System {
    static var legacyMenu = false
    static func updateScaleFactor(_ value: CGFloat) {}
}
enum ImageDecodeClient {
    static func install(bundle: Bundle) {}
}
final class LottieRenderPool {
    static var shared: LottieRenderPool?
    static func install(serviceName: String, log: @escaping (String) -> Void) -> LottieRenderPool? { nil }
    static func embeddedServiceName(bundle: Bundle) -> String { "synthetic" }
    func prewarm() {}
}
func setEnglishCatalogCopyDirectory(_ url: URL?) {}
func installTelegramThemeHooks() {}
func initializeAccountManagement() {}

public struct TelegramAccountManagerTypes {}
struct ValueBoxEncryptionParameters {
    struct Key { init?(data: Data) {} }
    struct Salt { init?(data: Data) {} }
    struct Previous { let key: Key; let salt: Salt }
    init(forceEncryptionIfNoSet: Bool, key: Key, salt: Salt, previous: Previous? = nil) {}
}
enum SqliteValueBox {
    static func probeDatabaseKeyState(basePath: String, encryptionParameters: ValueBoxEncryptionParameters) -> ValueBoxDatabaseKeyState { .current }
}
__METADATA_PROBE__
struct SharedDataEntry {
    func get<T>(_ type: T.Type) -> T? { nil }
}
enum SharedDataKeys { static let localizationSettings = 0 }
struct AccountTransaction {
    func getSharedData(_ key: Int) -> SharedDataEntry? { nil }
    func getAccessChallengeData() -> PostboxAccessChallengeData { .none }
    func setAccessChallengeData(_ value: PostboxAccessChallengeData) {}
}
public final class AccountManager<T> {
    let basePath = "/synthetic"
    let mediaBox = MediaBox()
    init(basePath: String, isTemporary: Bool, isReadOnly: Bool, useCaches: Bool, removeDatabaseOnError: Bool, accessChallenge: AccountManagerAccessChallenge, encryptionParameters: ValueBoxEncryptionParameters?) {}
    static func openReadOnly(basePath: String, useCaches: Bool, removeDatabaseOnError: Bool, accessChallenge: AccountManagerAccessChallenge, encryptionParameters: ValueBoxEncryptionParameters?) -> AccountManager<T>? { nil }
    func transaction<R>(_ body: @escaping (AccountTransaction) -> R) -> Signal<R, NoError> { .never() }
}
#if SHARE
final class ShareViewController: NSViewController {
__SHARE_METHODS__
    func launchExtension(accountManager: AccountManager<TelegramAccountManagerTypes>, encryptionParameters: ValueBoxEncryptionParameters, appEncryption: AppEncryptionParameters) {}
}
__SHARE_PASSLOCK__
#else
func prepareLottieFrameCacheDirectory() -> Bool { false }
func quarantinePlainCacheDirectory(_ path: String, rootPath: String) -> String? { nil }
func removePlainCacheFiles(inDirectory: String) -> Int { 0 }
func drainPlainCacheQuarantines(rootPath: String, into: String) -> (Int, Int) { (0, 0) }
enum MediaBoxContent {
    static func removeUnreadableFiles(inDirectory: String) -> Int { 0 }
    static func encryptPlainFiles(inDirectory: String) -> Int { 0 }
}
struct RustCrash { let bundleVersion: String; let timestamp: Int32 }
func recordRustEngineCrash(accountManager: AccountManager<TelegramAccountManagerTypes>, appVersion: String, crashedBundleVersion: String, timestamp: Int32) -> Signal<Never, NoError> { .complete() }
#endif
struct ThemePaletteSettings {
    static let defaultTheme = ThemePaletteSettings()
    let legacyMenu = false
}
struct LocalizationSettings {}
func themeSettingsView(accountManager: AccountManager<TelegramAccountManagerTypes>) -> Signal<ThemePaletteSettings, NoError> { .single(.defaultTheme) }
func applyUILocalization(_ value: LocalizationSettings) {}
func updateTheme(with: ThemePaletteSettings) -> ThemePaletteSettings { with }
func telegramUpdateTheme(_ value: ThemePaletteSettings, window: NSWindow?, animated: Bool) {}
#if !SHARE
final class UNUserNotifications {
    static var current: UNUserNotifications?
    func registerCategories() {}
}
func showModal(with: ColdStartPasslockController, for window: NSWindow) {}
enum SharedNotificationManager { static func relaunchAfterLocalWipe() {} }
let prepareQueue = Queue(name: "Compatibility.prepare")
final class LaunchFixture {
    let window = NSWindow()
    var rustEngineCrash: RustCrash?
    func launchApp(accountManager: AccountManager<TelegramAccountManagerTypes>, encryptionParameters: ValueBoxEncryptionParameters, appEncryption: AppEncryptionParameters) {}
    func launchAfterUnlock(accountManager: AccountManager<TelegramAccountManagerTypes>, databaseKey: DeviceSpecificEncryptionParameters, appEncryption: AppEncryptionParameters) -> AppEncryptionStatus { .ok }
    func launch(rootPath: String, window: NSWindow) {
__APP_COLD_START__
    func dispatchLaunch(accountManager: AccountManager<TelegramAccountManagerTypes>, launchParameters: ValueBoxEncryptionParameters, appEncryption: AppEncryptionParameters) -> AppEncryptionStatus {
__APP_LAUNCH_DISPATCH__
    }
    func completeLaunch(accountManager: AccountManager<TelegramAccountManagerTypes>, appEncryption: AppEncryptionParameters) {
__APP_LAUNCH_METADATA__
            _ = themeSettings
            _ = localization
        })
    }
}
#endif
