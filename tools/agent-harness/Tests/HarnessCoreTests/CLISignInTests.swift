import XCTest
@testable import HarnessCore

final class CLISignInTests: XCTestCase {
    func testThePromptIsReadFromEachCLI() {
        let gh = CLISignIn.prompt("\u{1B}[0;33m!\u{1B}[0m First copy your one-time code: \u{1B}[1m1A2B-3C4D\u{1B}[0m\n\u{1B}[1mOpen this URL\u{1B}[0m to continue in your web browser: https://github.com/login/device\n")
        XCTAssertEqual(gh.code, "1A2B-3C4D")
        XCTAssertEqual(gh.url?.absoluteString, "https://github.com/login/device")

        let fly = CLISignIn.prompt("Open this URL in a browser and approve the login:\n\n    https://fly.io/app/auth/cli/0123abcd4567ef\n\nWaiting for session...")
        XCTAssertEqual(fly.url?.absoluteString, "https://fly.io/app/auth/cli/0123abcd4567ef")
        XCTAssertNil(fly.code)

        let railwayOneClick = CLISignIn.prompt("→ Sign in with one click:\n  https://railway.com/activate?code=WXYZ-1234\n→ Or go to https://railway.com/activate and enter this code: WXYZ-1234\nWaiting for sign-in...")
        XCTAssertEqual(railwayOneClick.url?.absoluteString, "https://railway.com/activate?code=WXYZ-1234")
        XCTAssertEqual(railwayOneClick.code, "WXYZ-1234")

        let railway = CLISignIn.prompt("→ Sign in at:\n  https://railway.com/activate\n→ Enter this code:\n  QRST-9876\n")
        XCTAssertEqual(railway.code, "QRST-9876")

        let render = CLISignIn.prompt("Complete login in the Render Dashboard with code: ABCD-EFGH\n\nOpening your browser to:\n\n\thttps://dashboard.render.com/device-authorization/ABCD-EFGH\n\n")
        XCTAssertEqual(render.code, "ABCD-EFGH")
        XCTAssertEqual(render.url?.absoluteString, "https://dashboard.render.com/device-authorization/ABCD-EFGH")

        XCTAssertEqual(CLISignIn.prompt("Starting…"), CLISignIn.Prompt())
    }

    func testADisconnectWhoseLogoutFailedIsNotReportedAsSignedOut() throws {
        let spec = try XCTUnwrap(CLISignIn.spec("github"))
        XCTAssertNoThrow(try CLISignInSession.disconnect(spec, run: { _, _ in .success(VMCommandResult(code: 0, seconds: 0, output: "")) }).get())
        guard case .failure = CLISignInSession.disconnect(spec, run: { command, _ in .success(VMCommandResult(code: command.contains("logout") ? 1 : 0, seconds: 0, output: command.contains("logout") ? "keyring is locked" : "anna")) }) else {
            return XCTFail("a logout that failed while the CLI still answers with an account left it signed in")
        }
        XCTAssertNoThrow(try CLISignInSession.disconnect(spec, run: { command, _ in .success(VMCommandResult(code: command.contains("logout") ? 1 : 4, seconds: 0, output: "not logged in to any hosts")) }).get(), "a CLI that was already signed out is signed out")
        guard case .failure = CLISignInSession.disconnect(spec, run: { _, _ in .failure(HarnessFailure("start the agent first")) }) else {
            return XCTFail("with the VM off nothing was logged out")
        }
    }

    func testThePollSplitsOutputFromTheExitCode() {
        XCTAssertEqual(CLISignIn.poll("waiting\n\(CLISignIn.exitMark)"), CLISignIn.Poll(output: "waiting", exitCode: nil))
        XCTAssertEqual(CLISignIn.poll("done\n\(CLISignIn.exitMark)0\n"), CLISignIn.Poll(output: "done", exitCode: 0))
        XCTAssertEqual(CLISignIn.poll("\(CLISignIn.exitMark)1").exitCode, 1)
    }

    func testTokensAreReadAndNeverShown() {
        XCTAssertEqual(CLISignIn.token("deprecated, use fly tokens\ngho_0123456789abcdefghijABCDEFGHIJ\n"), "gho_0123456789abcdefghijABCDEFGHIJ")
        XCTAssertNil(CLISignIn.token("not logged in to any hosts"))
        XCTAssertNil(CLISignIn.token(""))
        let line = "error: token gho_0123456789abcdefghijABCD and fo1_abcdefghijklmnopqrstuv and FlyV1 fm2_secret,more rejected"
        let redacted = CLISignIn.redact(line)
        XCTAssertFalse(redacted.contains("gho_0123"))
        XCTAssertFalse(redacted.contains("fo1_abc"))
        XCTAssertFalse(redacted.contains("fm2_secret"))
    }

    func testEverySpecHasItsCommands() {
        XCTAssertEqual(Set(CLISignIn.specs.keys), ["github", "fly", "railway"])
        XCTAssertEqual(CLISignIn.spec("github")?.secret, "GITHUB_TOKEN")
        XCTAssertEqual(CLISignIn.spec("fly")?.secret, "FLY_API_TOKEN")
        XCTAssertNil(CLISignIn.spec("railway")?.secret, "Railway's sign-in refreshes itself in the VM, so no expiring token is copied into a secret")
        for spec in CLISignIn.specs.values {
            let start = CLISignIn.startScript(spec)
            XCTAssertTrue(start.contains("setsid -f"))
            XCTAssertTrue(start.contains(spec.login))
            XCTAssertTrue(start.contains("exit \(CLISignIn.missingCLI)"))
        }
    }

    private final class FakeVM: @unchecked Sendable {
        let lock = NSLock()
        var commands: [String] = []
        var cliInstalled = true
        var polls: [String]
        var token = "gho_0123456789abcdefghijABCDEFGHIJ"

        init(polls: [String]) {
            self.polls = polls
        }

        func run(_ command: String, _ timeout: Int) -> Result<VMCommandResult, HarnessFailure> {
            lock.lock()
            defer { lock.unlock() }
            commands.append(command)
            if command.contains("setsid -f") {
                return .success(VMCommandResult(code: cliInstalled ? 0 : CLISignIn.missingCLI, seconds: 0, output: cliInstalled ? "started" : ""))
            }
            if command.contains(CLISignIn.exitMark) {
                let next = polls.count > 1 ? polls.removeFirst() : (polls.first ?? "")
                return .success(VMCommandResult(code: 0, seconds: 0, output: next))
            }
            if command.contains("auth token") {
                return .success(VMCommandResult(code: 0, seconds: 0, output: token + "\n"))
            }
            if command.contains("api user") || command.contains("whoami") {
                return .success(VMCommandResult(code: 0, seconds: 0, output: "octocat\n"))
            }
            return .success(VMCommandResult(code: 0, seconds: 0, output: ""))
        }
    }

    private func session(_ vm: FakeVM, plugin: String = "github", saved: @escaping (String, String) -> Bool = { _, _ in true }, logs: @escaping (String) -> Void = { _ in }, timeout: TimeInterval = 5, installed: @escaping () -> Void = {}) -> CLISignInSession {
        return CLISignInSession(spec: CLISignIn.spec(plugin)!, run: vm.run, install: {
            vm.cliInstalled = true
            installed()
            return .success(())
        }, save: saved, log: logs, pollInterval: 0.001, timeout: timeout)
    }

    func testASignInShowsTheCodeThenSavesTheTokenIntoTheSecret() {
        let vm = FakeVM(polls: [
            "\(CLISignIn.exitMark)",
            "! First copy your one-time code: 1A2B-3C4D\nOpen this URL to continue in your web browser: https://github.com/login/device\n\(CLISignIn.exitMark)",
            "! First copy your one-time code: 1A2B-3C4D\n✓ Logged in as octocat\n\(CLISignIn.exitMark)0",
        ])
        var states: [CLISignInSession.State] = []
        var stored: [String: String] = [:]
        var logs: [String] = []
        let signIn = session(vm, saved: { stored[$0] = $1; return true }, logs: { logs.append($0) })
        signIn.onChange = { states.append($0) }
        signIn.work()
        XCTAssertTrue(states.contains(.waiting(url: URL(string: "https://github.com/login/device"), code: "1A2B-3C4D")))
        XCTAssertEqual(states.last, .connected(account: "octocat"))
        XCTAssertEqual(stored, ["GITHUB_TOKEN": vm.token])
        XCTAssertFalse(logs.joined().contains(vm.token), "the token never reaches the journal")
        XCTAssertFalse(vm.commands.contains { $0.contains(vm.token) })
    }

    func testAMissingCLIIsInstalledFirst() {
        let vm = FakeVM(polls: ["Open this URL in a browser and approve the login:\n    https://fly.io/app/auth/cli/abc\n\(CLISignIn.exitMark)0"])
        vm.cliInstalled = false
        var installs = 0
        var states: [CLISignInSession.State] = []
        let signIn = session(vm, plugin: "fly", installed: { installs += 1 })
        signIn.onChange = { states.append($0) }
        signIn.work()
        XCTAssertEqual(installs, 1)
        XCTAssertTrue(states.contains(.installing))
        XCTAssertEqual(states.last, .connected(account: "octocat"))
    }

    func testAFailedLoginIsReportedWithoutTheToken() {
        let vm = FakeVM(polls: ["error: authorization denied for gho_0123456789abcdefghijABCD\n\(CLISignIn.exitMark)1"])
        var stored = false
        let signIn = session(vm, saved: { _, _ in stored = true; return true })
        signIn.work()
        guard case let .failed(message) = signIn.state else {
            return XCTFail("expected a failure, got \(signIn.state)")
        }
        XCTAssertTrue(message.contains("authorization denied"))
        XCTAssertFalse(message.contains("gho_0123"))
        XCTAssertFalse(stored)
    }

    func testASignInLeftWaitingTimesOutAndStopsTheCLI() {
        let vm = FakeVM(polls: ["→ Sign in at:\n https://railway.com/activate\n→ Enter this code:\n QRST-9876\n\(CLISignIn.exitMark)"])
        let signIn = session(vm, plugin: "railway", timeout: 0.05)
        signIn.work()
        guard case let .failed(message) = signIn.state else {
            return XCTFail("expected a timeout, got \(signIn.state)")
        }
        XCTAssertTrue(message.contains("timed out"))
        XCTAssertTrue(vm.commands.contains { $0.contains("kill -TERM") }, "the waiting CLI is stopped")
    }

    func testCancellingStopsTheCLIAndSavesNothing() {
        let vm = FakeVM(polls: ["! First copy your one-time code: 1A2B-3C4D\nhttps://github.com/login/device\n\(CLISignIn.exitMark)"])
        var stored = false
        let signIn = session(vm, saved: { _, _ in stored = true; return true }, timeout: 10)
        let finished = expectation(description: "finished")
        DispatchQueue.global().async {
            signIn.work()
            finished.fulfill()
        }
        Thread.sleep(forTimeInterval: 0.05)
        signIn.cancel()
        wait(for: [finished], timeout: 5)
        XCTAssertEqual(signIn.state, .cancelled)
        XCTAssertFalse(stored)
        XCTAssertTrue(vm.commands.contains { $0.contains("kill -TERM") })
    }

    func testACancelWhileTheCodeIsBeingReadStaysCancelled() {
        let vm = FakeVM(polls: ["! First copy your one-time code: 1A2B-3C4D\nhttps://github.com/login/device\n\(CLISignIn.exitMark)"])
        var signIn: CLISignInSession?
        var cancelledDuringPoll = false
        signIn = CLISignInSession(spec: CLISignIn.spec("github")!, run: { command, timeout in
            let result = vm.run(command, timeout)
            if command.contains(CLISignIn.exitMark), !cancelledDuringPoll {
                cancelledDuringPoll = true
                signIn?.cancel()
            }
            return result
        }, install: { .success(()) }, save: { _, _ in true }, log: { _ in }, pollInterval: 0.001, timeout: 5)
        signIn?.work()
        XCTAssertTrue(cancelledDuringPoll)
        XCTAssertEqual(signIn?.state, .cancelled, "the code that arrived with the cancel doesn't bring the sign-in back")
    }

    func testACancelAfterTheTokenWasSavedDoesNotLeaveASavedButCancelledSignIn() {
        let vm = FakeVM(polls: ["✓ Logged in as octocat\n\(CLISignIn.exitMark)0"])
        var signIn: CLISignInSession?
        var stored: [String: String] = [:]
        var cancelledLate = false
        signIn = CLISignInSession(spec: CLISignIn.spec("github")!, run: { command, timeout in
            if command.contains("api user"), !cancelledLate {
                cancelledLate = true
                signIn?.cancel()
            }
            return vm.run(command, timeout)
        }, install: { .success(()) }, save: { stored[$0] = $1; return true }, log: { _ in }, pollInterval: 0.001, timeout: 5)
        signIn?.work()
        XCTAssertTrue(cancelledLate)
        XCTAssertEqual(signIn?.state, .connected(account: "octocat"), "once the sign-in is finishing it completes, so the saved token and the CLI login match what the app shows")
        XCTAssertEqual(stored, ["GITHUB_TOKEN": vm.token])
    }

    func testALoginThatEndsAsItIsCancelledIsSignedOutAgain() {
        let vm = FakeVM(polls: ["✓ Logged in as octocat\n\(CLISignIn.exitMark)0"])
        var signIn: CLISignInSession?
        var stored = false
        var cancelled = false
        signIn = CLISignInSession(spec: CLISignIn.spec("github")!, run: { command, timeout in
            let result = vm.run(command, timeout)
            if command.contains(CLISignIn.exitMark), !cancelled {
                cancelled = true
                signIn?.cancel()
            }
            return result
        }, install: { .success(()) }, save: { _, _ in stored = true; return true }, log: { _ in }, pollInterval: 0.001, timeout: 5)
        signIn?.work()
        XCTAssertEqual(signIn?.state, .cancelled)
        XCTAssertFalse(stored)
        let logout = CLISignIn.commandScript(CLISignIn.spec("github")!, CLISignIn.spec("github")!.logout)
        XCTAssertTrue(vm.commands.contains(logout), "the CLI login that landed with the cancel is undone")
    }

    func testARailwaySignInKeepsItsOwnSessionAndSavesNoSecret() {
        let vm = FakeVM(polls: ["✓ Signed in as dev@example.com\n\(CLISignIn.exitMark)0"])
        var stored = false
        let signIn = session(vm, plugin: "railway", saved: { _, _ in stored = true; return true })
        signIn.work()
        XCTAssertEqual(signIn.state, .connected(account: "octocat"))
        XCTAssertFalse(stored)
        XCTAssertFalse(vm.commands.contains { $0.contains("auth token") })
    }
}
