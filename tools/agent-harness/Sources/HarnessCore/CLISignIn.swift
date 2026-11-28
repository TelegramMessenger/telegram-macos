import Foundation

public struct CLISignInSpec: Equatable, Sendable {
    public let plugin: String
    public let secret: String?
    let prelude: String
    let login: String
    let token: String?
    let account: String
    let logout: String
}

public enum CLISignIn {
    public static let timeout: TimeInterval = 300
    public static let missingCLI = 3
    static let exitMark = "__HARNESS_SIGNIN_EXIT__"
    static let directory = "$HOME/.harness/signin"

    public static let specs: [String: CLISignInSpec] = [
        "github": CLISignInSpec(
            plugin: "github",
            secret: "GITHUB_TOKEN",
            prelude: """
            GH="$HOME/.harness/plugins/github/gh/bin/gh"
            [ -x "$GH" ] || exit \(missingCLI)
            export GH_NO_UPDATE_NOTIFIER=1 GH_PROMPT_DISABLED=1
            unset GITHUB_TOKEN GH_TOKEN
            """,
            login: "\"$GH\" auth login --web --git-protocol https --hostname github.com",
            token: "\"$GH\" auth token --hostname github.com",
            account: "\"$GH\" api user --jq .login",
            logout: "\"$GH\" auth logout --hostname github.com"
        ),
        "fly": CLISignInSpec(
            plugin: "fly",
            secret: "FLY_API_TOKEN",
            prelude: """
            FLY="$HOME/.harness/plugins/fly/bin/flyctl"
            [ -x "$FLY" ] || exit \(missingCLI)
            export FLY_NO_UPDATE_CHECK=1
            unset FLY_API_TOKEN FLY_ACCESS_TOKEN
            """,
            login: "\"$FLY\" auth login",
            token: "\"$FLY\" auth token || sed -n 's/^access_token: *//p' \"$HOME/.fly/config.yml\"",
            account: "\"$FLY\" auth whoami",
            logout: "\"$FLY\" auth logout"
        ),
        "railway": CLISignInSpec(
            plugin: "railway",
            secret: nil,
            prelude: """
            export PATH="$(cat "$HOME/.harness/plugins/railway/node-bin" 2>/dev/null || echo "$HOME/.harness/node/bin"):$PATH"
            RAILWAY="$HOME/.harness/plugins/railway/node_modules/.bin/railway"
            [ -x "$RAILWAY" ] || exit \(missingCLI)
            unset RAILWAY_TOKEN RAILWAY_API_TOKEN
            """,
            login: "\"$RAILWAY\" login --browserless",
            token: nil,
            account: "\"$RAILWAY\" whoami",
            logout: "\"$RAILWAY\" logout"
        ),
    ]

    public static func spec(_ plugin: String) -> CLISignInSpec? {
        return specs[plugin]
    }

    static func file(_ spec: CLISignInSpec) -> String {
        return "\(directory)/\(spec.plugin)"
    }

    static func startScript(_ spec: CLISignInSpec) -> String {
        let base = file(spec)
        return """
        mkdir -p "\(directory)"; rm -f "\(base).log" "\(base).code" "\(base).pid"
        cat > "\(base).sh" <<'HARNESS_SIGNIN'
        \(spec.prelude)
        \(spec.login)
        HARNESS_SIGNIN
        \(spec.prelude)
        setsid -f bash -c 'echo $$ > "$1.pid"; bash "$1.sh" > "$1.log" 2>&1 < /dev/null; echo $? > "$1.code"' _ "\(base)" > /dev/null 2>&1 < /dev/null
        echo started
        """
    }

    static func pollScript(_ spec: CLISignInSpec) -> String {
        let base = file(spec)
        return "tail -c 8000 \"\(base).log\" 2>/dev/null; printf '\\n%s' '\(exitMark)'; cat \"\(base).code\" 2>/dev/null; true"
    }

    static func cancelScript(_ spec: CLISignInSpec) -> String {
        let base = file(spec)
        return "if [ -f \"\(base).pid\" ]; then p=$(cat \"\(base).pid\"); kill -TERM -- -\"$p\" 2>/dev/null || kill -TERM \"$p\" 2>/dev/null; fi; rm -f \"\(base).sh\" \"\(base).pid\"; true"
    }

    static func cleanupScript(_ spec: CLISignInSpec) -> String {
        let base = file(spec)
        return "rm -f \"\(base).sh\" \"\(base).log\" \"\(base).code\" \"\(base).pid\"; true"
    }

    static func commandScript(_ spec: CLISignInSpec, _ command: String) -> String {
        return "\(spec.prelude)\n{ \(command); } 2>/dev/null"
    }

    public struct Poll: Equatable {
        public var output: String
        public var exitCode: Int?
    }

    static func poll(_ text: String) -> Poll {
        guard let range = text.range(of: exitMark, options: .backwards) else {
            return Poll(output: text, exitCode: nil)
        }
        let code = text[range.upperBound...].trimmingCharacters(in: .whitespacesAndNewlines)
        var output = String(text[..<range.lowerBound])
        if output.hasSuffix("\n") {
            output.removeLast()
        }
        return Poll(output: output, exitCode: Int(code))
    }

    static func stripANSI(_ text: String) -> String {
        return text.replacingOccurrences(of: "\u{1B}\\[[0-9;?]*[ -/]*[@-~]", with: "", options: .regularExpression)
    }

    public struct Prompt: Equatable {
        public var url: URL?
        public var code: String?
    }

    public static func prompt(_ output: String) -> Prompt {
        let text = stripANSI(output)
        var prompt = Prompt()
        if let match = text.range(of: "https?://[^\\s\"'<>`]+", options: .regularExpression) {
            let raw = String(text[match]).trimmingCharacters(in: CharacterSet(charactersIn: ".,;:)]"))
            prompt.url = URL(string: raw)
        }
        if let regex = try? NSRegularExpression(pattern: "code[^:\\n]{0,40}:\\s*([A-Za-z0-9]{3,}(?:-[A-Za-z0-9]{2,})*)", options: [.caseInsensitive]),
           let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
           let range = Range(match.range(at: 1), in: text) {
            prompt.code = String(text[range])
        }
        return prompt
    }

    static func lastLine(_ output: String) -> String? {
        return stripANSI(output).split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.last { !$0.isEmpty }
    }

    static func token(_ output: String) -> String? {
        guard let line = lastLine(output), line.count >= 20, line.rangeOfCharacter(from: .whitespaces) == nil else {
            return nil
        }
        return line
    }

    public static func redact(_ text: String) -> String {
        return text.replacingOccurrences(of: "(gh[opsur]_[A-Za-z0-9_]{16,}|github_pat_[A-Za-z0-9_]{16,}|fo1_[A-Za-z0-9_-]{16,}|FlyV1 [^\\s]+)", with: "•••", options: .regularExpression)
    }

    static func failure(_ output: String, code: Int) -> String {
        let line = lastLine(output).map(redact) ?? "exit \(code)"
        return CoreL10n.tr("cLISignIn.sign.in.didn.t.finish", CoreL10n.argument(line)) //TODOLANG
    }
}

public final class CLISignInSession: @unchecked Sendable {
    public enum State: Equatable, Sendable {
        case installing
        case starting
        case waiting(url: URL?, code: String?)
        case finishing
        case connected(account: String?)
        case failed(String)
        case cancelled
    }

    public typealias Run = (_ command: String, _ timeout: Int) -> Result<VMCommandResult, HarnessFailure>

    public let spec: CLISignInSpec
    private let run: Run
    private let install: () -> Result<Void, HarnessFailure>
    private let save: (_ name: String, _ value: String) -> Bool
    private let log: (String) -> Void
    private let pollInterval: TimeInterval
    private let timeout: TimeInterval
    private let lock = NSLock()
    private var cancelled = false
    private var current: State = .starting
    public var onChange: ((State) -> Void)?

    public init(spec: CLISignInSpec, run: @escaping Run, install: @escaping () -> Result<Void, HarnessFailure>, save: @escaping (_ name: String, _ value: String) -> Bool, log: @escaping (String) -> Void = { _ in }, pollInterval: TimeInterval = 1.5, timeout: TimeInterval = CLISignIn.timeout) {
        self.spec = spec
        self.run = run
        self.install = install
        self.save = save
        self.log = log
        self.pollInterval = pollInterval
        self.timeout = timeout
    }

    public var state: State {
        lock.lock()
        defer { lock.unlock() }
        return current
    }

    private var isCancelled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return cancelled
    }

    private func set(_ state: State) {
        lock.lock()
        guard !cancelled || state == .cancelled else {
            lock.unlock()
            return
        }
        let changed = current != state
        current = state
        lock.unlock()
        if changed {
            onChange?(state)
        }
    }

    public func start() {
        DispatchQueue.global(qos: .userInitiated).async { [self] in
            work()
        }
    }

    public func cancel() {
        lock.lock()
        switch current {
        case .finishing, .connected, .failed:
            lock.unlock()
            return
        default:
            break
        }
        let wasCancelled = cancelled
        cancelled = true
        lock.unlock()
        guard !wasCancelled else {
            return
        }
        _ = run(CLISignIn.cancelScript(spec), 15)
        log("\(spec.plugin): browser sign-in cancelled")
        set(.cancelled)
    }

    func work() {
        log("\(spec.plugin): browser sign-in started")
        set(.starting)
        var installed = false
        while true {
            guard !isCancelled else { return }
            switch run(CLISignIn.startScript(spec), 30) {
            case let .failure(error):
                return fail(error.message)
            case let .success(result) where result.code == CLISignIn.missingCLI && !installed:
                set(.installing)
                installed = true
                if case let .failure(error) = install() {
                    return fail(error.message)
                }
                continue
            case let .success(result) where result.code != 0:
                return fail(result.code == CLISignIn.missingCLI ? CoreL10n.tr("cLISignIn.the.tools.aren.t.in.the.vm.after", CoreL10n.argument(spec.plugin)) : CLISignIn.failure(result.output, code: result.code)) //TODOLANG
            case .success:
                break
            }
            break
        }
        let deadline = Date().addingTimeInterval(timeout)
        while true {
            guard !isCancelled else { return }
            guard Date() < deadline else {
                _ = run(CLISignIn.cancelScript(spec), 15)
                return fail(CoreL10n.tr("cLISignIn.sign.in.timed.out.try.again.and.finish", CoreL10n.argument(Int(timeout / 60)))) //TODOLANG
            }
            guard case let .success(result) = run(CLISignIn.pollScript(spec), 15) else {
                Thread.sleep(forTimeInterval: pollInterval)
                continue
            }
            let poll = CLISignIn.poll(result.output)
            let prompt = CLISignIn.prompt(poll.output)
            if let code = poll.exitCode {
                guard code == 0 else {
                    _ = run(CLISignIn.cleanupScript(spec), 15)
                    return fail(CLISignIn.failure(poll.output, code: code))
                }
                break
            }
            if prompt.url != nil || prompt.code != nil {
                set(.waiting(url: prompt.url, code: prompt.code))
            }
            Thread.sleep(forTimeInterval: pollInterval)
        }
        lock.lock()
        let late = cancelled
        if !late {
            current = .finishing
        }
        lock.unlock()
        if late {
            _ = run(CLISignIn.commandScript(spec, spec.logout), 30)
            log("\(spec.plugin): the browser sign-in finished as it was cancelled; signed the CLI out again")
            return
        }
        onChange?(.finishing)
        _ = run(CLISignIn.cleanupScript(spec), 15)
        if let secret = spec.secret, let command = spec.token {
            guard case let .success(result) = run(CLISignIn.commandScript(spec, command), 30), let token = CLISignIn.token(result.output) else {
                return fail(CoreL10n.tr("cLISignIn.signed.in.but.dictator.couldn.t.read.the")) //TODOLANG
            }
            guard save(secret, token) else {
                return fail(CoreL10n.tr("cLISignIn.signed.in.but.the.token.couldn.t.be")) //TODOLANG
            }
        }
        var account: String?
        if case let .success(result) = run(CLISignIn.commandScript(spec, spec.account), 30), result.code == 0 {
            account = CLISignIn.lastLine(result.output).map(CLISignIn.redact)
        }
        log("\(spec.plugin): signed in with the browser\(account.map { " as \($0)" } ?? "")")
        set(.connected(account: account))
    }

    private func fail(_ message: String) {
        log("\(spec.plugin): browser sign-in failed: \(CLISignIn.redact(message))")
        set(.failed(message))
    }

    public static func disconnect(_ spec: CLISignInSpec, run: Run) -> Result<Void, HarnessFailure> {
        return run(CLISignIn.commandScript(spec, spec.logout), 30).flatMap { result in
            guard result.code == 0 || account(spec, run: run) == nil else {
                let detail = CLISignIn.lastLine(result.output).map(CLISignIn.redact) ?? "exit code \(result.code)"
                return .failure(HarnessFailure(CoreL10n.message("cLISignIn.the.logout.in.the.vm.failed", detail))) //TODOLANG
            }
            return .success(())
        }
    }

    public static func account(_ spec: CLISignInSpec, run: Run) -> String? {
        guard case let .success(result) = run(CLISignIn.commandScript(spec, spec.account), 30), result.code == 0 else {
            return nil
        }
        return CLISignIn.lastLine(result.output).map(CLISignIn.redact)
    }
}
