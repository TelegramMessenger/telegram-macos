import LoomCore
import LoomTelegramAPI
import SwiftSignalKit
import TelegramCore
@testable import TelegramEngineBackend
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

    private func send(_ operation: LoomAppDataAction, _ arguments: [Value] = [], typed: String = "", to page: LoomPasswordFlow, _ server: Refusing, _ answered: @escaping ([Value]) -> Void = { _ in }) throws {
        page.perform(try XCTUnwrap(LoomActionRequest(operation, arguments)), LoomCall { _, values in answered(values) }, server) { _, _ in typed }
    }

    private func answer(_ operation: LoomAppDataAction, _ arguments: [Value] = [], typed: String = "", from page: LoomPasswordFlow, _ server: Refusing) throws -> [Value] {
        var answers: [[Value]] = []
        try send(operation, ["answered"] + arguments, typed: typed, to: page, server) { answers.append($0) }
        let end = Date().addingTimeInterval(10)
        while answers.isEmpty, Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        XCTAssertEqual(answers.count, 1)
        return answers.first ?? []
    }

    func testEveryErrorOfTheServerHasItsOwnAnswer() throws {
        let server = Refusing(), page = LoomPasswordFlow(LoomPasswordFlow.Credentials())
        for (error, name) in [(.invalidPassword, "invalidPassword"), (.limitExceeded, "limitExceeded"), (.generic, "generic")] as [(AuthorizationPasswordVerificationError, Value)] {
            server.check = .fail(error)
            XCTAssertEqual(try answer(.twoStepCheck, from: page, server), [["error": name]])
        }
        for (error, name) in [(.invalidEmail, "invalidEmail"), (.generic, "generic")] as [(UpdateTwoStepVerificationPasswordError, Value)] {
            server.update = error
            XCTAssertEqual(try answer(.twoStepSetPassword, [false, "", ""], from: page, server), [["error": name]])
            XCTAssertEqual(try answer(.twoStepSetEmail, ["me@example.com"], from: page, server), [["error": name]])
            XCTAssertEqual(try answer(.twoStepDisable, from: page, server), ["generic"])
        }
        for (error, name) in [(.invalidEmail, "invalidEmail"), (.invalidCode, "invalidCode"), (.expired, "expired"), (.flood, "flood"), (.generic, "generic")] as [(ConfirmTwoStepRecoveryEmailError, Value)] {
            server.confirm = error
            XCTAssertEqual(try answer(.twoStepConfirmEmail, ["1"], from: page, server), [name])
        }
        for (error, name) in [(.invalidCode, "invalidCode"), (.expired, "expired"), (.limitExceeded, "limitExceeded"), (.generic, "generic")] as [(PasswordRecoveryError, Value)] {
            server.recover = error
            XCTAssertEqual(try answer(.twoStepRecover, ["1"], from: page, server), [name])
        }
        for (result, name, at) in [(.done, "done", 0), (.waitingForReset(resetAtTimestamp: 7), "waiting", 7), (.declined, "declined", 0), (.error(reason: .limitExceeded(retryAtTimestamp: 9)), "limit", 9),
                                   (.error(reason: .generic), "error", 0)] as [(RequestTwoStepPasswordResetResult, Value, Value)] {
            server.reset = result
            XCTAssertEqual(try answer(.twoStepReset, from: page, server), [["result": name, "at": at]])
        }
        for (error, name) in [(.limitExceeded, "limitExceeded"), (.generic, "generic")] as [(RequestTwoStepVerificationPasswordRecoveryCodeError, Value)] {
            server.recoveryCode = error
            XCTAssertEqual(try answer(.twoStepRecoveryCode, from: page, server), [name, ""])
        }
    }

    func testARefusedPasswordIsNotKept() throws {
        let server = Refusing(), page = LoomPasswordFlow(LoomPasswordFlow.Credentials())
        _ = try answer(.twoStepCheck, typed: "guess", from: page, server)
        _ = try answer(.twoStepSetEmail, ["me@example.com"], from: page, server)
        XCTAssertEqual(server.current, "")
    }

    func testALateAnswerChangesNothing() throws {
        let server = Refusing(), configuration = Promise<TwoStepVerificationConfiguration>(), check = Promise<(email: String, hasSecureValues: Bool)>()
        (server.configuration, server.check) = (configuration.get(), check.get() |> castError(AuthorizationPasswordVerificationError.self))
        var page: LoomPasswordFlow? = LoomPasswordFlow(LoomPasswordFlow.Credentials()), answers: [String] = []
        try send(.twoStepCheck, ["checked"], to: XCTUnwrap(page), server) { _ in answers.append("first check") }
        try send(.twoStepCheck, ["checked"], to: XCTUnwrap(page), server) { _ in answers.append("second check") }
        configuration.set(.single(.notSet(pendingEmail: nil)))
        check.set(.single(("", false)))
        XCTAssertEqual(answers, ["second check"])
        configuration.set(.never())
        try send(.twoStepConfiguration, ["configured"], to: XCTUnwrap(page), server) { _ in answers.append("closed page") }
        page = nil
        configuration.set(.single(.notSet(pendingEmail: nil)))
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        XCTAssertEqual(answers, ["second check"])
    }
}
