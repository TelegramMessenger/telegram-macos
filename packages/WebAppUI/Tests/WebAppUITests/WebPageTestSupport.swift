@_spi(Testing) import AccountTestSupport
import AppAnalytics
import BuildConfig
import ColorPalette
import FeatureNavigation
import InAppSettings
import InputDataUI
@testable import LockdownMode
import LoomCore
import LoomTelegram
import LoomUI
import PlatformServices
import SwiftSignalKit
import TelegramContext
import TelegramCore
@testable import TelegramEngineBackend; import LoomTelegramAPI
import TelegramTheme
import UITestSupport
import XCTest
@testable import WebAppUI

final class WebTestContext: TestAccountContext, LoomUIContextProviding {
    let testWindow: TestWindow, loomUI: LoomUIEnvironment
    var offline: OfflineAccount?
    override var account: Account { offline!.account }
    override var engine: TelegramEngine { TelegramEngine(account: account) }
    init(window: TestWindow, loomUI: LoomUIEnvironment) {
        (testWindow, self.loomUI) = (window, loomUI)
        super.init(window: window)
    }
}

class WebPageTestCase: XCTestCase {
    func openAccount(_ server: OfflineServer = OfflineServer(), peers: [EngineRawPeer] = []) throws {
        context.offline = try OfflineAccount.open(at: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).path, server: server) { $0.updatePeersInternal(peers) { $1 } }
        var hooks = LoomAppDataAccountHooks(visibility: .complete())
        hooks.hostObject = { $1.ownerScreen?.hostObject($0) }
        LoomAppData.install(libraries, backend: { [backend = LoomAppDataAccountBackend(engine: context.engine, hooks: hooks)] _, _ in backend })
    }

    private static let themeInstalled: Void = {
        Platform.current.application.setActivationPolicy(.accessory)
        TestTheme.install(glass: Platform.current.glass.enabled)
    }()

    private(set) var window: TestWindow!
    private(set) var context: WebTestContext!
    private(set) var webViews: HeadlessWebViews!
    private(set) var windows: HeadlessWindows!
    let permissions = HeadlessCapturePermissions()
    private(set) var opened: [String] = []
    private(set) var leavesApp: [Bool] = []
    private(set) var questions: [(text: String, answer: (Bool) -> Void)] = []
    private(set) var toasts: [String] = []
    private(set) var connect: ((@escaping (Value) -> Void) -> () -> Void)!
    private(set) var sent: [String] = []
    var answer: Subscriber<Never, SendWebViewDataError>?
    let bot = webPageTestBot()
    let libraries = LoomTelegramLibraries.registry()
    private var previous: PlatformServicing!
    private let suite = "WebPageTests-\(UUID().uuidString)"
    var linkKinds: [String: BrowserLinkKind] = [:]
    var view: HeadlessWebView { webViews.views.last! }

    override func setUp() {
        super.setUp()
        _ = Self.themeInstalled
        previous = Platform.current
        webViews = HeadlessWebViews()
        windows = HeadlessWindows()
        Platform.install(Platform.headless(windows: windows, webViews: webViews, capturePermissions: permissions))
        LockdownMode.defaults = UserDefaults(suiteName: suite)!
        window = TestWindow.make(CGSize(width: 420, height: 600))
        libraries.implementAction("ui.publish") { values, call in (call.origin as? PlatformHost).flatMap(LoomScreenController.owner(of:))?.onPublish?(values.first ?? .null) }
        context = WebTestContext(window: window, loomUI: LoomUIEnvironment { [libraries] in
            var environment = LoomUIContext(theme: .light, localize: { $0 })
            environment.libraries = libraries
            return environment
        })
        libraries.implementAction("ui.done") { values, call in (call.origin as? PlatformHost).flatMap(LoomScreenController.owner(of:))?.finish(values.first ?? .null) }
        InputDataUIHooks.install(mainWindow: { [unowned self] in window })
        AppActions.register(.browserClassifyLink) { [unowned self] _, url in linkKinds[url] ?? .other }
        AppActions.register(.browserOpenLink) { [unowned self] _, input in opened.append(input.0); leavesApp.append(input.2) }
        LoomAsk.presentProvider = { [unowned self] _, spec, _, _, _, _, _, reply in
            let text = if case let .record(fields) = spec { fields["text"]?.text ?? "" } else { "" }
            questions.append((text, { reply(LoomAsk.answer(button: $0 ? "ok" : "cancel", checked: false)) }))
        }
        LoomToast.presentProvider = { [unowned self] request, _ in toasts.append(request.text); return nil }
    }

    override func tearDown() {
        let id = "\(bot.id.id._internalGetInt64Value())"
        UserDefaults.standard.dictionaryRepresentation().keys.filter { $0.contains(id) }.forEach(UserDefaults.standard.removeObject)
        LoomAsk.presentProvider = nil
        LoomToast.presentProvider = nil
        AppActions.unregister(.browserClassifyLink)
        AppActions.unregister(.browserOpenLink)
        LockdownMode.defaults.removePersistentDomain(forName: suite)
        LockdownMode.defaults = .standard
        Platform.install(previous)
        LoomModals.closeAll(in: window)
        (opened, leavesApp, questions, toasts, linkKinds, connect, sent, answer) = ([], [], [], [], [:], nil, [], nil)
        super.tearDown()
    }

    func installPage() {
        BrowserHooks.webPage = { [unowned self] _, state, _ in
            connect = state
            return (key: "page", close: {}, biometry: { _ in .single(nil) }, setBiometry: { _, _ in }, attached: { _ in .single(false) }, button: { _, _ in .never() },
                    read: { _, key in .single("stored " + key) }, write: { _, _, _ in .complete() }, clear: { _ in .complete() }, canSend: { _ in .single(false) }, allow: { _ in .complete() },
                    blocked: { _ in .single(false) }, share: { _, _ in .single(true) }, invoke: { _, method, _ in method == "refused" ? .fail(.generic) : .single("{\"method\":\"\(method)\"}") }, send: { [unowned self] _, _, data in Signal { [unowned self] in sent.append(data); answer = $0; return EmptyDisposable } }, enableSensitive: {})
        }
    }

    func link(_ unique: BrowserTabData.Unique = .url("page")) -> BrowserLinkManager {
        BrowserLinkManager(context: context, window: window, unique: unique, session: nil, analyticsOrigin: nil)
    }

    func message(_ name: String, _ data: String? = nil, from url: String?, isMainFrame: Bool = true) -> PlatformWebEvent {
        let origin = url.flatMap(URL.init(string:)).flatMap { PlatformWebOrigin(scheme: $0.scheme ?? "", host: $0.host ?? "", port: $0.port) }
        var fields = ["eventName": name]
        fields["eventData"] = data
        return .message(PlatformWebMessage(body: fields, isMainFrame: isMainFrame, origin: origin))
    }

    func request(_ url: String, isLink: Bool = false, isFromMainFrame: Bool = true, target: PlatformWebNavigationRequest.Target = .mainFrame) -> PlatformWebNavigationRequest {
        PlatformWebNavigationRequest(url: URL(string: url), isLink: isLink, isFromMainFrame: isFromMainFrame, target: target)
    }

    func answerModal(_ event: String, _ values: [Value] = []) throws {
        let modal = try XCTUnwrap(LoomModals.controllers(in: window).last as? LoomScreenModal)
        _ = modal.screen.handle(event, values)
    }

    func decide(_ request: PlatformWebNavigationRequest) -> Bool? { view.ask(false) { .decide(request, $0) }.value }

    func lockdown(_ rules: [LockdownMode.Category: LockdownMode.Rule]) {
        LockdownMode.isEnabled = !rules.isEmpty
        for category in [LockdownMode.Category.links, .miniApps, .advancedWebFeatures, .riskyFiles] { LockdownMode.setRule(rules[category] ?? .allow, for: category) }
    }
}
