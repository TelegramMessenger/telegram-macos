import XCTest
@testable import LoomCore
import LoomCompiler
import LoomTelegram

final class AuthFlowTests: XCTestCase {
    static let legacyBehaviour = [
        "viewDidAppear activates the app (NSApp.activate): on appear -> auth.activate()",
        "title is Telegram.AuthController, background is background, acceptsFocus is false",
        "mounts the active step controller centered to the nearest point at width 380 filling height via Media(\"authStep:<step>\") keyed by step, growing in from 1.15 and shrinking out to 0.75 on a step change",
        "back button hidden when no other accounts and stepIndex <= 2 (loading/token/phone); shown when stepIndex > 2 or when other accounts exist",
        "tapping back on stepIndex <= 2 with other accounts calls auth.removeAuth() immediately without confirmation",
        "tapping back when no other accounts or stepIndex > 2 confirms Login.New.Cancel.Confirm (Alert.Yes / Alert.NO) and on confirmation calls auth.cancelLogin()",
        "tapping back when no step is active (step == \"\") does nothing",
        "Escape key calls auth.removeAuth() when other accounts exist, does nothing otherwise",
        "proxy button hidden while proxyForceHidden and no servers; shown once proxyForceHidden becomes false (10s timeout or opened) or servers exist",
        "proxy button shifts trailing margin from 10 (when back hidden) to 58 (12 pt left of back when back shown)",
        "proxy button icon: proxyState + 12 pt spinner when connecting/waitingForNetwork with active server; proxyEnable without spinner when connecting/waitingForNetwork without active server; proxyEnabled when online & enabled; proxyEnable when online & disabled; keeps last icon on updating",
        "tapping proxy button calls auth.openProxy() when proxyReady",
        "suggested language button appears at bottom when languageTitle is non-empty; tapping hides it immediately and calls auth.applyLanguage(code); clears when step switches",
        "non-App-Store update banner is drawn at the bottom at height 40 above the hosted step while authUpdate.status reports ready or critical, and is hidden when it reports unavailable",
        "confirmPhone prompt shows ui.confirm(Auth.Login.ConfirmPhone, Alert.Yes, Alert.NO) and on confirmation calls auth.sendCode(rawPhone)",
        "alreadyAuthorized prompt calls auth.showAlreadyAuthorized and on switchAccount calls auth.switchToAccount(accountId)",
        "connectionError prompt calls auth.showConnectionError; choice 0 retries auth.sendCode(phone), choice 1 opens auth.openProxy()",
        "smsAppError prompt calls auth.showSmsAppError and on openTelegramSite calls auth.openExternal(\"https://telegram.org\")",
        "resetAccount prompt (password forgot / awaiting reset) shows ui.confirm(Login.ResetAccountDescription, Login.ResetAccount) and calls auth.performAccountReset(false)",
        "emailReset prompt shows ui.confirm(Login.New.Email.Alert, Login.New.Email.Alert.Reset, Alert.Cancel) and calls auth.performAccountReset(true)",
        "recoveryMailFailed prompt calls ui.info(Login.RecoveryMailFailed)",
        "unknownError prompt calls ui.info(UnknownError)",
        "smsFee prompt calls auth.showAlert(Auth.Controller.SmsFeeHeader, Auth.Controller.SmsFeeInfo)",
        "passkeyError prompt calls ui.info with Login.FloodWait / PHONE_CODE_INVALID / PHONE_CODE_EXPIRED / UnknownError",
        "same prompt id is never re-dispatched when unrelated state fields update",
        "server flows (token refresh, countries, phone/code/password/email/reset/signup/payment/passkey requests and state transitions) live in AuthSession in AuthLoomLibrary",
    ]

    private var calls: [String] = []
    private var update: ((Value) -> Void)?
    private var updateStatus: ((Value) -> Void)?

    private func updateRecord(_ phase: String) -> Value {
        .record([
            "phase": .string(phase),
            "ages": .bool(true),
            "accentRGB": ["red": 0, "green": 0, "blue": 0],
            "greenRGB": ["red": 0, "green": 0, "blue": 0],
            "redRGB": ["red": 1, "green": 1, "blue": 1],
        ])
    }

    private func makeState(
        ready: Bool = true,
        step: String = "token",
        stepIndex: Int = 1,
        hasOtherAccounts: Bool = false,
        proxyReady: Bool = true,
        proxyForceHidden: Bool = true,
        proxyHasServers: Bool = false,
        proxyEnabled: Bool = false,
        proxyHasActiveServer: Bool = false,
        proxyConnection: String = "online",
        languageTitle: String = "",
        languageCode: String = "",
        promptId: Int = 0,
        promptKind: String = "",
        promptValue: String = "",
        promptSecondary: String = ""
    ) -> Value {
        .record([
            "ready": .bool(ready),
            "step": .string(step),
            "stepIndex": .int(stepIndex),
            "hasOtherAccounts": .bool(hasOtherAccounts),
            "proxyReady": .bool(proxyReady),
            "proxyForceHidden": .bool(proxyForceHidden),
            "proxyHasServers": .bool(proxyHasServers),
            "proxyEnabled": .bool(proxyEnabled),
            "proxyHasActiveServer": .bool(proxyHasActiveServer),
            "proxyConnection": .string(proxyConnection),
            "languageTitle": .string(languageTitle),
            "languageCode": .string(languageCode),
            "prompt": .record([
                "id": .int(promptId),
                "kind": .string(promptKind),
                "value": .string(promptValue),
                "secondary": .string(promptSecondary),
            ]),
        ])
    }

    private func makeRuntime(_ initial: Value) throws -> LoomRuntime {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let source = try String(contentsOf: root.appendingPathComponent("AuthUI/Sources/AuthUI/Loom/auth.root.loom"), encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        libraries.implementSource("auth.state") { [unowned self] _, _, update in
            self.update = update
            update(initial)
            return {}
        }
        libraries.implementSource("authUpdate.status") { [unowned self] _, _, update in
            self.updateStatus = update
            update(self.updateRecord("unavailable"))
            return {}
        }
        libraries.implementSource("time.tick") { _, _, update in
            update(.int(0))
            return {}
        }
        libraries.implementAction("authUpdate.install") { [unowned self] _, _ in self.calls.append("installUpdate") }
        libraries.implementAction("auth.activate") { [unowned self] _, _ in self.calls.append("activate") }
        libraries.implementAction("auth.openProxy") { [unowned self] _, _ in self.calls.append("openProxy") }
        libraries.implementAction("auth.removeAuth") { [unowned self] _, _ in self.calls.append("removeAuth") }
        libraries.implementAction("auth.cancelLogin") { [unowned self] _, _ in self.calls.append("cancelLogin") }
        libraries.implementAction("auth.applyLanguage") { [unowned self] args, _ in self.calls.append("applyLanguage:" + (args.first?.text ?? "")) }
        libraries.implementAction("auth.sendCode") { [unowned self] args, _ in self.calls.append("sendCode:" + (args.first?.text ?? "")) }
        libraries.implementAction("auth.switchToAccount") { [unowned self] args, _ in self.calls.append("switchToAccount:" + (args.first?.text ?? "")) }
        libraries.implementAction("auth.performAccountReset") { [unowned self] args, _ in self.calls.append("performAccountReset:" + ((args.first?.isTruthy == true) ? "lock" : "modal")) }
        libraries.implementAction("auth.showAlreadyAuthorized") { [unowned self] args, _ in self.calls.append("showAlreadyAuthorized:" + (args.first?.text ?? "")) }
        libraries.implementAction("auth.showConnectionError") { [unowned self] args, _ in self.calls.append("showConnectionError:" + (args.first?.text ?? "")) }
        libraries.implementAction("auth.showSmsAppError") { [unowned self] args, _ in self.calls.append("showSmsAppError:" + (args.first?.text ?? "")) }
        libraries.implementAction("auth.showAlert") { [unowned self] args, _ in self.calls.append("showAlert:" + args.map(\.text).joined(separator: "|")) }
        libraries.implementAction("auth.openExternal") { [unowned self] args, _ in self.calls.append("openExternal:" + (args.first?.text ?? "")) }
        libraries.implementAction("ui.confirm") { [unowned self] args, _ in
            let parts = args.map { $0 == .null ? "nil" : $0.text }
            self.calls.append("confirm:" + parts.joined(separator: "|"))
        }
        libraries.implementAction("ui.info") { [unowned self] args, _ in
            self.calls.append("info:" + (args.first?.text ?? ""))
        }

        let doc = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        XCTAssertEqual(doc.title, "Telegram.AuthController")
        XCTAssertEqual(doc.meta["background"], .string("background"))
        XCTAssertEqual(doc.meta["acceptsFocus"], .bool(false))
        let runtime = LoomRuntime(document: doc, libraries: libraries, trust: .app)
        runtime.activateSources()
        _ = runtime.flush()
        return runtime
    }

    private func find(_ runtime: LoomRuntime, _ id: String) -> Element? {
        var found: Element?
        func visit(_ e: Element) { if found == nil { if e.style.id == id { found = e } else { e.children.forEach(visit) } } }
        visit(runtime.root)
        return found
    }

    private func contains(_ element: Element, where predicate: (Element) -> Bool) -> Bool {
        if predicate(element) { return true }
        return element.children.contains { contains($0, where: predicate) }
    }

    private func tap(_ runtime: LoomRuntime, _ id: String) throws {
        let element = try XCTUnwrap(find(runtime, id), id)
        runtime.perform(action: try XCTUnwrap(element.style.onTap), on: element)
        _ = runtime.flush()
    }

    func testAppearAndStepAndUpdateMount() throws {
        let runtime = try makeRuntime(makeState(step: "phone", stepIndex: 2))
        updateStatus?(updateRecord("ready"))
        _ = runtime.flush()
        let step = try XCTUnwrap(find(runtime, "step-phone"))
        XCTAssertEqual(step.style.image, "authStep:phone")
        LayoutEngine(measurer: FixedMeasurer()).layout(runtime.root, in: CGSize(width: 481, height: 600))
        XCTAssertEqual(step.frame, CGRect(x: 51, y: 0, width: 380, height: 600))
        let banner = try XCTUnwrap(find(runtime, "install-update"))
        XCTAssertEqual(banner.frame.width, 481)
        XCTAssertEqual(banner.frame.height, 40)
        XCTAssertEqual(banner.frame.maxY, 600)
        XCTAssertTrue(runtime.handle("appear"))
        _ = runtime.flush()
        XCTAssertEqual(calls, ["activate"])

        update?(makeState(step: "code", stepIndex: 3))
        updateStatus?(updateRecord("unavailable"))
        _ = runtime.flush()
        XCTAssertNil(find(runtime, "step-phone"))
        XCTAssertEqual(try XCTUnwrap(find(runtime, "step-code")).style.image, "authStep:code")
        XCTAssertNil(find(runtime, "install-update"))
    }

    func testStepChangeReplacesTheKeyedStepWithTheTransition() throws {
        let runtime = try makeRuntime(makeState(step: "phone", stepIndex: 2))
        let phone = try XCTUnwrap(find(runtime, "step-phone"))
        XCTAssertEqual(phone.style.transition, "nativeSoftGrow@1.15/0.3|shrink@0.75/0.2/easeOut")

        update?(makeState(step: "code", stepIndex: 3))
        _ = runtime.flush()
        let code = try XCTUnwrap(find(runtime, "step-code"))
        XCTAssertNil(find(runtime, "step-phone"))
        XCTAssertFalse(code === phone)
        XCTAssertEqual(code.style.transition, "nativeSoftGrow@1.15/0.3|shrink@0.75/0.2/easeOut")

        update?(makeState(step: "", stepIndex: 0))
        _ = runtime.flush()
        XCTAssertNil(find(runtime, "step-code"))
    }

    func testBackProxyLanguageAndUpdateDrawAboveTheHostedStep() throws {
        let runtime = try makeRuntime(makeState(step: "code", stepIndex: 3, proxyForceHidden: false, languageTitle: "Continue in English", languageCode: "en"))
        updateStatus?(updateRecord("ready"))
        _ = runtime.flush()
        for id in ["back", "proxy", "language"] {
            XCTAssertTrue(try XCTUnwrap(find(runtime, id)).style.aboveNatives, id)
        }
        let banner = try XCTUnwrap(find(runtime, "install-update"))
        var raised = false
        var current: Element? = banner
        while let element = current {
            if element.style.aboveNatives { raised = true }
            current = element.parent
        }
        XCTAssertTrue(raised)
    }

    func testBackButtonVisibilityAndActions() throws {
        let runtime = try makeRuntime(makeState(step: "phone", stepIndex: 2, hasOtherAccounts: false))
        let back = try XCTUnwrap(find(runtime, "back"))
        XCTAssertEqual(back.style.opacity, 0)
        XCTAssertTrue(back.style.disabled)

        update?(makeState(step: "code", stepIndex: 3, hasOtherAccounts: false))
        _ = runtime.flush()
        XCTAssertEqual(try XCTUnwrap(find(runtime, "back")).style.opacity, 1)
        XCTAssertFalse(try XCTUnwrap(find(runtime, "back")).style.disabled)
        try tap(runtime, "back")
        XCTAssertEqual(calls, ["confirm:cancelConfirmed|nil|Login.New.Cancel.Confirm|Alert.Yes|false|Alert.NO"])
        XCTAssertTrue(runtime.handle("cancelConfirmed"))
        _ = runtime.flush()
        XCTAssertEqual(calls.last, "cancelLogin")

        calls.removeAll()
        update?(makeState(step: "token", stepIndex: 1, hasOtherAccounts: true))
        _ = runtime.flush()
        XCTAssertEqual(try XCTUnwrap(find(runtime, "back")).style.opacity, 1)
        XCTAssertFalse(try XCTUnwrap(find(runtime, "back")).style.disabled)
        try tap(runtime, "back")
        XCTAssertEqual(calls, ["removeAuth"])

        calls.removeAll()
        update?(makeState(step: "password", stepIndex: 4, hasOtherAccounts: true))
        _ = runtime.flush()
        try tap(runtime, "back")
        XCTAssertEqual(calls, ["confirm:cancelConfirmed|nil|Login.New.Cancel.Confirm|Alert.Yes|false|Alert.NO"])

        calls.removeAll()
        update?(makeState(step: "", stepIndex: 0, hasOtherAccounts: true))
        _ = runtime.flush()
        try tap(runtime, "back")
        XCTAssertEqual(calls, [])
    }

    func testEscapeKeyRemovesAuthOnlyWithOtherAccounts() throws {
        let single = try makeRuntime(makeState(hasOtherAccounts: false))
        XCTAssertTrue(single.handle("escape"))
        _ = single.flush()
        XCTAssertEqual(calls, [])

        let multi = try makeRuntime(makeState(hasOtherAccounts: true))
        XCTAssertTrue(multi.handle("escape"))
        _ = multi.flush()
        XCTAssertEqual(calls, ["removeAuth"])
    }

    func testProxyVisibilityIconsSpinnerShiftAndTap() throws {
        let runtime = try makeRuntime(makeState(step: "token", stepIndex: 1, hasOtherAccounts: false, proxyReady: true, proxyForceHidden: true, proxyHasServers: false))
        XCTAssertNil(find(runtime, "proxy"))

        update?(makeState(step: "token", stepIndex: 1, hasOtherAccounts: false, proxyReady: true, proxyForceHidden: false, proxyHasServers: false, proxyEnabled: false, proxyHasActiveServer: false, proxyConnection: "online"))
        _ = runtime.flush()
        let hiddenBackProxy = try XCTUnwrap(find(runtime, "proxy"))
        XCTAssertEqual(hiddenBackProxy.style.margin?.trailing, 10)
        XCTAssertTrue(contains(hiddenBackProxy) { $0.style.image == "icon.authProxyEnable" })
        XCTAssertFalse(contains(hiddenBackProxy) { $0.kind == .spinner })

        update?(makeState(step: "code", stepIndex: 3, hasOtherAccounts: false, proxyReady: true, proxyForceHidden: true, proxyHasServers: true, proxyEnabled: true, proxyHasActiveServer: true, proxyConnection: "online"))
        _ = runtime.flush()
        let shownBackProxy = try XCTUnwrap(find(runtime, "proxy"))
        XCTAssertEqual(shownBackProxy.style.margin?.trailing, 58)
        XCTAssertTrue(contains(shownBackProxy) { $0.style.image == "icon.authProxyEnabled" })
        XCTAssertFalse(contains(shownBackProxy) { $0.kind == .spinner })

        update?(makeState(step: "code", stepIndex: 3, hasOtherAccounts: false, proxyReady: true, proxyForceHidden: false, proxyHasServers: true, proxyEnabled: true, proxyHasActiveServer: true, proxyConnection: "connecting"))
        _ = runtime.flush()
        let connectingProxy = try XCTUnwrap(find(runtime, "proxy"))
        XCTAssertTrue(contains(connectingProxy) { $0.style.image == "icon.authProxyState" })
        XCTAssertTrue(contains(connectingProxy) { $0.kind == .spinner })

        update?(makeState(step: "code", stepIndex: 3, hasOtherAccounts: false, proxyReady: true, proxyForceHidden: false, proxyHasServers: true, proxyEnabled: true, proxyHasActiveServer: false, proxyConnection: "waitingForNetwork"))
        _ = runtime.flush()
        let waitingNoServer = try XCTUnwrap(find(runtime, "proxy"))
        XCTAssertTrue(contains(waitingNoServer) { $0.style.image == "icon.authProxyEnable" })
        XCTAssertFalse(contains(waitingNoServer) { $0.kind == .spinner })

        update?(makeState(step: "code", stepIndex: 3, hasOtherAccounts: false, proxyReady: true, proxyForceHidden: false, proxyHasServers: true, proxyEnabled: true, proxyHasActiveServer: true, proxyConnection: "updating"))
        _ = runtime.flush()
        let updatingProxy = try XCTUnwrap(find(runtime, "proxy"))
        XCTAssertTrue(contains(updatingProxy) { $0.style.image == "icon.authProxyEnable" })
        XCTAssertFalse(contains(updatingProxy) { $0.kind == .spinner })

        try tap(runtime, "proxy")
        XCTAssertEqual(calls, ["openProxy"])
    }

    func testSuggestedLanguageButtonAppliesAndHides() throws {
        let runtime = try makeRuntime(makeState(languageTitle: "Continue in English", languageCode: "en"))
        XCTAssertNotNil(find(runtime, "language"))
        try tap(runtime, "language")
        XCTAssertEqual(calls, ["applyLanguage:en"])
        XCTAssertNil(find(runtime, "language"))

        update?(makeState(languageTitle: "", languageCode: ""))
        _ = runtime.flush()
        update?(makeState(languageTitle: "Continue in Spanish", languageCode: "es"))
        _ = runtime.flush()
        XCTAssertNotNil(find(runtime, "language"))
    }

    func testConfirmPhoneAndAlreadyAuthorizedAndConnectionErrorPrompts() throws {
        let runtime = try makeRuntime(makeState())

        update?(makeState(promptId: 1, promptKind: "confirmPhone", promptValue: "+1 555 0100", promptSecondary: "15550100"))
        _ = runtime.flush()
        XCTAssertEqual(calls, ["confirm:phoneConfirmed|nil|Auth.Login.ConfirmPhone|Alert.Yes|false|Alert.NO"])
        XCTAssertTrue(runtime.handle("phoneConfirmed"))
        _ = runtime.flush()
        XCTAssertEqual(calls, ["confirm:phoneConfirmed|nil|Auth.Login.ConfirmPhone|Alert.Yes|false|Alert.NO", "sendCode:15550100"])

        calls.removeAll()
        update?(makeState(step: "phone", stepIndex: 2, promptId: 1, promptKind: "confirmPhone", promptValue: "+1 555 0100", promptSecondary: "15550100"))
        _ = runtime.flush()
        XCTAssertEqual(calls, [])

        update?(makeState(promptId: 2, promptKind: "alreadyAuthorized", promptValue: "switch-2"))
        _ = runtime.flush()
        XCTAssertEqual(calls, ["showAlreadyAuthorized:switchAccount"])
        XCTAssertTrue(runtime.handle("switchAccount"))
        _ = runtime.flush()
        XCTAssertEqual(calls, ["showAlreadyAuthorized:switchAccount", "switchToAccount:switch-2"])

        calls.removeAll()
        update?(makeState(promptId: 3, promptKind: "connectionError", promptValue: "15550100"))
        _ = runtime.flush()
        XCTAssertEqual(calls, ["showConnectionError:connectionChoice"])
        XCTAssertTrue(runtime.handle("connectionChoice", [.int(0)]))
        _ = runtime.flush()
        XCTAssertEqual(calls.last, "sendCode:15550100")
        XCTAssertTrue(runtime.handle("connectionChoice", [.int(1)]))
        _ = runtime.flush()
        XCTAssertEqual(calls.last, "openProxy")
    }

    func testResetRecoverySmsAndPasskeyPrompts() throws {
        let runtime = try makeRuntime(makeState())

        update?(makeState(promptId: 1, promptKind: "smsAppError"))
        _ = runtime.flush()
        XCTAssertEqual(calls, ["showSmsAppError:openTelegramSite"])
        XCTAssertTrue(runtime.handle("openTelegramSite"))
        _ = runtime.flush()
        XCTAssertEqual(calls.last, "openExternal:https://telegram.org")

        calls.removeAll()
        update?(makeState(promptId: 2, promptKind: "resetAccount"))
        _ = runtime.flush()
        XCTAssertEqual(calls, ["confirm:resetAccountConfirmed|nil|Login.ResetAccountDescription|Login.ResetAccount"])
        XCTAssertTrue(runtime.handle("resetAccountConfirmed"))
        _ = runtime.flush()
        XCTAssertEqual(calls.last, "performAccountReset:modal")

        calls.removeAll()
        update?(makeState(promptId: 3, promptKind: "emailReset"))
        _ = runtime.flush()
        XCTAssertEqual(calls, ["confirm:emailResetConfirmed|nil|Login.New.Email.Alert|Login.New.Email.Alert.Reset|false|Alert.Cancel"])
        XCTAssertTrue(runtime.handle("emailResetConfirmed"))
        _ = runtime.flush()
        XCTAssertEqual(calls.last, "performAccountReset:lock")

        calls.removeAll()
        update?(makeState(promptId: 4, promptKind: "recoveryMailFailed"))
        _ = runtime.flush()
        update?(makeState(promptId: 5, promptKind: "unknownError"))
        _ = runtime.flush()
        update?(makeState(promptId: 6, promptKind: "smsFee"))
        _ = runtime.flush()
        update?(makeState(promptId: 7, promptKind: "passkeyError", promptValue: "limitExceeded"))
        _ = runtime.flush()
        update?(makeState(promptId: 8, promptKind: "passkeyError", promptValue: "invalidCode"))
        _ = runtime.flush()
        update?(makeState(promptId: 9, promptKind: "passkeyError", promptValue: "codeExpired"))
        _ = runtime.flush()
        update?(makeState(promptId: 10, promptKind: "passkeyError", promptValue: "unknown"))
        _ = runtime.flush()
        XCTAssertEqual(calls, [
            "info:Login.RecoveryMailFailed",
            "info:UnknownError",
            "showAlert:Auth.Controller.SmsFeeHeader|Auth.Controller.SmsFeeInfo",
            "info:Login.FloodWait",
            "info:PHONE_CODE_INVALID",
            "info:PHONE_CODE_EXPIRED",
            "info:UnknownError",
        ])
    }
}
