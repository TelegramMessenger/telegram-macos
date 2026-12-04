import LoomCompiler
import LoomCore
import LoomTelegram
import XCTest

// Legacy behaviour (S-223):
// - Selection mode (codes offered and not yet chosen/verified) shows only the close button, account button, code buttons and Cancel; no Log In
// - Normal mode shows the bot avatar, "Log in to <domain or app name>", the phone or generic permission text, device and IP rows only when client data exists, and Cancel + Log In
// - Display name is the app name (or "unverified app") for app logins, otherwise the domain
// - Allow messages switch appears only when write access is requested, starts off, toggles, and is sent as allowWriteAccess
// - Account button appears only with more than one account; its menu marks the selected account and picking one switches account
// - Switching account re-requests the login prompt (requestMessageActionUrlAuth) on that account and replaces domain, bot, client, flags and codes, clearing the chosen code
// - Accounts load once; the hinted user's account is preselected and its prompt is re-requested when it is not the presenting account
// - Code buttons show animated emoji when available and are disabled once a code is chosen
// - Choosing a code with showMatchCodesFirst on a URL login calls checkUrlAuthMatchCode; true unlocks the login prompt, false closes and reports failed without a toast
// - Choosing a code otherwise just leaves the selection step, and the code is sent with the login
// - Log In with a phone request asks for phone consent; Allow logs in sharing the phone, Deny logs in without it; no phone request logs in directly
// - Login calls acceptMessageActionUrlAuth on the selected account under modal progress (cancellable)
// - Accepted: closes, then reports accepted(url) to the caller, or opens the redirect URL, or shows the "logged in" toast ("no phone" variant when the phone was requested but denied)
// - Failed or error: closes, then reports failed to the caller or shows the "try again" toast
// - Cancel declines the URL login (declineUrlAuth) on the selected account, reports cancelled and closes; message-button logins have no URL to decline
// - The close button closes without declining and without reporting a result
// - Analytics screen switches between auth.website_login.match_code and auth.website_login with the selection step

final class LoginWidgetConfirmationFlowTests: XCTestCase {
    private final class Calls {
        var requests: [Value] = []
        var cancelled: [Value] = []
        var accounts: [[Value]] = []
        var consent: [[Value]] = []
        var declines: [Value] = []
        var analytics: [Value] = []
        var results: [Value] = []
        var links: [Value] = []
        var alerts: [Value] = []
    }

    private func prompt(phone: Bool = false, write: Bool = true, codes: [String]? = nil, codeFirst: Bool = false, domain: String = "example.com") -> Value {
        .record([
            "domain": .string(domain), "bot": .string("Example Bot"), "avatar": .string("peer:101"), "client": .null,
            "phone": .bool(phone), "write": .bool(write), "codes": codes.map { .list($0.map(Value.string)) } ?? .null,
            "codeFirst": .bool(codeFirst),
        ])
    }

    private func screen(_ calls: Calls, prompt: Value, preferred: String = "a", urlAuth: Bool = true, reportsResult: Bool = true) throws -> LoomRuntime {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let path = "AuthUI/Sources/AuthUI/Loom/auth.loginwidget.loom"
        let source = try String(contentsOf: root.appendingPathComponent(path), encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        libraries.implementSource("loginWidget.accounts") { _, _, update in
            update(.record([
                "preferred": .string(preferred),
                "items": .list(["a", "b", "c"].map { .record(["id": .string($0), "name": .string($0), "avatar": .string("account:\($0)")]) }),
            ]))
            return {}
        }
        libraries.implementSource("loginWidget.emoji") { args, _, update in
            let emoji: Value = .record(["image": .string("loginWidgetEmoji:22"), "width": .int(20), "height": .int(20), "x": .int(0), "y": .int(0), "layoutWidth": .int(20), "layoutHeight": .int(20)])
            update(.record(args[0].asList?.contains(.string("2️⃣")) == true ? ["2️⃣": emoji] : [:]))
            return {}
        }
        libraries.implementSource("loginWidget.operation") { args, _, _ in
            let request = args[1]
            guard request != .null else { return {} }
            calls.requests.append(request)
            return { calls.cancelled.append(request) }
        }
        libraries.implement("loginWidget.permissionSpans") { args in
            XCTAssertEqual(args[1], "Permission for [bot-marker]().")
            return .list([.record(["text": args[0], "color": .string("link")])])
        }
        libraries.implementAction("loginWidget.chooseAccount") { args, _ in calls.accounts.append(args) }
        libraries.implementAction("loginWidget.phoneConsent") { args, _ in calls.consent.append(args) }
        libraries.implementAction("loginWidget.decline") { args, _ in calls.declines.append(args[0]) }
        libraries.implementAction("loginWidget.track") { args, _ in calls.analytics.append(args[0]) }
        libraries.implementAction("ui.done") { args, _ in calls.results.append(args.first ?? .null) }
        libraries.implementAction("auth.openExternal") { args, _ in calls.links.append(args[0]) }
        libraries.implementAction("ui.alert") { args, _ in calls.alerts.append(args[0]) }
        let document = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        XCTAssertEqual(document.meta["width"], .int(340))
        XCTAssertEqual(document.meta["presentation"], .string("modal"))
        let environment = DefaultEnvironment(strings: ["LoginWidget.PermissionApplyTo": "Permission for [%1$@]()."])
        let runtime = LoomRuntime(document: document, environment: environment, initialState: [
            "permissionBotMarker": "bot-marker",
            "prompt": prompt, "accountId": .string("a"), "urlAuth": .bool(urlAuth), "reportsResult": .bool(reportsResult),
        ], libraries: libraries, trust: .app)
        runtime.activateSources()
        XCTAssertTrue(runtime.handle("appear"))
        _ = runtime.flush()
        return runtime
    }

    private func find(_ runtime: LoomRuntime, where matches: (Element) -> Bool) -> Element? {
        _ = runtime.flush()
        func visit(_ element: Element) -> Element? {
            if matches(element) { return element }
            for child in element.children {
                if let match = visit(child) { return match }
            }
            return nil
        }
        return visit(runtime.root)
    }

    private func tap(_ runtime: LoomRuntime, _ id: String) throws {
        let element = try XCTUnwrap(find(runtime) { $0.style.id == id }, id)
        runtime.perform(action: try XCTUnwrap(element.style.onTap, id), on: element)
        _ = runtime.flush()
    }

    private func reply(_ runtime: LoomRuntime, _ id: Int, _ status: String, _ payload: Value = .null) {
        XCTAssertTrue(runtime.handle("operationResult", [.int(id), .string(status), payload]))
        _ = runtime.flush()
    }

    private func horizontalPosition(_ element: Element) -> CGFloat {
        element.frame.minX + (element.parent.map(horizontalPosition) ?? 0)
    }

    func testPhoneConsentDenySubmitsWithWriteAccessAndReturnsRedirect() throws {
        let calls = Calls()
        let runtime = try screen(calls, prompt: prompt(phone: true))
        XCTAssertFalse(runtime.handle("primary"))
        let cancel = try XCTUnwrap(find(runtime) { $0.style.id == "cancel" })
        let login = try XCTUnwrap(find(runtime) { $0.style.id == "login" })
        for id in ["dismiss", "cancel", "login"] {
            let button = try XCTUnwrap(find(runtime) { $0.style.id == id })
            guard case let .record(glass) = button.style.backdrop else { return XCTFail(id) }
            XCTAssertEqual(glass["interactive"], .bool(true), id)
            XCTAssertEqual(button.style.pressScale, 1, id)
        }
        let loginLabel = try XCTUnwrap(find(runtime) { $0.style.text == "LoginWidget.LogIn" })
        XCTAssertEqual(loginLabel.style.foreground, .token("accentText"))
        LayoutEngine(measurer: FixedMeasurer()).layout(runtime.root, in: CGSize(width: 340, height: 640))
        XCTAssertEqual(cancel.frame.minX, 20)
        XCTAssertEqual(cancel.frame.width, 140)
        XCTAssertEqual(login.frame.minX, 180)
        XCTAssertEqual(login.frame.width, 140)
        try tap(runtime, "allowMessages")
        XCTAssertEqual(runtime.value(of: "allowMessages"), .bool(true))
        try tap(runtime, "login")
        try tap(runtime, "login")
        XCTAssertEqual(calls.consent, [[.string("phoneConsent"), .string("a"), .string("example.com")]])
        XCTAssertTrue(calls.requests.isEmpty)
        XCTAssertTrue(runtime.handle("phoneConsent", [.null]))
        XCTAssertEqual(runtime.value(of: "askingPhone"), .bool(false))
        try tap(runtime, "login")
        XCTAssertTrue(runtime.handle("phoneConsent", [.bool(false)]))
        _ = runtime.flush()
        let expected: Value = .record(["id": .int(1), "kind": .string("accept"), "account": .string("a"), "write": .bool(true), "phone": .bool(false), "code": .null])
        XCTAssertEqual(calls.requests, [expected])
        let redirect = Value.string("https://example.com/signed-in")
        reply(runtime, 1, "accepted", redirect)
        XCTAssertEqual(calls.results, [.record(["status": .string("accepted"), "url": redirect])])
        XCTAssertTrue(calls.links.isEmpty)
        XCTAssertTrue(calls.alerts.isEmpty)
        XCTAssertEqual(runtime.value(of: "request"), .null)
    }

    func testCodeVerificationPrecedesTheLoginPrompt() throws {
        let calls = Calls()
        let runtime = try screen(calls, prompt: prompt(codes: ["1️⃣", "2️⃣", "3️⃣"], codeFirst: true))
        XCTAssertNil(find(runtime) { $0.style.id == "login" })
        XCTAssertNotNil(find(runtime) { $0.style.image == "loginWidgetEmoji:22" })
        let buttons = try (0..<3).map { index in try XCTUnwrap(find(runtime) { $0.style.id == "code-\(index)" }) }
        LayoutEngine(measurer: FixedMeasurer()).layout(runtime.root, in: CGSize(width: 340, height: 640))
        XCTAssertEqual(buttons.map(horizontalPosition), [50, 135, 220])
        XCTAssertEqual(buttons.map(\.frame.width), [60, 60, 60])
        try tap(runtime, "code-1")
        try tap(runtime, "code-2")
        XCTAssertEqual(calls.requests, [.record(["id": .int(1), "kind": .string("verify"), "account": .string("a"), "code": .string("2️⃣")])])
        XCTAssertNil(find(runtime) { $0.style.id == "login" })
        reply(runtime, 1, "verified")
        XCTAssertEqual(runtime.value(of: "verified"), .bool(true))
        XCTAssertEqual(calls.analytics, [.bool(true), .bool(false)])
        try tap(runtime, "login")
        XCTAssertEqual(calls.requests.last, .record(["id": .int(2), "kind": .string("accept"), "account": .string("a"), "write": .bool(false), "phone": .bool(false), "code": .string("2️⃣")]))
        reply(runtime, 2, "cancelled")
        XCTAssertEqual(runtime.value(of: "request"), .null)
        XCTAssertTrue(calls.results.isEmpty)
        try tap(runtime, "login")
        reply(runtime, 3, "failed")
        XCTAssertEqual(calls.results, [.record(["status": .string("failed")])])
    }

    func testRejectedCodeDoesNotSubmitLogin() throws {
        let calls = Calls()
        let runtime = try screen(calls, prompt: prompt(codes: ["21", "38"], codeFirst: true))
        try tap(runtime, "code-0")
        reply(runtime, 1, "failed")
        XCTAssertEqual(calls.results, [.record(["status": .string("failed")])])
        XCTAssertEqual(calls.requests.count, 1)
        XCTAssertEqual(runtime.value(of: "verified"), .bool(false))
    }

    func testHintedAccountAndLatestRefreshControlThePrompt() throws {
        let calls = Calls()
        let runtime = try screen(calls, prompt: prompt(), preferred: "b")
        let refreshB: Value = .record(["id": .int(1), "kind": .string("refresh"), "account": .string("b")])
        XCTAssertEqual(calls.requests, [refreshB])
        XCTAssertEqual(runtime.value(of: "accountId"), .string("a"))
        try tap(runtime, "login")
        XCTAssertEqual(calls.requests, [refreshB])
        try tap(runtime, "account")
        XCTAssertEqual(calls.accounts, [[.string("accountPicked"), .string("b")]])
        XCTAssertTrue(runtime.handle("accountPicked", [.string("c")]))
        _ = runtime.flush()
        XCTAssertEqual(calls.cancelled, [refreshB])
        reply(runtime, 1, "ready", prompt(domain: "stale.example.com"))
        XCTAssertEqual(runtime.value(of: "accountId"), .string("a"))
        XCTAssertEqual(runtime.value(of: "prompt"), prompt())
        let latest = prompt(phone: true, write: false, domain: "selected.example.com")
        reply(runtime, 2, "ready", latest)
        XCTAssertEqual(runtime.value(of: "prompt"), latest)
        XCTAssertEqual(runtime.value(of: "accountId"), .string("c"))
        XCTAssertNil(find(runtime) { $0.style.id == "allowMessages" })
        try tap(runtime, "login")
        XCTAssertEqual(calls.consent, [[.string("phoneConsent"), .string("c"), .string("selected.example.com")]])
        XCTAssertTrue(runtime.handle("phoneConsent", [.bool(true)]))
        _ = runtime.flush()
        XCTAssertEqual(calls.requests.last, .record(["id": .int(3), "kind": .string("accept"), "account": .string("c"), "write": .bool(false), "phone": .bool(true), "code": .null]))
    }

    func testStandaloneMessageCodeOpensLinkAndDismissDoesNotDecline() throws {
        let calls = Calls()
        let runtime = try screen(calls, prompt: prompt(codes: ["21", "38"], codeFirst: true), urlAuth: false, reportsResult: false)
        try tap(runtime, "code-0")
        XCTAssertTrue(calls.requests.isEmpty)
        try tap(runtime, "login")
        reply(runtime, 1, "accepted", .string("https://example.com"))
        XCTAssertEqual(calls.links, [.string("https://example.com")])
        XCTAssertTrue(calls.alerts.isEmpty)

        let dismissed = Calls()
        let second = try screen(dismissed, prompt: prompt())
        try tap(second, "login")
        XCTAssertEqual(dismissed.requests.count, 1)
        try tap(second, "dismiss")
        XCTAssertEqual(dismissed.cancelled, dismissed.requests)
        reply(second, 1, "accepted")
        XCTAssertEqual(dismissed.results, [.null])
        XCTAssertTrue(dismissed.declines.isEmpty)
    }

    func testCancelDeclinesOnSelectedURLAccount() throws {
        let calls = Calls()
        let runtime = try screen(calls, prompt: prompt(codes: ["21", "38"]))
        try tap(runtime, "cancel")
        XCTAssertEqual(calls.declines, [.string("a")])
        XCTAssertEqual(calls.results, [.record(["status": .string("cancelled")])])
        XCTAssertTrue(calls.requests.isEmpty)
    }

    func testStandaloneResultWithoutRedirectShowsAlert() throws {
        let calls = Calls()
        let runtime = try screen(calls, prompt: prompt(), reportsResult: false)
        try tap(runtime, "login")
        reply(runtime, 1, "accepted")
        XCTAssertEqual(calls.results, [.record(["status": .string("accepted"), "url": .null])])
        XCTAssertEqual(calls.alerts.count, 1)
        XCTAssertTrue(calls.links.isEmpty)
    }

    func testStandaloneFailureShowsTryAgainToast() throws {
        let calls = Calls()
        let runtime = try screen(calls, prompt: prompt(), reportsResult: false)
        try tap(runtime, "login")
        reply(runtime, 1, "failed")
        XCTAssertEqual(calls.results, [.record(["status": .string("failed")])])
        XCTAssertEqual(calls.alerts, [.string("LoginWidget.TryAgain")])
        XCTAssertTrue(calls.links.isEmpty)
    }

    func testStandaloneSuccessToastDependsOnPhoneConsent() throws {
        let denied = Calls()
        let deniedRuntime = try screen(denied, prompt: prompt(phone: true), reportsResult: false)
        try tap(deniedRuntime, "login")
        XCTAssertTrue(deniedRuntime.handle("phoneConsent", [.bool(false)]))
        _ = deniedRuntime.flush()
        reply(deniedRuntime, 1, "accepted")
        XCTAssertEqual(denied.alerts, [.string("LoginWidget.LoggedInNoPhone")])

        let allowed = Calls()
        let allowedRuntime = try screen(allowed, prompt: prompt(phone: true), reportsResult: false)
        try tap(allowedRuntime, "login")
        XCTAssertTrue(allowedRuntime.handle("phoneConsent", [.bool(true)]))
        _ = allowedRuntime.flush()
        XCTAssertEqual(allowed.requests, [.record(["id": .int(1), "kind": .string("accept"), "account": .string("a"), "write": .bool(false), "phone": .bool(true), "code": .null])])
        reply(allowedRuntime, 1, "accepted")
        XCTAssertEqual(allowed.alerts, [.string("LoginWidget.LoggedInSuccess")])
    }

    func testAllowMessagesHiddenWithoutWriteAccessAndOffByDefault() throws {
        let calls = Calls()
        let runtime = try screen(calls, prompt: prompt(write: false))
        XCTAssertNil(find(runtime) { $0.style.id == "allowMessages" })
        try tap(runtime, "login")
        XCTAssertEqual(calls.requests, [.record(["id": .int(1), "kind": .string("accept"), "account": .string("a"), "write": .bool(false), "phone": .bool(false), "code": .null])])

        let toggled = Calls()
        let toggledRuntime = try screen(toggled, prompt: prompt())
        XCTAssertEqual(toggledRuntime.value(of: "allowMessages"), .bool(false))
        try tap(toggledRuntime, "allowMessages")
        try tap(toggledRuntime, "allowMessages")
        XCTAssertEqual(toggledRuntime.value(of: "allowMessages"), .bool(false))
    }

    func testClientDetailsAndAppNameDriveThePrompt() throws {
        let platform = "macOS on a device with a long platform name"
        let browser = "Safari with a long browser description"
        let app: Value = .record([
            "domain": .string("example.com"), "bot": .string("Example Bot"), "avatar": .string("peer:101"),
            "client": .record([
                "isApp": .bool(true), "appName": .string("Acme"), "platform": .string(platform), "browser": .string(browser),
                "ip": .string("192.0.2.1"), "region": .string("Lisbon"),
            ]),
            "phone": .bool(true), "write": .bool(false), "codes": .null, "codeFirst": .bool(false),
        ])
        let calls = Calls()
        let runtime = try screen(calls, prompt: app)
        for text in [platform, browser, "192.0.2.1", "Lisbon", "LoginWidget.LoginAttemptInfo", "LoginWidget.PermissionPhone"] {
            XCTAssertNotNil(find(runtime) { $0.style.text == text }, text)
        }
        let label = try XCTUnwrap(find(runtime) { $0.style.text == "LoginWidget.Device" })
        let values = try [platform, browser].map { text in try XCTUnwrap(find(runtime) { $0.style.text == text }) }
        LayoutEngine(measurer: FixedMeasurer()).layout(runtime.root, in: CGSize(width: 340, height: 640))
        XCTAssertEqual(label.style.lineLimit, 1)
        XCTAssertEqual(horizontalPosition(label), 34)
        for value in values {
            XCTAssertEqual(value.style.lineLimit, 1)
            XCTAssertEqual(value.frame.width, 300 - label.frame.width - 44)
            XCTAssertEqual(horizontalPosition(value) + value.frame.width, 306)
        }
        try tap(runtime, "login")
        XCTAssertEqual(calls.consent, [[.string("phoneConsent"), .string("a"), .string("Acme")]])

        let plain = Calls()
        let plainRuntime = try screen(plain, prompt: prompt())
        XCTAssertNil(find(plainRuntime) { $0.style.text == "LoginWidget.LoginAttemptInfo" })
        XCTAssertNotNil(find(plainRuntime) { $0.style.text == "LoginWidget.PermissionInfo" })
    }

    func testCodeWithoutVerificationLeavesSelectionAndIsSentWithLogin() throws {
        let calls = Calls()
        let runtime = try screen(calls, prompt: prompt(codes: ["21", "38"]))
        XCTAssertNil(find(runtime) { $0.style.id == "login" })
        try tap(runtime, "code-1")
        XCTAssertTrue(calls.requests.isEmpty)
        XCTAssertEqual(calls.analytics, [.bool(true), .bool(false)])
        try tap(runtime, "login")
        XCTAssertEqual(calls.requests, [.record(["id": .int(1), "kind": .string("accept"), "account": .string("a"), "write": .bool(false), "phone": .bool(false), "code": .string("38")])])
    }

    func testCodeButtonsDisableOnceACodeIsChosen() throws {
        let calls = Calls()
        let runtime = try screen(calls, prompt: prompt(codes: ["21", "38"], codeFirst: true))
        XCTAssertEqual(find(runtime) { $0.style.id == "code-1" }?.style.disabled, false)
        try tap(runtime, "code-0")
        XCTAssertEqual(find(runtime) { $0.style.id == "code-1" }?.style.disabled, true)
        XCTAssertEqual(calls.requests.count, 1)
    }

    func testCancelWithoutURLDoesNotDeclineButReportsCancelled() throws {
        let calls = Calls()
        let runtime = try screen(calls, prompt: prompt(), urlAuth: false)
        try tap(runtime, "cancel")
        XCTAssertTrue(calls.declines.isEmpty)
        XCTAssertEqual(calls.results, [.record(["status": .string("cancelled")])])
    }

    func testCancelDuringAccountSwitchDeclinesOnTheDisplayedAccount() throws {
        let calls = Calls()
        let runtime = try screen(calls, prompt: prompt(), preferred: "b")
        let refreshB: Value = .record(["id": .int(1), "kind": .string("refresh"), "account": .string("b")])
        XCTAssertEqual(calls.requests, [refreshB])
        try tap(runtime, "cancel")
        XCTAssertEqual(calls.declines, [.string("b")])
        XCTAssertEqual(calls.results, [.record(["status": .string("cancelled")])])
        XCTAssertEqual(calls.cancelled, [refreshB])
    }

    func testFailedAccountRefreshRestoresTheConfirmedAccountAndPrompt() throws {
        let calls = Calls()
        let previousPrompt = prompt(codes: ["21", "38"], codeFirst: true)
        let runtime = try screen(calls, prompt: previousPrompt)
        try tap(runtime, "code-0")
        reply(runtime, 1, "verified")
        try tap(runtime, "allowMessages")

        XCTAssertTrue(runtime.handle("accountPicked", [.string("b")]))
        try tap(runtime, "account")
        XCTAssertEqual(calls.accounts.last, [.string("accountPicked"), .string("b")])
        XCTAssertEqual(runtime.value(of: "accountId"), .string("a"))
        XCTAssertEqual(runtime.value(of: "allowMessages"), .bool(false))
        reply(runtime, 2, "failed")
        try tap(runtime, "account")
        XCTAssertEqual(calls.accounts.last, [.string("accountPicked"), .string("a")])
        XCTAssertEqual(runtime.value(of: "accountId"), .string("a"))
        XCTAssertEqual(runtime.value(of: "prompt"), previousPrompt)
        XCTAssertEqual(runtime.value(of: "code"), .string("21"))
        XCTAssertEqual(runtime.value(of: "verified"), .bool(true))
        XCTAssertEqual(runtime.value(of: "request"), .null)
        XCTAssertEqual(runtime.value(of: "allowMessages"), .bool(false))
        XCTAssertTrue(calls.results.isEmpty)

        try tap(runtime, "login")
        XCTAssertEqual(calls.requests.last, .record(["id": .int(3), "kind": .string("accept"), "account": .string("a"), "write": .bool(false), "phone": .bool(false), "code": .string("21")]))
    }

    func testSuccessfulAccountRefreshRequiresNewAllowMessagesConsent() throws {
        let calls = Calls()
        let previousPrompt = prompt(codes: ["21", "38"], codeFirst: true)
        let runtime = try screen(calls, prompt: previousPrompt)
        try tap(runtime, "code-0")
        reply(runtime, 1, "verified")
        try tap(runtime, "allowMessages")

        XCTAssertTrue(runtime.handle("accountPicked", [.string("b")]))
        let updatedPrompt = prompt(codes: ["25", "63"], codeFirst: true)
        reply(runtime, 2, "ready", updatedPrompt)
        XCTAssertEqual(runtime.value(of: "accountId"), .string("b"))
        XCTAssertEqual(runtime.value(of: "prompt"), updatedPrompt)
        XCTAssertEqual(runtime.value(of: "code"), .null)
        XCTAssertEqual(runtime.value(of: "verified"), .bool(false))
        XCTAssertEqual(runtime.value(of: "allowMessages"), .bool(false))

        try tap(runtime, "code-1")
        XCTAssertEqual(calls.requests.last, .record(["id": .int(3), "kind": .string("verify"), "account": .string("b"), "code": .string("63")]))
        reply(runtime, 3, "verified")
        try tap(runtime, "allowMessages")
        try tap(runtime, "login")
        XCTAssertEqual(calls.requests.last, .record(["id": .int(4), "kind": .string("accept"), "account": .string("b"), "write": .bool(true), "phone": .bool(false), "code": .string("63")]))
    }

    func testAcceptRequiresTheCurrentPromptToRequestWriteAccess() throws {
        let calls = Calls()
        let runtime = try screen(calls, prompt: prompt())
        try tap(runtime, "allowMessages")

        XCTAssertTrue(runtime.handle("accountPicked", [.string("a")]))
        reply(runtime, 1, "ready", prompt(write: false))
        XCTAssertNil(find(runtime) { $0.style.id == "allowMessages" })
        XCTAssertEqual(runtime.value(of: "allowMessages"), .bool(true))

        try tap(runtime, "login")
        XCTAssertEqual(calls.requests.last, .record(["id": .int(2), "kind": .string("accept"), "account": .string("a"), "write": .bool(false), "phone": .bool(false), "code": .null]))
    }

    func testIgnoredAcceptReplyKeepsTheModalOpenAndAllowsRetry() throws {
        let calls = Calls()
        let runtime = try screen(calls, prompt: prompt(), reportsResult: false)
        try tap(runtime, "login")
        reply(runtime, 1, "ignored")

        XCTAssertEqual(runtime.value(of: "request"), .null)
        XCTAssertTrue(calls.results.isEmpty)
        XCTAssertTrue(calls.alerts.isEmpty)

        try tap(runtime, "login")
        XCTAssertEqual(calls.requests.count, 2)
        reply(runtime, 2, "accepted")
        XCTAssertEqual(calls.results, [.record(["status": .string("accepted"), "url": .null])])
    }
}
