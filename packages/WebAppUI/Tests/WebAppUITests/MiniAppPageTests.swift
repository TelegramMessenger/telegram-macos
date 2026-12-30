import AccountTestSupport
import AppAnalytics
import FeatureNavigation
import InAppSettings
import InputDataUI
@testable import LockdownMode
import LoomCore
import LoomTelegramAPI
import NetworkPrimitives
import PlatformServices
import SwiftSignalKit
import TelegramCore
import XCTest
@testable import WebAppUI

private final class RecordingServer: OfflineServer {
    let sent = Atomic<[Data]>(value: [])
    override func add(_ request: NetworkEngineRequest) -> Disposable { _ = sent.modify { $0 + [request.payload] }; return EmptyDisposable }
}

final class MiniAppPageTests: WebPageTestCase {
    private var disconnect: (() -> Void)?
    private var states: [Value] = []
    private var page: BrowserPage?
    private let launch = "https://shop.example/app#tgWebAppData=secret"

    override func tearDown() {
        disconnect?()
        (page, disconnect, states) = (nil, nil, [])
        super.tearDown()
    }

    private func open(sameOrigin: Bool = false, simple: Bool = false, store: PlatformWebStore = .shared, serve: Bool = true) throws {
        if context.offline == nil { try openAccount() }
        let data = WebpageModalBotData(bot: .user(bot), buttonText: "", keepAliveSignal: nil, sameOrigin: sameOrigin)
        let surface = try XCTUnwrap(WebpageSurface.make(context: context, url: launch, title: "Shop", requestData: simple ? .simple(url: launch, botdata: data, source: .generic) : .normal(url: launch, botdata: data), browser: link(), store: { store }, backend: pageBackend))
        page = surface.page
        surface.page.connect { [unowned self] in states.append($0) }
        disconnect = { surface.page.disconnect() }
        if serve { view.serve(); view.send(.window(window)) }
    }

    private func press() throws { try window.press(at: CGPoint(x: 20, y: 20)) }

    private func replies(_ name: String) -> [String] { view.scripts.filter { $0.contains("receiveEvent(\"\(name)\"") } }
    private func current(_ key: String) -> Value? { if case let .record(fields)? = states.last { return fields[key] } else { return nil } }

    func testInstallingABotAsksFirstAndCancelSendsNothing() throws {
        let server = RecordingServer(), make = AlertsLoomScreens.makeAlert, look = AlertsLoomScreens.environment
        var alert: ModalAlertRequest?, menu = BrowserAttachMenu()
        AlertsLoomScreens.makeAlert = { alert = $0; return nil }
        AlertsLoomScreens.environment = { [context] _ in context?.loomUI }
        defer { (AlertsLoomScreens.makeAlert, AlertsLoomScreens.environment) = (make, look) }
        try openAccount(server, peers: [bot])
        menu.isInstalled = false
        for agrees in [false, true] {
            confirmWebBot(AttachMenuBot(peer: .user(bot), shortName: "Shop", icons: [:], peerTypes: [], flags: []), joins: true, context: context, analyticsContext: Analytics.shared.unresolvedContext()) {
                _ = menu.start(install: true)
                _ = $0.start()
            }
            if agrees { alert?.completion(ModalAlertResult()) } else { alert?.cancel() }
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 1))
            XCTAssertEqual(menu.item, agrees ? "none" : "install")
            XCTAssertEqual(server.sent.with { $0.contains { $0.range(of: Data([0x69, 0x9d, 0xf5, 0x69])) != nil } }, agrees)
        }
    }

    func testThePageIsSetUpForMiniApps() throws {
        try open(store: .profile(UUID(uuidString: "00000000-0000-0000-0000-000000000001")!), serve: false)
        XCTAssertEqual(view.setup.store, .profile(UUID(uuidString: "00000000-0000-0000-0000-000000000001")!))
        XCTAssertTrue(view.setup.isTransparent)
        XCTAssertEqual(view.setup.scripts.map(\.mainFrameOnly), [true, true])
        XCTAssertEqual(view.setup.scripts.map(\.time), [.documentStart, .documentEnd])
        XCTAssertEqual(view.actions, [.load(PlatformWebRequest(URL(string: launch)!))])
        lockdown([.advancedWebFeatures: .never])
        try open(store: .profile(UUID()), serve: false)
        XCTAssertEqual(view.setup.store, .ephemeral)
        XCTAssertTrue(view.setup.isLockedDown)
    }

    func testAPrivilegedEventNeedsItsTrustedSenderOnTheCurrentPage() throws {
        try open()
        let event = "web_app_device_storage_get_key", data = "{\"req_id\":\"1\",\"key\":\"a\"}"
        view.send(message(event, data, from: "https://shop.example"))
        XCTAssertEqual(replies("device_storage_key_received").count, 1)
        for (origin, isMainFrame) in [("https://other.example", true), (nil, true), ("https://shop.example:8443", true), ("http://shop.example", true), ("https://shop.example", false)] {
            view.send(message(event, data, from: origin, isMainFrame: isMainFrame))
        }
        XCTAssertEqual(replies("device_storage_key_received").count, 1)
        XCTAssertEqual(replies("device_storage_failed").count, 3)
        view.load(PlatformWebRequest(URL(string: "https://other.example/")!))
        view.send(message(event, data, from: "https://shop.example"))
        view.send(message("web_app_request_phone", from: "https://shop.example"))
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))
        XCTAssertEqual(replies("device_storage_key_received").count, 1)
        XCTAssertEqual(questions.count, 0)
    }

    func testOnlyTheServersRedirectToTheWwwTwinAddsATrustedOrigin() throws {
        let data = "{\"req_id\":\"1\",\"key\":\"a\"}", twin = URL(string: "https://www.shop.example/app")!
        try open(serve: false)
        view.serve(redirects: [twin])
        view.send(.window(window))
        view.send(message("web_app_device_storage_get_key", data, from: "https://www.shop.example"))
        XCTAssertEqual(replies("device_storage_key_received").count, 1)
        for isLoaded in [true, false] {
            try open(serve: isLoaded)
            view.serve(twin)
            view.send(.window(window))
            view.send(message("web_app_device_storage_get_key", data, from: "https://www.shop.example"))
            XCTAssertEqual(replies("device_storage_key_received").count, 0)
        }
    }

    func testAFailedFirstLoadCanBeRepeatedAndStillFollowsItsRedirect() throws {
        let twin = URL(string: "https://www.shop.example/app")!
        try open(serve: false)
        view.serve(error: .other)
        XCTAssertEqual(current("inProgress"), .bool(false))
        page?.reloadPage()
        XCTAssertEqual(view.actions.filter { $0 == .load(PlatformWebRequest(URL(string: launch)!)) }.count, 2)
        view.serve(redirects: [twin])
        view.send(.window(window))
        view.send(message("web_app_device_storage_get_key", "{\"req_id\":\"1\",\"key\":\"a\"}", from: "https://www.shop.example"))
        XCTAssertEqual(replies("device_storage_key_received").count, 1)
        page?.reloadPage()
        XCTAssertEqual(view.actions.last { $0 == .reload }, .reload)
    }

    func testMalformedMessagesChangeNothing() throws {
        try open()
        try press()
        let scripts = view.scripts.count, count = states.count
        for body in [nil, 7, "web_app_close", ["web_app_close"], [["eventName": "web_app_close"]], ["eventName": 7], ["eventName": ["web_app_close"]], ["eventData": "{\"is_visible\":true}"]] as [Any?] {
            view.send(.message(PlatformWebMessage(body: body, isMainFrame: true, origin: PlatformWebOrigin(scheme: "https", host: "shop.example", port: nil))))
        }
        for name in ["", "unknown", "web_app_open_popup", "web_app_open_link", "web_app_open_tg_link", "web_app_open_invoice", "web_app_setup_back_button", "web_app_setup_settings_button",
                     "web_app_set_background_color", "web_app_set_header_color", "web_app_set_bottom_bar_color", "web_app_device_storage_save_key", "web_app_device_storage_get_key", "web_app_device_storage_clear",
                     "web_app_secure_storage_save_key", "web_app_secure_storage_get_key", "web_app_secure_storage_clear", "web_app_secure_storage_restore_key", "web_app_invoke_custom_method", "web_app_biometry_update_token",
                     "web_app_request_file_download", "web_app_share_to_story", "web_app_send_prepared_message", "web_app_request_chat", "web_app_read_text_from_clipboard", "web_app_verify_age", "web_app_data_send", "web_app_switch_inline_query"] {
            for data in [nil, "", "null", "[]", "7", "\"text\"", "{", "{\"req_id\":7,\"url\":{},\"slug\":[],\"is_visible\":\"yes\",\"color\":1,\"color_key\":[],\"buttons\":{},\"query\":null,\"id\":{},\"key\":7,\"token\":7,\"method\":7,\"path_full\":[],\"file_name\":7,\"media_url\":7}", String(repeating: "[", count: 600)] as [String?] {
                view.send(message(name, data, from: "https://shop.example"))
                if name == "web_app_open_link" { try press() }
            }
        }
        XCTAssertEqual(view.scripts.count, scripts)
        XCTAssertEqual(opened, [])
        XCTAssertEqual(questions.count, 0)
        XCTAssertEqual(sent, [])
        XCTAssertGreaterThanOrEqual(states.count, count)
    }

    func testNavigationTableOfMiniApps() throws {
        try open()
        linkKinds["tc://connect"] = .tonConnect
        XCTAssertEqual(decide(request("tg://resolve")), false)
        XCTAssertEqual(opened, [])
        XCTAssertEqual(decide(request("tc://connect")), false)
        XCTAssertEqual(opened, ["tc://connect"])
        XCTAssertEqual(decide(request("mailto:a@b.example")), false)
        XCTAssertEqual(opened.count, 1)
        try press()
        XCTAssertEqual(decide(request("tg://resolve")), false)
        XCTAssertEqual(decide(request("TG://resolve")), false)
        XCTAssertEqual(opened.count, 1)
        XCTAssertEqual(decide(request("mailto:a@b.example")), false)
        XCTAssertEqual(opened.last, "mailto:a@b.example")
        XCTAssertEqual(decide(request("mailto:a@b.example", target: .subframe)), true)
        XCTAssertEqual(decide(request("mailto:a@b.example", isFromMainFrame: false)), true)
        XCTAssertEqual(decide(request("https://other.example/page")), true)
        XCTAssertEqual(decide(request("https://shop.example/next", isLink: true)), true)
        XCTAssertEqual(decide(request("https://other.example/page", isLink: true)), false)
        XCTAssertEqual(decide(request("TG://resolve?domain=foo", isLink: true, target: .newWindow)), true)
        XCTAssertEqual(opened.last, "https://other.example/page")
        view.serve(URL(string: "about:blank")!)
        XCTAssertEqual(decide(request("about:blank", isLink: true)), false)
        view.serve(URL(string: "https://www.shop.example/app")!)
        XCTAssertEqual(decide(request("https://shop.example/next", isLink: true)), false)
        lockdown([.links: .never])
        XCTAssertEqual(decide(request("https://www.shop.example/next", isLink: true)), false)
        XCTAssertEqual(decide(request("https://www.shop.example/next", isLink: true, target: .newWindow)), true)
        lockdown([.miniApps: .never])
        XCTAssertEqual(decide(request("https://shop.example/next")), false)
    }

    func testARedirectIntoTelegramIsStoppedAndThePageStays() throws {
        try open()
        view.serve(URL(string: "https://shop.example/pay")!, redirects: [URL(string: "tg://resolve")!])
        XCTAssertEqual(view.url?.absoluteString, launch)
        XCTAssertEqual(opened, [])
        XCTAssertEqual(current("inProgress"), .bool(false))
    }

    func testNewWindowsOpenInTheAppOnly() throws {
        try open()
        view.send(.newWindow(URL(string: "tg://resolve")!))
        view.send(.newWindow(URL(string: "TG://resolve")!))
        view.send(.newWindow(URL(string: "https://other.example/")!))
        XCTAssertEqual(opened, ["https://other.example/"])
        XCTAssertEqual(webViews.views.count, 1)
    }

    func testPageDialogsAreAnsweredOnceAndNeverWithoutAWindow() throws {
        try open()
        let confirm = view.ask(false) { .confirm("Sure?", $0) }
        XCTAssertNil(confirm.value)
        XCTAssertEqual(questions.last?.text, "Sure?")
        questions.last?.answer(true)
        questions.last?.answer(false)
        XCTAssertEqual(confirm.value, true)
        let refused = view.ask(true) { .confirm("Really?", $0) }, alert = view.ask(()) { .alert("Done", $0) }
        XCTAssertNil(alert.value)
        questions.suffix(2).forEach { $0.answer(false) }
        XCTAssertEqual(refused.value, false)
        XCTAssertNotNil(alert.value)
        var files: ([String]?) -> Void = { _ in }, options: (Bool, Bool)?
        let previous = FeatureFilePanelsHooks.presentFilePanel
        defer { FeatureFilePanelsHooks.presentFilePanel = previous }
        FeatureFilePanelsHooks.presentFilePanel = { _, multiple, folders, _, _, _, _, completion in (options, files) = ((multiple, folders), completion) }
        let chosen = view.ask(nil) { .chooseFiles(multiple: true, folders: false, $0) }
        XCTAssertTrue(options?.0 == true && options?.1 == false)
        files(["/tmp/a.txt"])
        XCTAssertEqual(chosen.value, [URL(fileURLWithPath: "/tmp/a.txt")])
    }

    func testCameraAccessNeedsTheSystemAndAnAnswerThatIsRemembered() throws {
        try open()
        func ask(_ kind: PlatformWebCapture) -> HeadlessWebAnswer<PlatformWebCaptureAnswer> {
            defer { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05)) }
            return view.ask(.ask) { .capture(kind, $0) }
        }
        XCTAssertEqual(ask(.camera).value, .deny)
        XCTAssertEqual(questions.count, 0)
        permissions.statuses = [.video: .granted]
        let refused = ask(.camera)
        XCTAssertNil(refused.value)
        questions.last?.answer(false)
        XCTAssertEqual(refused.value, .deny)
        let allowed = ask(.camera)
        questions.last?.answer(true)
        XCTAssertEqual(allowed.value, .allow)
        XCTAssertEqual(questions.count, 2)
        XCTAssertEqual(ask(.camera).value, .allow)
        XCTAssertEqual(ask(.cameraAndMicrophone).value, .deny)
        XCTAssertEqual(questions.count, 2)
        AccountPreferences(context.account.id.int64).allowBotAccessTo(1, peerId: bot.id, accountId: context.peerId)
        XCTAssertEqual(ask(.microphone).value, .allow)
    }

    func testAPrivateAnswerIsNotSentToThePageThatReplacedTheMiniApp() throws {
        try open()
        view.send(message("web_app_request_phone", from: "https://shop.example"))
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))
        view.load(PlatformWebRequest(URL(string: "https://other.example/")!))
        questions.last?.answer(true)
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))
        XCTAssertEqual(questions.count, 1)
        XCTAssertEqual(replies("phone_requested").count, 0)
    }

    func testALinkTellsWhetherItLeavesTheApp() throws {
        try open()
        for url in ["https://example.org/a", "mailto:a@b.example"] {
            try press()
            view.send(message("web_app_open_link", "{\"url\":\"\(url)\"}", from: "https://shop.example"))
        }
        XCTAssertEqual(leavesApp, [false, true])
    }

    func testAYesDoesNotCountOnceMiniAppsAreForbidden() throws {
        try open()
        InputDataUIHooks.install(mainWindow: { [unowned self] in window }, loomEnvironment: { [unowned self] _ in context.loomUI })
        for (rule, expected) in [(LockdownMode.Rule.allow, true), (.never, false)] {
            lockdown([.links: .ask])
            let link = view.ask(false) { .decide(self.request("https://shop.example/next", isLink: true), $0) }
            XCTAssertNil(link.value)
            LockdownMode.setRule(rule, for: .miniApps)
            try answerModal("dissolved")
            XCTAssertEqual(link.value, expected)
        }
    }

    func testAPopupAnswersWithItsButton() throws {
        try open()
        view.send(message("web_app_open_popup", "{\"message\":\"M\",\"buttons\":[{\"id\":\"a\",\"type\":\"ok\"},{\"id\":\"b\",\"type\":\"cancel\"}]}", from: "https://shop.example"))
        try answerModal("pick", [.int(1)])
        XCTAssertEqual(replies("popup_closed").map { $0.contains("\"button_id\":\"b\"") }, [true])
    }

    func testANewPageForgetsTheLastPress() throws {
        try open()
        func answers() -> Int {
            view.send(message("web_app_set_emoji_status", "{}", from: "https://shop.example"))
            return replies("emoji_status_failed").count
        }
        XCTAssertEqual(answers(), 0)
        try press()
        XCTAssertEqual(answers(), 1)
        view.send(.started)
        XCTAssertEqual(answers(), 1)
    }

    func testMissingFeaturesAreAnsweredAndTheScannerCloses() throws {
        try open()
        for (request, answer) in [("web_app_check_home_screen", "home_screen_checked"), ("web_app_add_to_home_screen", "home_screen_failed"), ("web_app_start_accelerometer", "accelerometer_failed"),
                                  ("web_app_start_gyroscope", "gyroscope_failed"), ("web_app_start_device_orientation", "device_orientation_failed"), ("web_app_open_scan_qr_popup", "scan_qr_popup_closed")] {
            view.send(message(request, from: "https://shop.example"))
            XCTAssertEqual(replies(answer).count, 1, request)
        }
    }

    func testARefusedCustomMethodIsAnsweredWithAnError() throws {
        try open()
        for method in ["getStorageKeys", "refused"] {
            view.send(message("web_app_invoke_custom_method", "{\"req_id\":\"\(method)\",\"method\":\"\(method)\",\"params\":{}}", from: "https://shop.example"))
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))
        }
        XCTAssertEqual(replies("custom_method_invoked").map { $0.contains("\"error\":\"UNKNOWN_ERROR\"") }, [false, true])
        XCTAssertEqual(replies("custom_method_invoked").last?.contains("\"req_id\":\"refused\""), true)
    }

    func testAHiddenPageIsToldSoUntilItShowsAgain() throws {
        try open()
        XCTAssertEqual(replies("visibility_changed"), [])
        view.send(.window(nil))
        view.send(.window(window))
        windows.update(window) { $0.isMinimized = true }
        windows.update(window) { $0.isMinimized = false }
        XCTAssertEqual(replies("visibility_changed").map { $0.contains("true") }, [false, true, false, true])
    }

    func testClosingStopsMessagesQuestionsAndNavigation() throws {
        try open()
        let last = view
        let confirm = last.ask(false) { .confirm("Later?", $0) }
        disconnect?()
        XCTAssertEqual(last.actions.last, .close)
        let scripts = last.scripts.count, count = states.count
        XCTAssertFalse(last.send(message("web_app_close", from: "https://shop.example")))
        XCTAssertEqual(last.ask(false) { .decide(self.request("https://shop.example"), $0) }.value, false)
        XCTAssertEqual(last.ask(.ask) { .capture(.camera, $0) }.value, .ask)
        questions.last?.answer(true)
        XCTAssertEqual(confirm.value, true)
        page?.reloadPage()
        XCTAssertEqual(last.scripts.count, scripts)
        XCTAssertEqual(states.count, count)
        XCTAssertEqual(page?.findTarget?.isPageFindAvailable, false)
    }

    func testLockdownStopsTheMessagesOfAnOpenMiniApp() throws {
        try open()
        lockdown([.miniApps: .never])
        view.send(message("web_app_device_storage_get_key", "{\"req_id\":\"1\",\"key\":\"a\"}", from: "https://shop.example"))
        XCTAssertEqual(replies("device_storage_key_received") + replies("device_storage_failed"), [])
    }

    func testEscapeBelongsToTheMiniAppUntilItCloses() throws {
        try open()
        XCTAssertEqual(try window.pressEscape(), .invoked)
        disconnect?()
        XCTAssertEqual(try window.pressEscape(), .invokeNext)
    }

    func testWindowSizeAndProgressReachThePageAndTheDocument() throws {
        try open()
        view.send(.progress(0.4))
        XCTAssertEqual(current("estimatedProgress"), .double(0.4))
        let before = replies("safe_area_changed").count
        view.send(.resized)
        XCTAssertEqual(replies("safe_area_changed").count, before + 1)
        XCTAssertGreaterThan(replies("theme_changed").count, 0)
        let themes = replies("theme_changed").count
        view.send(.window(nil))
        view.send(.window(window))
        XCTAssertEqual(replies("theme_changed").count > themes, true)
    }

    func testTheAssistantUsesTheSamePage() throws {
        try open()
        let info = try XCTUnwrap(MiniAppAgentBridge.list().last)
        XCTAssertEqual(info.url, launch)
        view.callResult = .success("[1]")
        var answer: (Any?, String?)?
        MiniAppAgentBridge.evaluate(info.id, body: "return 1", arguments: [:], pageWorld: false) { answer = ($0, $1) }
        XCTAssertEqual(answer?.0 as? String, "[1]")
        XCTAssertEqual(view.actions.last, .call("return 1", isolated: true))
        view.callResult = .failure(PlatformWebScriptError("ReferenceError"))
        MiniAppAgentBridge.evaluate(info.id, body: "x", arguments: [:], pageWorld: true) { answer = ($0, $1) }
        XCTAssertEqual(answer?.1, "ReferenceError")
        XCTAssertEqual(view.actions.last, .call("x", isolated: false))
        disconnect?()
        MiniAppAgentBridge.evaluate(info.id, body: "x", arguments: [:], pageWorld: true) { answer = ($0, $1) }
        XCTAssertEqual(answer?.1, "That mini app is closed.")
    }

    func testPageBackendAnswersOwnWebAppPageSession() throws {
        try openAccount()
        let backend = try XCTUnwrap(accountBackend), call = LoomCall(trust: .app) { _, _ in }
        let data = WebpageModalBotData(bot: .user(bot), buttonText: "", keepAliveSignal: nil, sameOrigin: false)
        let surface = try XCTUnwrap(WebpageSurface.make(context: context, url: launch, title: "Shop", requestData: .normal(url: launch, botdata: data), browser: link(), store: { .shared }, backend: pageBackend))
        XCTAssertNil(surface.page.observe(try XCTUnwrap(LoomReadRequest(.webAppPage, ["other"])), call, backend) { _ in })
        var emitted: Value?
        let stop = try XCTUnwrap(surface.page.observe(try XCTUnwrap(LoomReadRequest(.webAppPage, [.string(surface.key)])), call, backend) { emitted = $0.value })
        if case let .record(fields)? = emitted {
            XCTAssertEqual(fields["title"], .string("Shop"))
            XCTAssertEqual(fields["inProgress"], .bool(true))
        } else {
            XCTFail("Expected page state record")
        }
        let observed = view
        stop()
        XCTAssertTrue(observed.isClosed)
    }
}
