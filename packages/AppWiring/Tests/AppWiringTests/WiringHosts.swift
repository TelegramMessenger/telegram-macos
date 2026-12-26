import AccountTestSupport
import AppWiring
import BuildConfig
import ColorPalette
import FeatureNavigation
import Foundation
import Localization
import LoomCompiler
import LoomCore
import LoomTelegram
import LoomUI
import PlatformServices
import Postbox
import SwiftSignalKit
import TelegramCallsCore
import TelegramContext
import TelegramCore
import TelegramEngineBackend
import TelegramHelpers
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

final class WiredAccount: AppContext<WiredShared>, AppAccountContext, LoomBackendContext, LoomUIContextProviding {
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
    func updateMessagesPrivacy(noPaidMessages: SelectivePrivacySettings, globalSettings: GlobalPrivacySettings) {}
}

final class OpenedScreen: LoomBoundLibrary {
    static var opened: [LoomScreenArguments] = []
    static var answer: Value?

    init?(_ arguments: LoomScreenArguments) {
        Self.opened.append(arguments)
        if Self.answer == nil { return nil }
    }

    func attach(_ screen: LoomScreenController) { Self.answer.map { screen.onResult?($0) } }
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

final class WiredPanels: PlatformFilePanels {
    final class Panel: PlatformPanel { func cancel() {} }
    var answer: URL?
    var willSave: () -> Void = {}
    private(set) var opened: [PlatformOpenPanelRequest] = [], saved: [String] = []

    func open(_ request: PlatformOpenPanelRequest, host: PlatformPanelHost, willPresent: ((PlatformPanel) -> Void)?, completion: @escaping (PlatformPanelResult<[URL]>) -> Void) -> PlatformPanel {
        opened.append(request)
        completion(answer.map { .chosen([$0]) } ?? .cancelled)
        return Panel()
    }

    func save(_ request: PlatformSavePanelRequest, host: PlatformPanelHost, willPresent: ((PlatformPanel) -> Void)?, completion: @escaping (PlatformPanelResult<URL>) -> Void) -> PlatformPanel {
        saved.append(request.nameFieldStringValue)
        willSave()
        completion(answer.map { .chosen($0) } ?? .cancelled)
        return Panel()
    }
}

final class WiredPasteboard: PlatformPasteboard {
    private let memory = MemoryPasteboard()
    private(set) var pictures: [PlatformImage] = []
    var filePaths: [String]? { memory.filePaths }
    var pasteboardItems: [PlatformPasteboardItem] { memory.pasteboardItems }
    var canReadImage: Bool { !pictures.isEmpty }
    var changeCount: Int { memory.changeCount }
    var types: [PlatformPasteboardType] { memory.types }
    var hasString: Bool { memory.hasString }
    func string(forType type: PlatformPasteboardType) -> String? { memory.string(forType: type) }
    func data(forType type: PlatformPasteboardType) -> Data? { memory.data(forType: type) }
    func availableType(from types: [PlatformPasteboardType]) -> PlatformPasteboardType? { memory.availableType(from: types) }
    func clearContents() -> Int { memory.clearContents() }
    func declareTypes(_ types: [PlatformPasteboardType]) -> Int { memory.declareTypes(types) }
    func addTypes(_ types: [PlatformPasteboardType]) -> Int { memory.addTypes(types) }
    func setString(_ string: String, forType type: PlatformPasteboardType) -> Bool { memory.setString(string, forType: type) }
    func setData(_ data: Data?, forType type: PlatformPasteboardType) -> Bool { memory.setData(data, forType: type) }
    func writeFileURLs(_ urls: [URL]) -> Bool { memory.writeFileURLs(urls) }
    func write(fileURLs: [URL], images: [PlatformImage]) -> Bool {
        pictures += images
        return !images.isEmpty
    }
}

private let englishTexts: Void = {
    let root = (0..<5).reduce(URL(fileURLWithPath: #filePath)) { url, _ in url.deletingLastPathComponent() }
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("wiring-english-" + UUID().uuidString)
    try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    try? FileManager.default.createSymbolicLink(at: folder.appendingPathComponent("en-catalog.lproj"), withDestinationURL: root.appendingPathComponent("Telegram-Mac/en.lproj"))
    setEnglishCatalogCopyDirectory(folder)
}()

class WiringTestCase: XCTestCase {
    let window = PortableWindow(size: CGSize(width: 900, height: 640)), panels = WiredPanels(), pasteboard = WiredPasteboard()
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
    private let presentAsk = LoomAsk.presentProvider, presentToast = LoomToast.presentProvider, compile = LoomCompilation.compile

    override class func setUp() {
        super.setUp()
        setenv("XDG_CACHE_HOME", FileManager.default.temporaryDirectory.appendingPathComponent("wiring-" + UUID().uuidString).path, 1)
        _ = englishTexts
    }

    override func setUp() {
        super.setUp()
        platform = Platform.current
        LoomPictureBackends.current = BlankInkBackend()
        Platform.install(Platform.headless(pasteboard: pasteboard, filePanels: panels))
        TelegramUtilsHooks.install(.init(isLite: { _ in false }))
        LoomCompilation.compile = { (try LoomCompiler.compile($0, prelude: $1, libraries: $2, trust: $3), [:]) }
        navigation.loadViewIfNeeded(CGRect(x: 0, y: 0, width: 520, height: 640))
        TelegramThemeHooks.install(TelegramThemeHooks(image: { _ in LoomImage(size: CGSize(width: 1, height: 1)) }, liteMode: { .standart }))
        show(dayClassicPalette)
        InputDataUIHooks.install(InputDataUIHooks(mainWindow: { [window] in window }, loomEnvironment: { [environment] _ in environment }))
        LoomAsk.presentProvider = { [unowned self] _, _, _, _, _, _, _, _ in notices += 1 }
        LoomToast.presentProvider = { [unowned self] request, _ in
            toasts.append(request.text)
            return nil
        }
        (OpenedScreen.opened, OpenedScreen.answer) = ([], nil)
    }

    override func tearDown() {
        context?.cleanup()
        (context, screens) = (nil, [])
        platform.map(Platform.install)
        (LoomAsk.presentProvider, LoomToast.presentProvider, LoomCompilation.compile) = (presentAsk, presentToast, compile)
        super.tearDown()
    }

    func show(_ palette: ColorPalette, bubbled: Bool = false, fontSize: CGFloat = 13) {
        telegramUpdateTheme(generateTheme(palette: palette, cloudTheme: nil, bubbled: bubbled, fontSize: fontSize, wallpaper: .init()), animated: false)
    }

    func folder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("wiring-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock {
            AccountManager<TelegramAccountManagerTypes>.sharedQueue.sync {}
            Postbox.sharedQueue.sync { try? FileManager.default.removeItem(at: folder) }
        }
        return folder
    }

    func account() throws -> WiredAccount {
        if let context { return context }
        let opened = WiredAccount(try OfflineAccount.open(at: folder().path), window: window, environment: environment, navigation: navigation)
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
        return LoomCall(origin: try XCTUnwrap(screen.loomView), trust: .app, token: token) { [weak self] in self?.sent.append(($0, $1)) }
    }

    func watch(_ ids: String..., asModal: Bool = false) {
        for id in ids {
            LoomScreenIndex.added[id] = LoomScreenEntry(source: .source((asModal ? "meta presentation = \"modal\"\n" : "") + "meta host = \"AppWiringTests.OpenedScreen\"\nRect()"), header: LoomScreenHeader(id: id))
            addTeardownBlock { LoomScreenIndex.added[id] = nil }
        }
    }

    func waitUntil(_ what: String, file: StaticString = #filePath, line: UInt = #line, _ condition: () -> Bool) {
        let limit = Date(timeIntervalSinceNow: 10)
        while !condition(), Date() < limit { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.01)) }
        XCTAssertTrue(condition(), what, file: file, line: line)
    }

    func settle() { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.2)) }

    func picture(width: Int = 2, height: Int = 1) throws -> LoomPixelImage {
        try XCTUnwrap(LoomPixelImage(width: width, height: height, bytesPerRow: width * 4, pixels: [UInt8](repeating: 255, count: width * height * 4)))
    }
}
