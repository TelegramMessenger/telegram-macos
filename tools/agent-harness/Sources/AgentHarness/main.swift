import Foundation
import HarnessCore

let usage = """
usage: agent-harness <command>

  provision [--force]         download Debian, install Hermes Agent in a VM, save a clean snapshot
  run [--fresh] [--connect]   boot the isolated VM, serve the proxy and the Telegram client socket (Ctrl-C to stop);
                              --connect asks Telegram to pair. Mac scripts that need confirmation are declined here
  plugins [list]              available and installed plugins
  plugins install <id>        install a plugin into the VM (the agent must be stopped)
  ask [--temporary] <chat id> <text>
                              send a message to the running agent as the Telegram client would; --temporary keeps it
                              out of memory, learning and the chat's session, like a temporary chat
  command "/<command> ..."    run a chat command that works without the model, e.g. command "/models"
  model-probe [--repeat n] [--model id] [--text t]
                              time the same model request over HTTP and over one WebSocket connection
  eval [--suite default|quick|team|work|cases|tools|tools-again] [--case id] [--json]
                              run read-only regression tasks through the running agent in separate evaluation
                              chats, append the results to evals.jsonl and compare them with the previous run
  telegram <action> [json]    run one Telegram action in the connected Telegram app (same permissions as the agent)
  telegram selftest [--reads|--all]
                              run Telegram actions against the connected app; writes stay in Saved Messages and a
                              temporary folder and are deleted afterwards. --all also creates and deletes a test group,
                              topic and channel, joins and leaves a public channel, blocks and unblocks @gif.
                              --contact @user adds that non-contact and removes them again; --call @user starts a call
  telegram route [--chats "A|B"] [--chat <id>] [--model <id>] <text>
                              show how a message would be answered straight from Telegram, without reading any messages:
                              which chats it names and what the model makes of it. --chats tests with these names, as people
  reset                       wipe the agent disk and chat sessions; the next run starts clean
  status                      show provisioning, secrets and config
  secret set llm              read the model provider key from stdin into the Keychain
  secret remove llm
  secret env list|set NAME|remove NAME
                              secrets the agent asks for; set reads the value from stdin
  permissions [show]          what the agent may do in Telegram for macOS (enforced by the app); a change that
                              loosens a rule goes to the running Dictator, which asks you on the Mac, and is refused
                              while Dictator isn't running
  permissions set <action> <allow|confirm|deny>
  permissions block|unblock <chat id or @username>
  permissions enable|disable|reset|max-messages <n>|full-access on|off
  mac [show]                  which approved Mac scripts the agent may run
  mac set <script> <allow|confirm|deny>
  mac enable|disable|reset
  config show
  config set <key> <value>    keys: model, allowedModels, dailyRequestLimit, maxTokens, toolsets,
                              llmBaseURL, cpus, memoryMB, diskGB, hermesChannel, internet (on|off),
                              autoApprove (on|off: run VM commands without Hermes approval prompts)

"""

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data("error: \(message)\n".utf8))
    exit(1)
}

func readSecret(prompt: String) -> String {
    if isatty(STDIN_FILENO) != 0 {
        guard let value = getpass(prompt) else { fail("no input") }
        return String(cString: value).trimmingCharacters(in: .whitespacesAndNewlines)
    }
    let data = FileHandle.standardInput.readDataToEndOfFile()
    return (String(data: data, encoding: .utf8) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
}

func finish(_ harness: Harness) -> (Result<Void, Error>) -> Void {
    return { result in
        harness.journal.flush()
        switch result {
        case .success:
            exit(0)
        case let .failure(error):
            fail("\(error)")
        }
    }
}

var arguments = Array(CommandLine.arguments.dropFirst())
if arguments.first == MacControl.serveArgument {
    MacControl.serve()
}
if arguments.first == MediaWorker.serveArgument {
    MediaWorker.serve()
}
MediaWorker.shared.executable = Bundle.main.executableURL
guard let command = arguments.first else {
    print(usage, terminator: "")
    exit(0)
}
arguments.removeFirst()

let instanceLock = InstanceLock.forHarness()
if command == "run", !instanceLock.acquire(waiting: 5) {
    print("another harness is already running" + (instanceLock.owner.map { " (pid \($0))" } ?? ""))
    exit(1)
}

do {
    let harness = try Harness()
    switch command {
    case "provision":
        harness.provision(force: arguments.contains("--force"), completion: finish(harness))
        dispatchMain()
    case "run":
        if arguments.contains("--connect") {
            harness.pairingRequested = true
        }
        harness.run(fresh: arguments.contains("--fresh"), completion: finish(harness))
        dispatchMain()
    case "plugins":
        switch arguments.first {
        case "list", nil:
            let store = harness.plugins
            for plugin in HarnessPlugins.all {
                print("\(plugin.id.padding(toLength: 10, withPad: " ", startingAt: 0)) \(store.isInstalled(plugin.id) ? "installed" : "available")  \(plugin.summary)")
            }
        case "install":
            guard arguments.count == 2 else { fail("usage: agent-harness plugins install <id>") }
            harness.installPlugin(id: arguments[1], completion: finish(harness))
            dispatchMain()
        default:
            fail("usage: agent-harness plugins list|install <id>")
        }
    case "model-probe":
        var json: [String: Any] = [:]
        var rest = arguments
        for flag in ["--repeat", "--model", "--text", "--idle"] {
            if let index = rest.firstIndex(of: flag), rest.indices.contains(index + 1) {
                json[String(flag.dropFirst(2))] = flag == "--repeat" || flag == "--idle" ? (Int(rest[index + 1]) ?? 3) as Any : rest[index + 1] as Any
                rest.removeSubrange(index ... index + 1)
            }
        }
        if rest.contains("--big") {
            json["big"] = true
        }
        if rest.contains("--pings") {
            json["pings"] = true
        }
        let response = try UnixSocketClient.request(socket: harness.paths.agentSocket.path, method: "POST", path: "/v1/model-probe", json: json, timeout: 600)
        print(String(decoding: response.body, as: UTF8.self))
    case "command":
        guard !arguments.isEmpty else { fail("usage: agent-harness command \"/models\"") }
        let response = try UnixSocketClient.request(socket: harness.paths.agentSocket.path, method: "POST", path: "/v1/command", json: ["text": arguments.joined(separator: " ")], timeout: 60)
        let object = (try? JSONSerialization.jsonObject(with: response.body)) as? [String: Any]
        guard response.status == 200, object?["handled"] as? Bool == true, let reply = object?["reply"] as? String else {
            fail("\(response.status): \(object?["error"] as? String ?? "not a command")")
        }
        print(reply)
    case "ask":
        let temporary = arguments.first == "--temporary"
        let arguments = temporary ? Array(arguments.dropFirst()) : arguments
        guard arguments.count >= 2 else { fail("usage: agent-harness ask [--temporary] <chat id> <text>") }
        var pending = Data()
        var object: [String: Any]?
        let response = try UnixSocketClient.request(socket: harness.paths.agentSocket.path, method: "POST", path: "/v1/message", json: ["chat": arguments[0], "text": arguments[1...].joined(separator: " "), "stream": true, "temporary": temporary]) { chunk in
            pending.append(chunk)
            while let newline = pending.firstIndex(of: 10) {
                let line = pending[pending.startIndex..<newline]
                pending.removeSubrange(pending.startIndex...newline)
                guard let event = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any] else { continue }
                if let delta = event["delta"] as? String {
                    FileHandle.standardOutput.write(Data(delta.utf8))
                } else {
                    object = event
                }
            }
        }
        if object == nil {
            object = (try? JSONSerialization.jsonObject(with: pending)) as? [String: Any]
        }
        if response.status == 200, object?["reply"] != nil {
            print("")
        } else {
            fail("\(response.status): \(object?["error"] as? String ?? String(data: response.body, encoding: .utf8) ?? "")")
        }
    case "eval":
        var suite = "default"
        var only: String?
        var json = false
        var rest = arguments[...]
        while let flag = rest.popFirst() {
            switch flag {
            case "--suite":
                guard let value = rest.popFirst() else { fail("usage: agent-harness eval [--suite name] [--case id] [--json]") }
                suite = value
            case "--case":
                guard let value = rest.popFirst() else { fail("usage: agent-harness eval [--suite name] [--case id] [--json]") }
                only = value
            case "--json":
                json = true
            default:
                fail("usage: agent-harness eval [--suite name] [--case id] [--json]")
            }
        }
        let runner = EvalRunner(paths: harness.paths)
        if !json {
            runner.log = { FileHandle.standardError.write(Data(($0 + "\n").utf8)) }
        }
        switch runner.run(suite: suite, only: only) {
        case let .success(run):
            let previous = EvalStore.runs(at: harness.paths.evals).last { $0.suite == run.suite }
            try EvalStore.append(run, to: harness.paths.evals)
            if json {
                FileHandle.standardOutput.write(try EvalStore.encoder.encode(run))
                print("")
            } else {
                print(EvalStore.table(run, previous: previous))
            }
        case let .failure(error):
            fail(error.message)
        }
    case "memory":
        let socket = harness.paths.agentSocket.path
        switch arguments.first {
        case "list", nil:
            let response = try UnixSocketClient.request(socket: socket, method: "GET", path: "/v1/memory", json: nil, timeout: 10)
            let items = ((try? JSONSerialization.jsonObject(with: response.body)) as? [String: Any])?["memories"] as? [[String: Any]] ?? []
            for item in items {
                print("#\(item["id"] ?? "?")  \(item["kind"] ?? "")  \(item["text"] ?? "")")
            }
        case "forget":
            guard arguments.count == 2, let id = Int(arguments[1]) else { fail("usage: agent-harness memory forget <id>") }
            let response = try UnixSocketClient.request(socket: socket, method: "POST", path: "/v1/memory/forget", json: ["id": id], timeout: 10)
            if response.status != 200 {
                fail(String(data: response.body, encoding: .utf8) ?? "\(response.status)")
            }
            print("forgot #\(id)")
        default:
            fail("usage: agent-harness memory list | forget <id>")
        }
    case "telegram":
        let socket = harness.paths.agentSocket.path
        let call: TelegramSelfTest.Caller = { action, params in
            do {
                let response = try UnixSocketClient.request(socket: socket, method: "POST", path: "/v1/telegram/\(action)", json: params, timeout: 330)
                guard let object = (try? JSONSerialization.jsonObject(with: response.body)) as? [String: Any] else {
                    return .failure(TelegramSelfTest.Failure("\(response.status): \(String(data: response.body, encoding: .utf8) ?? "")"))
                }
                if object["ok"] as? Bool == true {
                    return .success(object["result"] ?? NSNull())
                }
                return .failure(TelegramSelfTest.Failure(object["error"] as? String ?? "failed"))
            } catch {
                return .failure(TelegramSelfTest.Failure("harness not running: \(error)"))
            }
        }
        switch arguments.first {
        case "route":
            var rest = Array(arguments.dropFirst())
            var json: [String: Any] = [:]
            for flag in ["--chats", "--chat", "--model"] {
                if let index = rest.firstIndex(of: flag), rest.indices.contains(index + 1) {
                    json[String(flag.dropFirst(2))] = flag == "--chats" ? rest[index + 1].split(separator: "|").map { $0.trimmingCharacters(in: .whitespaces) } as Any : rest[index + 1] as Any
                    rest.removeSubrange(index ... index + 1)
                }
            }
            json["text"] = rest.joined(separator: " ")
            do {
                let response = try UnixSocketClient.request(socket: socket, method: "POST", path: "/v1/telegram-route", json: json, timeout: 30)
                print(String(decoding: response.body, as: UTF8.self))
                exit(response.status == 200 ? 0 : 1)
            } catch {
                fail("harness not running: \(error)")
            }
        case "selftest":
            let test = TelegramSelfTest(call: call) { step in
                print("\(step.ok ? "ok  " : "FAIL") \(step.action.padding(toLength: 18, withPad: " ", startingAt: 0)) \(String(format: "%5.1fs", step.seconds))  \(step.detail)")
            }
            test.runReads()
            if !arguments.contains("--reads") {
                test.runWrites()
                test.cleanUp()
            }
            if arguments.contains("--all") {
                test.runAccountChanges()
            }
            if let index = arguments.firstIndex(of: "--contact"), arguments.indices.contains(index + 1) {
                test.runContact(arguments[index + 1])
            }
            if let index = arguments.firstIndex(of: "--call"), arguments.indices.contains(index + 1) {
                test.runCall(arguments[index + 1])
            }
            print("\(test.steps.count - test.failures.count)/\(test.steps.count) passed")
            harness.journal.flush()
            exit(test.failures.isEmpty ? 0 : 1)
        case let action?:
            var params: [String: Any] = [:]
            if arguments.count > 1 {
                guard let object = (try? JSONSerialization.jsonObject(with: Data(arguments[1...].joined(separator: " ").utf8))) as? [String: Any] else {
                    fail("params must be a JSON object")
                }
                params = object
            }
            switch call(action, params) {
            case let .success(value):
                let data = try JSONSerialization.data(withJSONObject: value, options: [.prettyPrinted, .sortedKeys, .fragmentsAllowed, .withoutEscapingSlashes])
                print(String(decoding: data, as: UTF8.self))
            case let .failure(failure):
                fail(failure.message)
            }
        case nil:
            print(TelegramCatalog.tools.map { "\($0.name.padding(toLength: 20, withPad: " ", startingAt: 0)) \($0.rule.padding(toLength: 8, withPad: " ", startingAt: 0)) \($0.title)" }.joined(separator: "\n"))
        }
    case "reset":
        try harness.reset()
    case "status":
        print(try harness.status())
    case "secret" where arguments.first == "env":
        let vault = SecretVault()
        switch arguments.dropFirst().first {
        case "list", nil:
            print(vault.names.isEmpty ? "no secrets" : vault.names.joined(separator: "\n"))
        case "set" where arguments.count == 3:
            let value = readSecret(prompt: "\(arguments[2]): ")
            guard !value.isEmpty else { fail("empty secret") }
            try vault.set(arguments[2], value: value)
            print("stored \(arguments[2]) for the agent")
        case "remove" where arguments.count == 3:
            try vault.remove(arguments[2])
            print("removed \(arguments[2])")
        default:
            fail("usage: agent-harness secret env list|set NAME|remove NAME")
        }
    case "secret":
        guard arguments.count == 2, let kind = SecretKind(rawValue: arguments[1]) else { fail("usage: agent-harness secret set|remove llm") }
        switch arguments[0] {
        case "set":
            let value = readSecret(prompt: "\(kind.rawValue): ")
            guard !value.isEmpty else { fail("empty secret") }
            try SecretStore().set(kind, value: value)
            if kind == .chatgpt {
                try SecretStore().remove(account: KeychainChatGPTStore.spareAccount)
            }
            print("stored \(kind.rawValue) in the Keychain")
        case "remove":
            try SecretStore().remove(kind)
            if kind == .chatgpt {
                try SecretStore().remove(account: KeychainChatGPTStore.spareAccount)
            }
            print("removed \(kind.rawValue)")
        default:
            fail("usage: agent-harness secret set|remove llm")
        }
    case "config":
        var config = try harness.loadConfig()
        switch arguments.first {
        case "show", nil:
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            print(String(data: try encoder.encode(config), encoding: .utf8) ?? "")
        case "set":
            guard arguments.count >= 3 else { fail("usage: agent-harness config set <key> <value>") }
            if HarnessConfig.loosensFromCommandLine(arguments[1], arguments[2...].joined(separator: " "), current: config) {
                fail("turning \(arguments[1]) on loosens what the agent may do; turn it on in Dictator, or ask the agent in chat so you can approve it on the Mac")
            }
            try config.set(arguments[1], arguments[2...].joined(separator: " "))
            try config.save(to: harness.paths.config)
            print("set \(arguments[1])")
        default:
            fail("usage: agent-harness config show|set")
        }
    case "permissions", "mac":
        let files = PermissionFiles(telegram: harness.paths.telegramPermissions, telegramMirror: harness.paths.sandboxedTelegramPermissions, mac: harness.paths.macPermissions)
        let socket = harness.paths.agentSocket.path
        let outcome = try PermissionsCommandLine.run(command == "mac" ? .mac : .telegram, arguments, files: files) { body in
            guard let response = try? UnixSocketClient.request(socket: socket, method: "POST", path: PermissionsCommandLine.path, json: body, timeout: 600) else {
                return nil
            }
            return (response.status, (try? JSONSerialization.jsonObject(with: response.body)) as? [String: Any] ?? [:])
        }
        switch outcome {
        case let .done(summary):
            print(summary)
        case let .refused(reason):
            fail(reason)
        }
    case "help", "-h", "--help":
        print(usage, terminator: "")
    default:
        fail("unknown command \(command)\n\(usage)")
    }
    harness.journal.flush()
} catch {
    fail("\(error)")
}
