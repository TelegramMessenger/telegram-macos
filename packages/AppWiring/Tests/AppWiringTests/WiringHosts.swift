import AccountTestSupport
import AppWiring
import BuildConfig
import ColorPalette
import Foundation
import Localization
import LockdownMode
import LoomCompiler
import LoomApp; import LoomCore
import LoomTelegram
import LoomUI
import PlatformServices
import SwiftSignalKit
import TelegramCallsCore
import TelegramContext
@_spi(Testing) import TelegramCore
import TelegramEngineBackend
import TelegramTheme
import TelegramUtils
import ThemeTestSupport
import XCTest
@testable import InputDataUI

final class WiredShared: AppShared, CallHost {
    private(set) var switched: [AccountRecordId] = []
    var appEncryptionValue: AppEncryptionParameters { fatalError() }
    var callStatusBarMenuItems: (() -> [ContextMenuItem])?
    override func switchToAccount(id: AccountRecordId, action: LaunchNavigation?) { switched.append(id) }
    func updateStatusBarImage(_ image: LoomPixelImage?, isTemplate: Bool) {}
}

final class WiredAccount: AppContext<WiredShared>, AppAccountContext, LoomUIContextProviding {
    let loomUI: LoomUIEnvironment, debug = false
    var loomImages: LoomImageSource?
    var privacy: Signal<AccountPrivacySettings?, NoError> { .single(nil) }
    private(set) lazy var hooks: LoomAppDataAccountHooks = {
        var hooks = LoomAppDataAccountHooks(context: self, visibility: LoomAppDataAccountHooks.visibility(account))
        hooks.connect(self)
        return hooks
    }()
    private(set) lazy var loomAppData = LoomAppDataAccountBackend(engine: engine, hooks: hooks)

    init(_ account: Account, shared: WiredShared, window: PlatformWindow, environment: LoomUIEnvironment, isExternal: Bool = false) {
        loomUI = environment
        super.init(engine: TelegramEngine(account: account), sharedContext: shared, window: window, isExternal: isExternal)
    }

    convenience init(_ offline: OfflineAccount, window: PlatformWindow, environment: LoomUIEnvironment, navigation: LoomNavigationHost) {
        self.init(offline.account, shared: WiredShared(accountManager: offline.manager), window: window, environment: environment)
        bindings = AccountContextBindings(rootNavigation: { navigation })
        sharedContext.openAccounts(with: OpenAccounts.Host(open: { _ in .never() }, openSignIn: { _ in .never() }, setup: { _ in }, cleanup: { .complete() }, signsInToTest: false))
    }

    override func deferredStartup() {}
}

final class OpenedScreen: LoomBoundLibrary {
    static var opened: [LoomScreenArguments] = []
    static var answer: Value?
    static weak var screen: LoomScreenController? { didSet { answer.map { if opened.last?.id != "alerts.progress_modal" { screen?.onResult?($0) } } } }

    init?(_ arguments: LoomScreenArguments) {
        Self.opened.append(arguments)
        if Self.answer == nil { return nil }
    }

    func attach(_ screen: LoomScreenController) { Self.screen = screen }
}

final class PictureSource: LoomImageSource {
    private(set) var asked: [(name: String, size: CGSize)] = []
    private(set) var cancelled = 0
    private var update: ((LoomPixelImage?, Bool) -> Void)?

    func handles(_ name: String) -> Bool { name.hasPrefix("test:") }
    func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (LoomPixelImage?, Bool) -> Void) -> LoomImageRequest? {
        asked.append((name, size))
        self.update = update
        return LoomImageRequest { [weak self] in self?.cancelled += 1 }
    }

    func deliver(_ image: LoomPixelImage?, final: Bool) { update?(image, final) }
}

func wiringUser(_ id: EnginePeer.Id, _ firstName: String, _ lastName: String? = nil, accessHash: TelegramPeerAccessHash? = nil, flags: UserInfoFlags = []) -> TelegramUser {
    TelegramUser(id: id, accessHash: accessHash, firstName: firstName, lastName: lastName, username: nil, phone: nil, photo: [], botInfo: nil, restrictionInfo: nil, flags: flags, emojiStatus: nil, usernames: [], storiesHidden: nil,
                 nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
}

private let englishTexts: Void = {
    let root = (0..<5).reduce(URL(fileURLWithPath: #filePath)) { url, _ in url.deletingLastPathComponent() }
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("wiring-english-" + UUID().uuidString)
    try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    try? FileManager.default.copyItem(at: root.appendingPathComponent("Telegram-Mac/en.lproj"), to: folder.appendingPathComponent("en-catalog.lproj"))
    setEnglishCatalogCopyDirectory(folder)
}()

class WiringTestCase: XCTestCase {
    let window = PortableWindow(size: CGSize(width: 900, height: 640)), panels = StandInPanels(), pasteboard = StandInPasteboard()
    private(set) lazy var navigation = LoomNavigationHost(LoomScreenHost(frame: CGRect(x: 0, y: 0, width: 520, height: 640)), window)
    private(set) lazy var environment = LoomUIEnvironment { LoomUIContext(theme: .light, localize: { $0 }) }
    private(set) lazy var libraries: LoomLibraries = {
        let libraries = LoomTelegramLibraries.registry()
        AppLibrary.install(libraries, walletBalance: { _ in .single(nil) })
        return libraries
    }()
    private(set) var sent: [(event: String, values: [Value])] = []
    var screens: [LoomScreenController] = []
    private(set) var toasts: [String] = [], notices = 0
    private var context: WiredAccount?
    private var platform: PlatformServicing?
    private let presentAsk = LoomAsk.presentProvider, presentToast = LoomToast.presentProvider, compile = LoomCompilation.compile, openLink = LinkHooks.openExternalLink

    override func setUp() {
        super.setUp()
        _ = englishTexts
        platform = Platform.current
        LoomPictureBackends.current = BlankInkBackend()
        Platform.install(Platform.headless(pasteboard: pasteboard, filePanels: panels))
        LoomCompilation.compile = { (try LoomCompiler.compile($0, prelude: $1, libraries: $2, trust: $3), [:]) }
        navigation.loadViewIfNeeded(CGRect(x: 0, y: 0, width: 520, height: 640))
        show(dayClassicPalette)
        InputDataUIHooks.install(mainWindow: { [window] in window }, loomEnvironment: { [environment] _ in environment })
        LoomAsk.presentProvider = { [unowned self] _, _, _, _, _, _, _, _ in notices += 1 }
        LoomToast.presentProvider = { [unowned self] request, _ in
            toasts.append(request.text)
            return request.closed
        }
        (OpenedScreen.opened, OpenedScreen.answer) = ([], nil)
    }

    func restoreLockdown(_ category: LockdownMode.Category) {
        addTeardownBlock { [enabled = LockdownMode.isEnabled, rule = LockdownMode.rule(for: category)] in
            LockdownMode.setRule(rule, for: category)
            LockdownMode.isEnabled = enabled
        }
    }

    override func tearDown() {
        context?.cleanup()
        (context, screens) = (nil, [])
        platform.map(Platform.install)
        (LoomAsk.presentProvider, LoomToast.presentProvider, LoomCompilation.compile, LinkHooks.openExternalLink) = (presentAsk, presentToast, compile, openLink)
        super.tearDown()
    }

    func show(_ palette: ColorPalette, bubbled: Bool = false, fontSize: CGFloat = 13) {
        telegramUpdateTheme(generateTheme(palette: palette, cloudTheme: nil, bubbled: bubbled, fontSize: fontSize, wallpaper: .init()), animated: false)
    }

    func folder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("wiring-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { OfflineAccount.removeAccountDirectory(folder) }
        return folder
    }

    func account(server: OfflineServer = OfflineServer()) throws -> WiredAccount {
        if let context { return context }
        let opened = WiredAccount(try OfflineAccount.open(at: folder().path, server: server), window: window, environment: environment, navigation: navigation)
        context = opened
        let person = { [account = opened.account] (_: AccountEntry) -> Signal<AccountResult, NoError> in .single(.authorized(account)) }
        opened.sharedContext.openAccounts(with: OpenAccounts.Host(open: person, openSignIn: person, setup: { _ in }, cleanup: { .complete() }, signsInToTest: true))
        return opened
    }

    func call(from context: WiredAccount?, token: LoomCallToken? = nil) throws -> LoomCall {
        let screen = try LoomScreenController(.source("Rect()"), environment: environment)
        screen.account = context
        screen.loadViewIfNeeded(CGRect(x: 0, y: 0, width: 300, height: 300))
        screens.append(screen)
        return LoomCall(origin: try XCTUnwrap(screen.platformView), trust: .app, token: token) { [weak self] in self?.sent.append(($0, $1)) }
    }

    func watch(_ ids: String..., asModal: Bool = false) {
        for id in ids {
            LoomScreenIndex.added[id] = LoomScreenEntry(source: .source((asModal ? "meta presentation = \"modal\"\n" : "") + "meta host = \"AppWiringTests.OpenedScreen\"\nRect()"), header: LoomScreenHeader(id: id))
            addTeardownBlock { LoomScreenIndex.added[id] = nil }
        }
    }

    func waitUntil(_ what: String, timeout: TimeInterval = 10, file: StaticString = #filePath, line: UInt = #line, _ condition: () -> Bool) {
        let limit = Date(timeIntervalSinceNow: timeout)
        while !condition(), Date() < limit { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.01)) }
        XCTAssertTrue(condition(), what, file: file, line: line)
    }

    func refuse(_ server: PendingPageServer, _ reason: String, code: Int32 = 400, after step: String, file: StaticString = #filePath, line: UInt = #line, when ready: (Int) -> Bool = { $0 == 1 }) {
        waitUntil(step, file: file, line: line) { ready(server.requestCount) }
        server.refuse(reason, code: code)
    }

    func settle() { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.2)) }

    func configure(_ context: WiredAccount, _ values: [String: JSON]) {
        var configuration = AppConfiguration.defaultValue
        configuration.data = .dictionary(values)
        _ = context.engine.messages.debugApplySampleUpdates { [configuration] in $0.setPreferencesEntry(key: PreferencesKeys.appConfiguration, value: EnginePreferencesEntry(configuration)) }.start()
    }

    func values<T, E>(of signal: Signal<T, E>, timeout: TimeInterval = 5) -> [T] {
        var values: [T] = []
        let done = expectation(description: "The signal completes")
        let disposable = (signal |> deliverOnMainQueue).start(next: { values.append($0) }, completed: { done.fulfill() })
        wait(for: [done], timeout: timeout)
        disposable.dispose()
        return values
    }

    func picture(width: Int = 2, height: Int = 1) throws -> LoomPixelImage {
        try XCTUnwrap(LoomPixelImage(width: width, height: height, bytesPerRow: width * 4, pixels: [UInt8](repeating: 255, count: width * height * 4)))
    }
}
