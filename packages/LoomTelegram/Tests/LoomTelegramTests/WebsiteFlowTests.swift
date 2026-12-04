import XCTest
import LoomCompiler
import LoomCore
import LoomTelegram

final class WebsiteFlowTests: XCTestCase {
    static let legacyBehaviour = [
        "the page loads the website once when it appears (file URLs get read access to their folder) and keeps one full-size web view through loading, loaded and failed states: testLoadsOnceOnAppearanceAndKeepsOneFullPageWebViewThroughNavigationStates",
        "the browser menu shows Open Main Page only on a subpage, then Copy Link (copies the current URL and shows Copied to Clipboard) and Reload Page: testMenuShowsHomeOnlyForSubpagesAndCopiesTheLatestDisplayedURL",
        "the browser's back, forward, reload, stop, address bar and history items drive the web view; typed addresses pass the extended link Lockdown check: testNavigationPassesBackForwardReloadStopAddressAndHistoryToWebKit",
        "Escape and window.close() go back when there is history and close the tab otherwise: testEscapeAndWebCloseGoBackIfPossibleOrReturnAResultToCloseTheTab",
        "the agent's close closes the tab; a local file enters fullscreen once loaded and closes the tab when fullscreen is exited: testAgentCloseAndLocalFileFullscreenExitCloseEvenWithBackHistory",
        "popups (target=_blank) open TON sites in a new tab behind the baseline link Lockdown check and other links through Telegram's link handler: testPopupRoutesTONAndStandardLinksThroughTheBrowserPolicy",
        "a main-frame oauth_request answers oauth_supported, then asks Telegram to authorize the URL for the page origin, showing the login widget when needed: testMainFrameOAuthAcknowledgesMissingOrMalformedDataAndSubmitsTheRequestToTelegram",
        "an accepted authorization sends oauth_result_confirmed with result_url when there is one, a refusal or a cancelled widget sends oauth_result_failed: testOAuthAcceptedWithOrWithoutURLAndFailureUseTheWebsiteProtocol",
    ]

    func testLoadsOnceOnAppearanceAndKeepsOneFullPageWebViewThroughNavigationStates() throws {
        let flow = try Flow()
        XCTAssertEqual(flow.document.meta["analytics"], .string("browser.tonsite"))
        XCTAssertEqual(flow.document.meta["background"], .string("clear"))
        XCTAssertNil(flow.document.meta["presentation"])
        let webView = flow.webView
        XCTAssertEqual(webView.kind, .media)
        XCTAssertEqual(webView.style.id, "website")
        XCTAssertEqual(webView.style.image, "website:page")
        LayoutEngine(measurer: FixedMeasurer()).layout(flow.runtime.root, in: CGSize(width: 400, height: 600))
        XCTAssertEqual(webView.frame, CGRect(x: 0, y: 0, width: 400, height: 600))

        flow.send("appear")
        flow.send("reappear", expected: false)
        XCTAssertEqual(flow.calls, [Call("website.load")])

        for state in [Self.loading, Self.loaded, Self.failure, Self.loaded] {
            flow.update(state)
            XCTAssertEqual(flow.runtime.value(of: "page"), state)
            XCTAssertTrue(flow.webView === webView)
        }
    }

    func testMenuShowsHomeOnlyForSubpagesAndCopiesTheLatestDisplayedURL() throws {
        let flow = try Flow()
        flow.update(Self.loading)
        flow.send("menuRequested")
        XCTAssertEqual(flow.menu.map(\.reply), [.string("copy"), .string("reload")])
        flow.send("menuPicked", [.string("home")])
        XCTAssertTrue(flow.calls.isEmpty)

        flow.update(Self.loaded)
        flow.send("menuRequested")
        XCTAssertEqual(flow.menu.map(\.reply), [.string("home"), .string("copy"), .string("reload")])
        XCTAssertEqual(flow.menu.map(\.title), ["Open Main Page", "Copy Link", "Reload Page"])
        XCTAssertEqual(flow.menu.map(\.icon), ["menu_folder_home", "menu_copy", "menu_reload"])
        flow.update(Self.failure)
        flow.pick("home")
        flow.pick("copy")
        flow.pick("reload")
        XCTAssertEqual(flow.calls, [
            Call("website.navigate", [.string("address"), .string("tonsite://example.ton")]),
            Call("website.copyLink", [.string("tonsite://example.ton/unavailable")]),
            Call("ui.toast", [.string("Copied to Clipboard")]),
            Call("website.navigate", [.string("reload"), .null]),
        ])
        XCTAssertEqual(flow.runtime.value(of: "page"), Self.failure)
    }

    func testNavigationPassesBackForwardReloadStopAddressAndHistoryToWebKit() throws {
        let flow = try Flow()
        flow.update(Self.loaded)
        flow.send("back")
        flow.send("forward")
        flow.send("reload")
        flow.send("stop")
        flow.send("address", [.string("example.ton/path")])
        flow.send("history", [.bool(false), .int(0)])
        flow.send("history", [.bool(true), .int(1)])
        XCTAssertEqual(flow.calls, [
            Call("website.navigate", [.string("back"), .null]),
            Call("website.navigate", [.string("forward"), .null]),
            Call("website.navigate", [.string("reload"), .null]),
            Call("website.navigate", [.string("stop"), .null]),
            Call("website.navigate", [.string("address"), .string("example.ton/path")]),
            Call("website.navigate", [.string("backHistory"), .int(0)]),
            Call("website.navigate", [.string("forwardHistory"), .int(1)]),
        ])
    }

    func testEscapeAndWebCloseGoBackIfPossibleOrReturnAResultToCloseTheTab() throws {
        let flow = try Flow()
        flow.update(Self.loaded)
        flow.send("escape")
        flow.send("webClosed")
        flow.send("key", [.string("tab")], expected: false)
        XCTAssertEqual(flow.calls, [
            Call("website.navigate", [.string("back"), .null]),
            Call("website.navigate", [.string("back"), .null]),
        ])

        flow.update(Self.loading)
        flow.send("escape")
        flow.send("webClosed")
        XCTAssertEqual(Array(flow.calls.suffix(2)), [Call("ui.done"), Call("ui.done")])
    }

    func testAgentCloseAndLocalFileFullscreenExitCloseEvenWithBackHistory() throws {
        let flow = try Flow()
        flow.update(Self.loaded)
        flow.send("agentClose")
        flow.send("fileLoaded")
        flow.send("fullscreenExited")
        XCTAssertEqual(flow.calls, [Call("ui.done"), Call("website.enterFullscreen"), Call("ui.done")])
    }

    func testPopupRoutesTONAndStandardLinksThroughTheBrowserPolicy() throws {
        let flow = try Flow()
        let urls = ["tonsite://example.ton", "https://example.com", "tg://resolve?domain=telegram"]
        for url in urls {
            flow.send("popup", [.string(url)])
        }
        XCTAssertEqual(flow.calls, urls.map { Call("website.openPopup", [.string($0)]) })
    }

    func testMainFrameOAuthAcknowledgesMissingOrMalformedDataAndSubmitsTheRequestToTelegram() throws {
        let flow = try Flow()
        let invalid = "malformed"
        let valid = #"{"url":"https://example.com/login"}"#
        flow.send("oauthRequest", [.string("")])
        flow.send("oauthRequest", [.string(invalid)])
        flow.send("oauthRequest", [.string(valid)])
        flow.send("unknownWebEvent", expected: false)
        let supported = Call("website.oauthReply", [.string("oauth_supported"), .null])
        XCTAssertEqual(flow.calls, [
            supported, supported, Call("website.authorize", [.string(invalid)]),
            supported, Call("website.authorize", [.string(valid)]),
        ])
    }

    func testOAuthAcceptedWithOrWithoutURLAndFailureUseTheWebsiteProtocol() throws {
        let flow = try Flow()
        let url = Value.string("https://example.com/authorized")
        flow.send("oauthResult", [.bool(true), url])
        flow.send("oauthResult", [.bool(true), .null])
        flow.send("oauthResult", [.bool(false), url])
        XCTAssertEqual(flow.calls, [
            Call("website.oauthReply", [.string("oauth_result_confirmed"), url]),
            Call("website.oauthReply", [.string("oauth_result_confirmed"), .null]),
            Call("website.oauthReply", [.string("oauth_result_failed"), .null]),
        ])
    }

    private struct Call: Equatable {
        let name: String
        let args: [Value]

        init(_ name: String, _ args: [Value] = []) {
            self.name = name
            self.args = args
        }
    }

    private final class Flow {
        let document: Document
        let runtime: LoomRuntime
        private let capture: Capture

        private final class Capture {
            var calls: [Call] = []
            var push: ((Value) -> Void)?
        }

        var calls: [Call] { capture.calls }
        var menu: [LoomMenuItem] { LoomMenuItem.parse(runtime.value(of: "menu") ?? .null) }
        var webView: Element { runtime.root }

        init() throws {
            let capture = Capture()
            self.capture = capture
            let registry = LoomTelegramLibraries.registry()
            registry.implementSource("website.state") { _, _, update in
                capture.push = update
                return { capture.push = nil }
            }
            for name in ["website.load", "website.navigate", "website.copyLink", "website.openPopup", "website.enterFullscreen",
                         "website.authorize", "website.oauthReply", "ui.toast", "ui.done"] {
                registry.implementAction(name) { args, _ in capture.calls.append(Call(name, args)) }
            }
            var packages = URL(fileURLWithPath: #filePath)
            for _ in 0..<4 { packages.deleteLastPathComponent() }
            let source = try String(contentsOf: packages.appendingPathComponent("WebAppUI/Sources/WebAppUI/Loom/webapp.website.loom"), encoding: .utf8)
            document = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: registry, trust: .app).encoded())
            let environment = DefaultEnvironment(strings: [
                "WebBrowser.OpenMainPage": "Open Main Page",
                "Modal.CopyLink": "Copy Link",
                "WebApp.Reload": "Reload Page",
                "Share.Link.Copied": "Copied to Clipboard",
            ])
            runtime = LoomRuntime(document: document, environment: environment, initialState: [:], libraries: registry, trust: .app)
            runtime.activateSources()
            _ = runtime.flush()
        }

        func update(_ state: Value) {
            capture.push?(state)
            _ = runtime.flush()
        }

        func send(_ event: String, _ args: [Value] = [], expected: Bool = true, file: StaticString = #filePath, line: UInt = #line) {
            XCTAssertEqual(runtime.handle(event, args), expected, file: file, line: line)
            _ = runtime.flush()
        }

        func pick(_ id: String) {
            if let item = menu.first(where: { $0.reply == .string(id) }) {
                send("menuPicked", [item.reply])
            } else {
                XCTFail("Missing menu item \(id)")
            }
        }
    }

    private static let loading = Value.record([
        "title": .string("example.ton"), "url": .string("tonsite://example.ton"), "mainPage": .string(""),
        "estimatedProgress": .double(0), "isSecure": .bool(false), "canGoBack": .bool(false),
        "canGoForward": .bool(false), "backList": .list([]), "forwardList": .list([]), "error": .string(""),
    ])

    private static let loaded = Value.record([
        "title": .string("Documentation"), "url": .string("tonsite://example.ton/docs"), "mainPage": .string("tonsite://example.ton"),
        "estimatedProgress": .double(1), "isSecure": .bool(true), "canGoBack": .bool(true),
        "canGoForward": .bool(true),
        "backList": .list([.record(["title": .string("Home"), "url": .string("tonsite://example.ton")])]),
        "forwardList": .list([.record(["title": .string("FAQ"), "url": .string("tonsite://example.ton/faq")])]),
        "error": .string(""),
    ])

    private static let failure = Value.record([
        "title": .string("example.ton"), "url": .string("tonsite://example.ton/unavailable"), "mainPage": .string("tonsite://example.ton"),
        "estimatedProgress": .double(0.2), "isSecure": .bool(false), "canGoBack": .bool(true),
        "canGoForward": .bool(false), "backList": .list([]), "forwardList": .list([]), "error": .string("generic"),
    ])
}
