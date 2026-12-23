@testable import ClientApp
import Foundation
import LoomCore
import LoomTelegramAPI
import SwiftSignalKit
import TelegramCore
import TelegramEngineBackend
import XCTest

final class ClientTwoStepTests: XCTestCase {
    private final class Refusing: LoomPasswordRequests {
        var configuration: Signal<TwoStepVerificationConfiguration, NoError> = .single(.notSet(pendingEmail: nil))
        var check: Signal<(email: String, hasSecureValues: Bool), AuthorizationPasswordVerificationError> = .fail(.generic)
        var update = UpdateTwoStepVerificationPasswordError.generic
        var confirm = ConfirmTwoStepRecoveryEmailError.generic
        var recover = PasswordRecoveryError.generic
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
        func requestTwoStepVerificationPasswordRecoveryCode() -> Signal<String, RequestTwoStepVerificationPasswordRecoveryCodeError> { .fail(.limitExceeded) }
        func performPasswordRecovery(code: String, updatedPassword: UpdatedTwoStepVerificationPassword) -> Signal<RecoveredAccountData, PasswordRecoveryError> { .fail(recover) }
        func requestTwoStepPasswordReset() -> Signal<RequestTwoStepPasswordResetResult, NoError> { .single(reset) }
        func declineTwoStepPasswordReset() -> Signal<Never, NoError> { .complete() }
    }

    private func send(_ operation: LoomAppDataAction, _ arguments: [Value] = [], typed: String = "", to page: ClientTwoStep, _ answered: @escaping ([Value]) -> Void = { _ in }) throws {
        page.perform(try XCTUnwrap(LoomActionRequest(operation, arguments)), LoomCall { _, values in answered(values) }) { _, _ in typed }
    }

    private func answer(_ operation: LoomAppDataAction, _ arguments: [Value] = [], typed: String = "", from page: ClientTwoStep) throws -> [Value] {
        var answers: [[Value]] = []
        try send(operation, ["answered"] + arguments, typed: typed, to: page) { answers.append($0) }
        let end = Date().addingTimeInterval(10)
        while answers.isEmpty, Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        XCTAssertEqual(answers.count, 1)
        return answers.first ?? []
    }

    func testEveryErrorOfTheServerHasItsOwnAnswer() throws {
        let server = Refusing(), page = ClientTwoStep(LoomPasswordFlow.Credentials(), server)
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
        XCTAssertEqual(try answer(.twoStepRecoveryCode, from: page), ["generic", ""])
    }

    func testARefusedPasswordIsNotKept() throws {
        let server = Refusing(), page = ClientTwoStep(LoomPasswordFlow.Credentials(), server)
        _ = try answer(.twoStepCheck, typed: "guess", from: page)
        _ = try answer(.twoStepSetEmail, ["me@example.com"], from: page)
        XCTAssertEqual(server.current, "")
    }

    func testOnlyAPasswordTheServerTookOpensTheRest() throws {
        let server = ClientSamplePasswords(), page = ClientTwoStep(LoomPasswordFlow.Credentials(), server)
        XCTAssertEqual(try answer(.twoStepCheck, typed: "guess", from: page), [["error": "invalidPassword"]])
        XCTAssertEqual(try answer(.twoStepDisable, from: page), ["generic"])
        XCTAssertEqual(try answer(.twoStepCheck, typed: "sample", from: page), [["error": "", "email": "alex@example.com", "hasSecureValues": false, "pendingEmail": .null]])
        XCTAssertEqual(try answer(.twoStepDisable, from: page), [""])
        XCTAssertNil(server.password)
        XCTAssertEqual(try answer(.twoStepConfiguration, from: page), [["set": false, "pendingEmail": .null]])
    }

    func testANewPasswordIsTypedTwiceAndForgottenWithItsPage() throws {
        let server = ClientSamplePasswords(), credentials = LoomPasswordFlow.Credentials(), manage = ClientTwoStep(credentials, server), again = ClientTwoStep(credentials, server)
        var first: ClientTwoStep? = ClientTwoStep(credentials, server)
        _ = try answer(.twoStepCheck, typed: "sample", from: manage)
        try send(.twoStepHoldPassword, typed: "first", to: XCTUnwrap(first))
        XCTAssertEqual(try answer(.twoStepMatchPassword, typed: "second", from: again), [false])
        XCTAssertEqual(try answer(.twoStepMatchPassword, typed: "first", from: again), [true])
        XCTAssertEqual(try answer(.twoStepSetPassword, [true, "a hint", ""], from: again), [["error": "", "result": "password", "pendingEmail": .null]])
        XCTAssertEqual([server.password, server.hint, server.email], ["first", "a hint", "alex@example.com"])
        XCTAssertEqual(try answer(.twoStepMatchPassword, typed: "", from: again), [true])
        try send(.twoStepHoldPassword, typed: "third", to: XCTUnwrap(first))
        first = nil
        XCTAssertEqual(try answer(.twoStepMatchPassword, typed: "third", from: again), [false])
        XCTAssertEqual(try answer(.twoStepSetEmail, ["new@example.com"], from: manage), [["error": "", "result": "password", "pendingEmail": ["pattern": "n***@example.com", "codeLength": 5]]])
        XCTAssertEqual(try answer(.twoStepConfirmEmail, ["12345"], from: manage), [""])
        XCTAssertEqual(server.email, "new@example.com")
    }

    func testALateAnswerChangesNothing() throws {
        let server = Refusing(), configuration = Promise<TwoStepVerificationConfiguration>(), check = Promise<(email: String, hasSecureValues: Bool)>()
        (server.configuration, server.check) = (configuration.get(), check.get() |> castError(AuthorizationPasswordVerificationError.self))
        var page: ClientTwoStep? = ClientTwoStep(LoomPasswordFlow.Credentials(), server), answers: [String] = []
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

    func testOnlyTwoStepPagesFollowEachOther() throws {
        let step = try XCTUnwrap(ClientTwoStep.Step(["settings.twostep.entry", ["mode": "setup"], true, true, "Your Password"]))
        XCTAssertEqual([step.id, step.title], ["settings.twostep.entry", "Your Password"])
        XCTAssertEqual(step.state, ["mode": "setup"])
        XCTAssertTrue(step.replaces)
        XCTAssertEqual(ClientTwoStep.Step(["settings.twostep.reset", ["pattern": "a***"], false, true])?.replaces, false)
        for request in [["settings.privacy", [:], false, true], ["settings.twostep"], "settings.twostep", ["settings.twostep", "state", false, true]] as [Value] { XCTAssertNil(ClientTwoStep.Step(request)) }
    }

    private func opened(_ options: String...) throws -> SampleApp {
        let sample = try SampleApp(self, options)
        try sample.open("privacy", "Privacy and Security")
        try sample.settle("status") { sample.texts("twoStep") == ["Two-Step Verification", "On"] }
        try sample.open("twoStep", "Two-Step Verification")
        try sample.settle("field") { sample.shows("password") }
        return sample
    }

    private func enter(_ text: String, _ next: String, _ sample: SampleApp, key: Bool = true) throws {
        try sample.settle("focused field") { sample.page?.editing == true }
        sample.type(text)
        if key { sample.press("enter") }
        try sample.settle(next) { sample.shows(next) || sample.title == next }
    }

    func testAPasswordIsCheckedChangedAndTurnedOff() throws {
        let sample = try opened()
        try enter("guess", "Invalid password. Please try again.", sample)
        try enter("sample", "remove", sample)
        try sample.open("change", "Change Password")
        try enter("typed once", "Please re-enter your password", sample)
        weak var typed = sample.page
        try enter("typed twice", "Passwords don't match. Please try again.", sample)
        XCTAssertEqual(sample.page?.value("valueLength"), 11)
        try enter("typed once", "Password Hint", sample)
        try enter("a new hint", "remove", sample)
        XCTAssertNil(typed)
        try sample.back("Privacy and Security")
        try sample.open("twoStep", "Two-Step Verification")
        try sample.settle("new hint") { sample.page?.value("config").fields?["hint"] == "a new hint" }
        try enter("typed once", "remove", sample)
        try sample.tap("remove")
        try sample.tap("dialog-ok")
        try sample.settle("page without a password") { sample.shows("setPassword") }
        try sample.back("Privacy and Security")
        try sample.settle("status") { sample.texts("twoStep") == ["Two-Step Verification", "Off"] }
    }

    func testAForgottenPasswordIsResetAndSetAgainWithAnEmail() throws {
        let sample = try opened()
        XCTAssertEqual(sample.page?.send("link", ["forgot"]), true)
        try sample.settle("recovery") { sample.title == "Email Code" && sample.shows("code") }
        try enter("54321", "Invalid code. Please try again.", sample)
        try enter("12345", "setPassword", sample)
        try sample.tap("setPassword")
        try sample.settle("setup") { sample.shows("value") }
        try enter("typed", "Please re-enter your password", sample)
        try enter("typed", "Password Hint", sample)
        try enter("", "Recovery Email", sample)
        try enter("nobody", "Please enter a valid email address.", sample)
        try enter("me@example.com", "Please enter the code we've just emailed to me@example.com.", sample)
        try enter("12345", "Change Recovery Email", sample, key: false)
        try sample.back("Privacy and Security")
        try sample.settle("status") { sample.texts("twoStep") == ["Two-Step Verification", "On"] }
    }

    func testEveryRefusalIsShown() throws {
        let sample = try opened()
        for (error, text) in [("invalidPassword", "Invalid password. Please try again."), ("limitExceeded", "You have entered an invalid password too many times. Please try again later."), ("generic", "An error occurred. Please try again later.")] {
            XCTAssertEqual(sample.page?.send("checked", [["error": .string(error)]]), true)
            try sample.settle(text) { sample.shows(text) }
        }
        XCTAssertEqual(sample.page?.send("resetDone", [["result": "limit", "at": 1_798_000_000]]), true)
        try sample.settle("limit") { sample.dialog.hasPrefix("Unable to reset password, please try again at ") }
        XCTAssertTrue(sample.dialog.contains(where: \.isNumber), sample.dialog)
    }

    func testAPasswordIsInNoPageLogOrFile() throws {
        var logged: [String] = []
        Log.record = { logged.append($0) }
        defer { (Log.record, Log.verbose) = (nil, false) }
        let secret = "typed-secret-1", sample = try opened("--verbose")
        try enter(secret, "Invalid password. Please try again.", sample)
        XCTAssertEqual(sample.page?.value("pwdLength"), 14)
        XCTAssertTrue(sample.texts().contains("Invalid password. Please try again."))
        XCTAssertFalse(sample.texts().contains { $0.contains(secret) })
        try enter("sample", "remove", sample)
        try sample.open("change", "Change Password")
        try enter(secret, "Please re-enter your password", sample)
        try enter(secret, "Password Hint", sample)
        try enter("a new hint", "remove", sample)
        XCTAssertFalse(logged.isEmpty)
        XCTAssertFalse(logged.contains { $0.contains(secret) })
        let files = try sample.written()
        XCTAssertTrue(files.contains { $0.name.contains("client-tests-logs") })
        XCTAssertEqual(files.filter { $0.data.range(of: Data(secret.utf8)) != nil }.map(\.name), [])
    }
}
