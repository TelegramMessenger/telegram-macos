import LoomApp
import LoomTelegramAPI
@testable import SettingsUI
import SwiftSignalKit
import TelegramCore
import XCTest

final class LoomPasswordFlowTests: XCTestCase {
    func testPasswordChangeKeepsTheRecoveryEmailUnlessANewOneIsEntered() {
        XCTAssertNil(LoomPasswordFlow.recoveryEmailUpdate("", changesPassword: true))
        XCTAssertEqual(LoomPasswordFlow.recoveryEmailUpdate("me@example.com", changesPassword: true), "me@example.com")
    }

    func testFirstSetupSendsTheEmailAsEntered() {
        XCTAssertEqual(LoomPasswordFlow.recoveryEmailUpdate("", changesPassword: false), "")
        XCTAssertEqual(LoomPasswordFlow.recoveryEmailUpdate("me@example.com", changesPassword: false), "me@example.com")
    }

    private final class Refusing: LoomPasswordRequests {
        var configuration: Signal<TwoStepVerificationConfiguration, NoError> = .single(.notSet(pendingEmail: nil))
        var check: Signal<(email: String, hasSecureValues: Bool), AuthorizationPasswordVerificationError> = .fail(.generic)
        var update = UpdateTwoStepVerificationPasswordError.generic
        var confirm = ConfirmTwoStepRecoveryEmailError.generic
        var recover = PasswordRecoveryError.generic
        var recoveryCode = RequestTwoStepVerificationPasswordRecoveryCodeError.generic
        var reset = RequestTwoStepPasswordResetResult.declined
        private(set) var current: String?

        func twoStepVerificationConfiguration() -> Signal<TwoStepVerificationConfiguration, NoError> { configuration }
        func twoStepVerificationSettings(password: String) -> Signal<(email: String, hasSecureValues: Bool), AuthorizationPasswordVerificationError> { check }
        func updateTwoStepVerificationPassword(currentPassword: String?, updatedPassword: UpdatedTwoStepVerificationPassword) -> Signal<UpdateTwoStepVerificationPasswordResult, UpdateTwoStepVerificationPasswordError> { .fail(update) }
        func updateTwoStepVerificationEmail(currentPassword: String, updatedEmail: String) -> Signal<UpdateTwoStepVerificationPasswordResult, UpdateTwoStepVerificationPasswordError> {
            current = currentPassword
            return .fail(update)
        }
        func confirmTwoStepRecoveryEmail(code: String) -> Signal<Never, ConfirmTwoStepRecoveryEmailError> { .fail(confirm) }
        func requestTwoStepVerificationPasswordRecoveryCode() -> Signal<String, RequestTwoStepVerificationPasswordRecoveryCodeError> { .fail(recoveryCode) }
        func performPasswordRecovery(code: String, updatedPassword: UpdatedTwoStepVerificationPassword) -> Signal<RecoveredAccountData, PasswordRecoveryError> { .fail(recover) }
        func requestTwoStepPasswordReset() -> Signal<RequestTwoStepPasswordResetResult, NoError> { .single(reset) }
        func declineTwoStepPasswordReset() -> Signal<Never, NoError> { .complete() }
    }

    private func send(_ operation: LoomAppDataAction, _ arguments: [Value] = [], to page: LoomPasswordFlow, _ answered: @escaping ([Value]) -> Void = { _ in }) throws {
        page.perform(try XCTUnwrap(LoomActionRequest(operation, arguments)), call: LoomCall { _, values in answered(values) })
    }

    private func answer(_ operation: LoomAppDataAction, _ arguments: [Value] = [], from page: LoomPasswordFlow) throws -> [Value] {
        var answers: [[Value]] = []
        try send(operation, ["answered"] + arguments, to: page) { answers.append($0) }
        let end = Date().addingTimeInterval(10)
        while answers.isEmpty, Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        XCTAssertEqual(answers.count, 1)
        return answers.first ?? []
    }

    func testEveryErrorOfTheServerHasItsOwnAnswer() throws {
        let server = Refusing(), page = LoomPasswordFlow(server) { _, _ in "guess" }
        for (error, name) in [(.invalidPassword, "invalidPassword"), (.limitExceeded, "limitExceeded"), (.generic, "generic")] as [(AuthorizationPasswordVerificationError, Value)] {
            server.check = .fail(error)
            XCTAssertEqual(try answer(.twoStepCheck, from: page), [["error": name]])
        }
        for (error, name) in [(.invalidEmail, "invalidEmail"), (.generic, "generic")] as [(UpdateTwoStepVerificationPasswordError, Value)] {
            server.update = error
            XCTAssertEqual(try answer(.twoStepSetPassword, [false, "", ""], from: page), [["error": name]])
            XCTAssertEqual(try answer(.twoStepSetEmail, ["me@example.com"], from: page), [["error": name]])
            XCTAssertEqual(try answer(.twoStepDisable, from: page), ["generic"])
        }
        for (error, name) in [(.invalidEmail, "invalidEmail"), (.invalidCode, "invalidCode"), (.expired, "expired"), (.flood, "flood"), (.generic, "generic")] as [(ConfirmTwoStepRecoveryEmailError, Value)] {
            server.confirm = error
            XCTAssertEqual(try answer(.twoStepConfirmEmail, ["1"], from: page), [name])
        }
        for (error, name) in [(.invalidCode, "invalidCode"), (.expired, "expired"), (.limitExceeded, "limitExceeded"), (.generic, "generic")] as [(PasswordRecoveryError, Value)] {
            server.recover = error
            XCTAssertEqual(try answer(.twoStepRecover, ["1"], from: page), [name])
        }
        for (result, name, at) in [(.done, "done", 0), (.waitingForReset(resetAtTimestamp: 7), "waiting", 7), (.declined, "declined", 0), (.error(reason: .limitExceeded(retryAtTimestamp: 9)), "limit", 9),
                                   (.error(reason: .generic), "error", 0)] as [(RequestTwoStepPasswordResetResult, Value, Value)] {
            server.reset = result
            XCTAssertEqual(try answer(.twoStepReset, from: page), [["result": name, "at": at]])
        }
        for (error, name) in [(.limitExceeded, "limitExceeded"), (.generic, "generic")] as [(RequestTwoStepVerificationPasswordRecoveryCodeError, Value)] {
            server.recoveryCode = error
            XCTAssertEqual(try answer(.twoStepRecoveryCode, from: page), [name, ""])
        }
    }

    func testARefusedPasswordIsNotKept() throws {
        let server = Refusing(), page = LoomPasswordFlow(server) { _, _ in "guess" }
        _ = try answer(.twoStepCheck, from: page)
        _ = try answer(.twoStepSetEmail, ["me@example.com"], from: page)
        XCTAssertEqual(server.current, "")
    }

    func testWithoutAFieldNothingIsCheckedOrMatched() throws {
        let server = Refusing(), page = LoomPasswordFlow(server) { _, _ in nil }
        server.check = .single(("", false))
        XCTAssertEqual(try answer(.twoStepCheck, from: page), [["error": "generic"]])
        try send(.twoStepHoldPassword, to: page)
        XCTAssertEqual(try answer(.twoStepMatchPassword, from: page), [false])
    }

    func testALateAnswerChangesNothing() throws {
        let server = Refusing(), configuration = Promise<TwoStepVerificationConfiguration>(), check = Promise<(email: String, hasSecureValues: Bool)>()
        (server.configuration, server.check) = (configuration.get(), check.get() |> castError(AuthorizationPasswordVerificationError.self))
        var page: LoomPasswordFlow? = LoomPasswordFlow(server) { _, _ in "guess" }, answers: [String] = []
        try send(.twoStepCheck, ["checked"], to: XCTUnwrap(page)) { _ in answers.append("first check") }
        try send(.twoStepCheck, ["checked"], to: XCTUnwrap(page)) { _ in answers.append("second check") }
        configuration.set(.single(.notSet(pendingEmail: nil)))
        check.set(.single(("", false)))
        XCTAssertEqual(answers, ["second check"])
        configuration.set(.never())
        try send(.twoStepConfiguration, ["configured"], to: XCTUnwrap(page)) { _ in answers.append("closed page") }
        page = nil
        configuration.set(.single(.notSet(pendingEmail: nil)))
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        XCTAssertEqual(answers, ["second check"])
    }
}
