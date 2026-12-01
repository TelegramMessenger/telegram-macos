import Foundation

public final class DictatorMCPServer {
    public static let protocolVersions = ["2024-11-05", "2025-03-26", "2025-06-18"]
    public static let guideURI = "dictator://guide"
    public static let guidePrompt = "dictator_setup_guide"

    struct Tool {
        let name: String
        let description: String
        let properties: [String: Any]
        let required: [String]
        let method: String
        let path: String?
        let body: ([String: Any]) -> [String: Any]
    }

    private let transport: DictatorTransport
    private let launch: (Int) -> Bool
    private let guide: String
    private let version: String
    private let writeLock = NSLock()

    public init(transport: DictatorTransport, guide: String, version: String = "1", launch: @escaping (Int) -> Bool) {
        self.transport = transport
        self.guide = guide
        self.version = version
        self.launch = launch
    }

    static let needsHumanNote = "Steps that need the user say so in the result (needsHuman, humanAction): relay them, never do them yourself."

    static let tools: [Tool] = [
        Tool(name: "dictator_doctor", description: "The setup report: ready, and every step with its state (done, in_progress, needs_action, needs_human, failed, blocked, not_applicable), what the user has to do (humanAction) and the next setup action. Call it first and after every step.", properties: [:], required: [], method: "GET", path: "/v1/setup", body: { _ in [:] }),
        Tool(name: "dictator_status", description: "Whether Dictator runs and what it is doing right now (phase, model, connection to Telegram).", properties: [:], required: [], method: "GET", path: "/v1/status", body: { _ in [:] }),
        Tool(name: "dictator_launch", description: "Open the Dictator app and wait until it answers. Use it when another tool says Dictator isn't running.", properties: [:], required: [], method: "LAUNCH", path: nil, body: { _ in [:] }),
        Tool(name: "dictator_start_setup", description: "Set up the agent's Linux computer (10-20 minutes in the background, no model needed), retry a failed setup, or start the agent once it is set up. No user action needed.", properties: [:], required: [], method: "POST", path: "/v1/setup/provision", body: { _ in [:] }),
        Tool(name: "dictator_set_provider", description: "Connect the model provider the user chose, while none is connected. Cloud providers (openrouter, anthropic, openai, xai, ollama-cloud) need an API key the USER created and gave you; local ones (ollama, lmstudio) need the app running on this Mac. ChatGPT plans use dictator_start_chatgpt_sign_in. Switching an already connected provider is the user's job in Dictator.", properties: [
            "provider": ["type": "string", "enum": ["openrouter", "anthropic", "openai", "xai", "ollama-cloud", "ollama", "lmstudio"]],
            "api_key": ["type": "string", "description": "The key the user pasted; never invent or reuse one."],
            "model": ["type": "string"],
            "base_url": ["type": "string", "description": "Only for ollama or lmstudio at a non-default local address."]
        ], required: ["provider"], method: "POST", path: "/v1/setup/provider", body: { arguments in
            var body: [String: Any] = [:]
            body["provider"] = arguments["provider"]
            body["apiKey"] = arguments["api_key"]
            body["model"] = arguments["model"]
            body["baseURL"] = arguments["base_url"]
            return body
        }),
        Tool(name: "dictator_start_chatgpt_sign_in", description: "Open the ChatGPT sign-in in the user's browser so the agent can use their ChatGPT plan. NEEDS THE USER: they sign in and allow plan usage; you only tell them and poll dictator_doctor.", properties: ["model": ["type": "string"]], required: [], method: "POST", path: "/v1/setup/chatgpt/start", body: { arguments in
            var body: [String: Any] = [:]
            body["model"] = arguments["model"]
            return body
        }),
        Tool(name: "dictator_request_pairing", description: "Ask Telegram to connect to Dictator. NEEDS THE USER: Telegram shows an Allow sheet and only the user may click Allow; never click it for them. Poll dictator_doctor (step pairing).", properties: [:], required: [], method: "POST", path: "/v1/setup/connect", body: { _ in [:] }),
        Tool(name: "dictator_open", description: "Show the user a Dictator page or a System Settings pane, or the macOS permission prompt. NEEDS THE USER for permissions: they flip the switch or click Allow; the result says what to tell them.", properties: [
            "target": ["type": "string", "enum": ["overview", "dictation", "plugins", "model", "computer", "telegram", "mac", "memory", "updates", "accessibility", "microphone", "speech", "automation", "screen_recording", "login_items"]]
        ], required: ["target"], method: "POST", path: "/v1/setup/open", body: { arguments in
            ["target": arguments["target"] ?? ""]
        }),
        Tool(name: "dictator_install_plugin", description: "Install one of Dictator's built-in plugins the user asked for (for example whisper for voice messages). Only built-in plugins.", properties: ["id": ["type": "string"]], required: ["id"], method: "POST", path: "/v1/setup/plugins/install", body: { arguments in
            ["id": arguments["id"] ?? ""]
        }),
        Tool(name: "dictator_set_preferences", description: "Comfort settings that never loosen security: open at login (macOS may ask the user to allow it in Login Items), menu bar only, keep the Mac awake, install agent updates and Dictator updates on their own.", properties: [
            "launch_at_login": ["type": "boolean"],
            "menu_bar_only": ["type": "boolean"],
            "keep_awake": ["type": "boolean"],
            "auto_update_agent": ["type": "boolean"],
            "auto_install_updates": ["type": "boolean"]
        ], required: [], method: "POST", path: "/v1/setup/preferences", body: { arguments in
            let names = ["launch_at_login": "launchAtLogin", "menu_bar_only": "menuBarOnly", "keep_awake": "keepAwake", "auto_update_agent": "autoUpdateAgent", "auto_install_updates": "autoInstallUpdates"]
            var body: [String: Any] = [:]
            for (name, key) in names {
                if let value = arguments[name] {
                    body[key] = value
                }
            }
            return body
        }),
        Tool(name: "dictator_guide", description: "The playbook for setting up Dictator: the order of steps, what needs the user and how to ask, and what you must never do. Read it before anything else.", properties: [:], required: [], method: "GUIDE", path: nil, body: { _ in [:] })
    ]

    static var toolList: [[String: Any]] {
        return tools.map { tool in
            var schema: [String: Any] = ["type": "object", "properties": tool.properties, "additionalProperties": false]
            if !tool.required.isEmpty {
                schema["required"] = tool.required
            }
            return ["name": tool.name, "description": tool.description, "inputSchema": schema]
        }
    }

    public func handle(_ message: [String: Any]) -> [String: Any]? {
        let method = message["method"] as? String ?? ""
        guard let id = message["id"], !(id is NSNull) else {
            return nil
        }
        let params = message["params"] as? [String: Any] ?? [:]
        switch method {
        case "initialize":
            let asked = params["protocolVersion"] as? String ?? ""
            let chosen = DictatorMCPServer.protocolVersions.contains(asked) ? asked : DictatorMCPServer.protocolVersions.last!
            return reply(id, [
                "protocolVersion": chosen,
                "capabilities": ["tools": ["listChanged": false], "prompts": ["listChanged": false], "resources": ["listChanged": false, "subscribe": false]],
                "serverInfo": ["name": "dictator", "version": version],
                "instructions": "Set up Dictator for the user. Read dictator_guide first, check dictator_doctor after every step. " + DictatorMCPServer.needsHumanNote
            ])
        case "ping":
            return reply(id, [:])
        case "tools/list":
            return reply(id, ["tools": DictatorMCPServer.toolList])
        case "tools/call":
            let name = params["name"] as? String ?? ""
            let arguments = params["arguments"] as? [String: Any] ?? [:]
            guard let tool = DictatorMCPServer.tools.first(where: { $0.name == name }) else {
                return failure(id, -32602, "unknown tool \(name)")
            }
            return reply(id, call(tool, arguments))
        case "prompts/list":
            return reply(id, ["prompts": [["name": DictatorMCPServer.guidePrompt, "description": "How to set up Dictator for the user, step by step, and what never to do."]]])
        case "prompts/get":
            guard params["name"] as? String == DictatorMCPServer.guidePrompt else {
                return failure(id, -32602, "unknown prompt")
            }
            return reply(id, ["description": "Dictator setup playbook", "messages": [["role": "user", "content": ["type": "text", "text": guide]]]])
        case "resources/list":
            return reply(id, ["resources": [["uri": DictatorMCPServer.guideURI, "name": "Dictator setup guide", "mimeType": "text/markdown"]]])
        case "resources/read":
            guard params["uri"] as? String == DictatorMCPServer.guideURI else {
                return failure(id, -32602, "unknown resource")
            }
            return reply(id, ["contents": [["uri": DictatorMCPServer.guideURI, "mimeType": "text/markdown", "text": guide]]])
        default:
            return failure(id, -32601, "method not found: \(method)")
        }
    }

    func call(_ tool: Tool, _ arguments: [String: Any]) -> [String: Any] {
        switch tool.method {
        case "GUIDE":
            return content(guide, isError: false)
        case "LAUNCH":
            return launch(60) ? content("Dictator is running.", isError: false) : content("Dictator didn't start within 60 s. Ask the user to open Dictator.", isError: true)
        default:
            break
        }
        let body = tool.body(arguments)
        do {
            let response = try transport.send(method: tool.method, path: tool.path ?? "", json: tool.method == "POST" ? body : nil)
            let text = String(decoding: response.body, as: UTF8.self)
            if response.status == 403 {
                return content("Dictator refused this (HTTP 403): \(response.error ?? text). It stays with the user; don't work around it.", isError: true)
            }
            return content(text.isEmpty ? "{\"status\": \(response.status)}" : text, isError: !(200 ..< 300).contains(response.status))
        } catch let error as DictatorClientError {
            if case .notRunning = error {
                return content("Dictator isn't running. Call dictator_launch, then try again.", isError: true)
            }
            return content(error.message, isError: true)
        } catch {
            return content("\(error)", isError: true)
        }
    }

    func content(_ text: String, isError: Bool) -> [String: Any] {
        return ["content": [["type": "text", "text": text]], "isError": isError]
    }

    func reply(_ id: Any, _ result: [String: Any]) -> [String: Any] {
        return ["jsonrpc": "2.0", "id": id, "result": result]
    }

    func failure(_ id: Any, _ code: Int, _ message: String) -> [String: Any] {
        return ["jsonrpc": "2.0", "id": id, "error": ["code": code, "message": message]]
    }

    public func serve(input: FileHandle, output: FileHandle) {
        var pending = Data()
        while true {
            let chunk = input.availableData
            if chunk.isEmpty {
                break
            }
            pending.append(chunk)
            while let newline = pending.firstIndex(of: 0x0A) {
                let line = pending[pending.startIndex ..< newline]
                pending = Data(pending[pending.index(after: newline)...])
                process(Data(line), output: output)
            }
        }
        if !pending.isEmpty {
            process(pending, output: output)
        }
    }

    func process(_ line: Data, output: FileHandle) {
        guard !line.allSatisfy({ $0 == 0x20 || $0 == 0x0D || $0 == 0x09 }) else {
            return
        }
        guard let object = try? JSONSerialization.jsonObject(with: line) else {
            write(["jsonrpc": "2.0", "id": NSNull(), "error": ["code": -32700, "message": "parse error"]], to: output)
            return
        }
        let messages = (object as? [[String: Any]]) ?? [(object as? [String: Any]) ?? [:]]
        for message in messages {
            if let response = handle(message) {
                write(response, to: output)
            }
        }
    }

    func write(_ object: [String: Any], to output: FileHandle) {
        guard var data = try? JSONSerialization.data(withJSONObject: object, options: [.withoutEscapingSlashes]) else {
            return
        }
        data.append(0x0A)
        writeLock.lock()
        output.write(data)
        writeLock.unlock()
    }
}
