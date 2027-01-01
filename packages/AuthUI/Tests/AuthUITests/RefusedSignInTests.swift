#if os(Linux) || os(Windows)
import AccountTestSupport
@testable import AuthUI
import Foundation
import InAppSettings
import LoomCore
import LoomTelegramAPI
import NetworkPrimitives
import SwiftSignalKit
import TelegramCore
import XCTest

final class RefusedSignInTests: XCTestCase {
    private final class RefusingServer: OfflineServer {
        let error = Atomic(value: "")

        override func add(_ request: NetworkEngineRequest) -> Disposable {
            let error = error.with { $0 }
            if !error.isEmpty {
                let failure = NetworkEngineRequestFailure(error: MTRpcError(errorCode: 400, errorDescription: error), info: NetworkEngineResponseInfo(timestamp: 0, networkType: 0, duration: 0))
                DispatchQueue.main.async { request.completed(.failure(failure)) }
            }
            return EmptyDisposable
        }
    }

    private let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private let server = RefusingServer()
    private var account: UnauthorizedAccount!
    private var backend: SignInRequests!
    private var stops: [() -> Void] = []
    private var steps: [String: LoomRecord] = [:]
    private var prompt: LoomRecord? { if case let .record(fields)? = steps["state"]?["prompt"] { fields } else { nil } }

    override func setUpWithError() throws {
        UITestBootstrap.install()
        let manager = OfflineAccount.manager(at: root.path)
        _ = manager.transaction { $0.updateSharedData(ApplicationSharedPreferencesKeys.appConfiguration) { _ in AccountManagerPreferencesEntry(AppConfiguration.defaultValue) } }.start()
        account = try OfflineAccount.openSignIn(at: root.path, server: server, manager: manager)
        backend = SignInRequests(account: account, accountManager: manager, activeAccounts: .single((nil, [])), otherAccounts: [], switchToAccount: { _ in }, steps: AuthStepsHost())
        for step in ["phone", "code", "password"] { try observe(step, LoomReadRequest(.authStep, [.string(step)])) }
        try observe("state", LoomReadRequest(.authState, []))
        try perform(.authCancelQr)
    }

    override func tearDown() {
        stops.forEach { $0() }
        (stops, backend, account) = ([], nil, nil)
        OfflineAccount.removeAccountDirectory(root)
        super.tearDown()
    }

    private func observe(_ name: String, _ request: LoomReadRequest?) throws {
        stops.append(backend.startScoped(try XCTUnwrap(request), LoomCall { _, _ in }) { [unowned self] in
            if case let .record(fields) = $0 { steps[name] = fields }
        })
    }

    private func perform(_ action: LoomAppDataAction, _ arguments: [Value] = [], _ answered: @escaping (String) -> Void = { _ in }) throws {
        backend.perform(try XCTUnwrap(LoomActionRequest(action, arguments)), LoomCall { event, _ in answered(event) })
    }

    private func open(_ step: String, _ contents: UnauthorizedAccountStateContents) throws {
        let target: UnauthorizedAccount = account
        _ = TelegramEngineUnauthorized(account: target).auth.setState(state: UnauthorizedAccountState(isTestingEnvironment: true, masterDatacenterId: target.masterDatacenterId, contents: contents)).start()
        try wait { self.steps[step]?["ready"] == true }
    }

    private func openCode(_ type: SentAuthorizationCodeType) throws {
        try open("code", .confirmationCodeEntry(number: "+12025550123", type: type, hash: "a", timeout: nil, nextType: nil, syncContacts: false, previousCodeEntry: nil, usePrevious: false))
    }

    private func refuse(_ error: String) { _ = server.error.swap(error) }

    func testSignInGoesOnWhenItsScreenIsLoadedAgain() throws {
        try observe("state", LoomReadRequest(.authState, []))
        stops.remove(at: stops.count - 2)()
        try openCode(.sms(length: 5))
        stops.removeLast()()
        try observe("state", LoomReadRequest(.authState, []))
        try open("password", .passwordEntry(hint: "", number: nil, code: nil, suggestReset: false, syncContacts: false))
    }

    func testAnExpiredCodeIsNamedOnThePhonePage() throws {
        try openCode(.sms(length: 5))
        refuse("PHONE_CODE_EXPIRED")
        backend.submitSecret("12345", step: "code")
        try wait { self.steps["phone"]?["error"] == "codeExpired" }
        XCTAssertEqual(steps["phone"]?["locked"], false)
    }

    func testAClosedWindowIsReleasedWhileACodeIsChecked() throws {
        try openCode(.sms(length: 5))
        weak var released = backend
        backend.submitSecret("12345", step: "code")
        try wait { self.steps["code"]?["locked"] == true }
        stops.forEach { $0() }
        (stops, backend) = ([], nil)
        try wait { released == nil }
    }

    func testARefusedAddressIsNamedOnTheCodePage() throws {
        try openCode(.email(emailPattern: "a***@example.com", length: 5, resetAvailablePeriod: nil, resetPendingDate: nil, appleSignInAllowed: false, setup: true))
        try perform(.authSubmitSecret, [.string("code")])
        try wait { self.steps["code"]?["error"] == "generic" }
        for (error, name) in [("EMAIL_NOT_ALLOWED", "invalidEmailAddress"), ("CODE_INVALID", "invalidCode"), ("PHONE_CODE_EXPIRED", "codeExpired"), ("FLOOD_WAIT_9", "limitExceeded"), ("INTERNAL", "generic")] as [(String, Value)] {
            refuse(error)
            backend.submitSecret("12345", step: "code")
            try wait { self.steps["code"]?["error"] == name }
        }
    }

    func testTooManyRecoveryRequestsDoNotOfferToResetTheAccount() throws {
        var events: [String] = []
        try open("password", .passwordEntry(hint: "", number: nil, code: nil, suggestReset: false, syncContacts: false))
        refuse("FLOOD_WAIT_9")
        try perform(.authForgotPassword, ["failed", false]) { events.append($0) }
        try wait { self.steps["password"]?["error"] == "limitExceeded" }
        XCTAssertEqual(prompt?["kind"], "")
        XCTAssertEqual(events, [])

        refuse("PASSWORD_RECOVERY_NA")
        try perform(.authForgotPassword, ["failed", false]) { events.append($0) }
        try wait { self.prompt?["kind"] == "recoveryMailFailed" }
        XCTAssertEqual(events, ["failed"])
    }

    func testARefusedAccountResetNamesItsReason() throws {
        for (error, name) in [("2FA_RECENT_CONFIRM", "limitExceeded"), ("INTERNAL", "generic")] as [(String, Value)] {
            refuse(error)
            try perform(.authPerformAccountReset)
            try wait { self.prompt?["kind"] == "refused" && self.prompt?["value"] == name }
        }
    }
}
#endif
