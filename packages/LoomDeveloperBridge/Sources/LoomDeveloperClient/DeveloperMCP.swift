import Darwin
import Foundation
import LoomDeveloperBridge

public final class DeveloperMCP {
    private static let versions = ["2025-11-25", "2025-06-18", "2025-03-26", "2024-11-05"]
    private static let descriptions: [DeveloperMethod: String] = [
        .list_projects: "List the folder projects in Loom Developer.",
        .create_project: "Create a plugin or standalone screen project and return its project key.",
        .open_folder: "Ask the user to select the supplied local project folder in Telegram.",
        .list_files: "List project-relative Loom Developer files.",
        .read_file: "Read a project file as UTF-8 text or base64.",
        .write_file: "Replace one project file with text or base64 bytes.",
        .delete_file: "Delete one project file.",
        .run: "Start this project using the Telegram permission review.",
        .stop: "Stop the current tool project run.",
        .diagnostics: "Check a project and return compile errors and warnings.",
        .logs: "Read project run console entries newer than an optional Unix timestamp.",
        .screenshot: "Capture the project's offline preview as PNG.",
        .tree: "Read the element tree of the project's offline preview.",
        .docs: "Read the Loom language documentation that Telegram's screens are written in. Pass a topic (start, state, layout, lists, controls, text, theme, agents), a view or function name (Toggle, padding), prelude for Telegram's components and its shared spacing constants (pageInset, rowInset, headerInset, sectionGap, listRowHeight, cardCornerRadius), design for Telegram's design rules, or any words to search every page.",
        .list_screens: "List Telegram's own built-in screens that can be changed: the main tab bar (main.tabbar), the chat list, settings pages and the rest of the app, each with origin bundled or override. Use the screen tools whenever the user wants to change how Telegram itself looks or works. Sign-in, passcode, privacy, security, payments and wallet screens are locked and not listed.",
        .current_screen: "Return the Telegram screen the user is looking at now as {id, title, locked, overridden}. Start here when the user says this screen or doesn't name one.",
        .read_screen: "Read a Telegram screen's current Loom source (the user's changed version if there is one, else the original) and its state contract. Read it before loom_edit_screen and copy old text from it exactly.",
        .edit_screen: "Change how a Telegram screen looks or works with exact text replacements on its current source. Telegram checks the result, signs it and installs it at once: the running app updates live, and the change becomes a new version that loom_undo, loom_redo, loom_goto and loom_revert_screen reach. Each old text must occur exactly once; the edits apply in order, all or none. Returns {diff, version, versions, canUndo, canRedo}, or compile errors with line numbers and nothing installed. dry_run only checks. Locked and sensitive screens refuse changes.",
        .write_screen: "Replace a Telegram screen's whole Loom source and install it at once, like loom_edit_screen. Prefer loom_edit_screen for small changes. Returns {diff, version, versions, canUndo, canRedo}, or compile errors and nothing installed.",
        .revert_screen: "Put a Telegram screen back to its original version (version 0, the same as loom_goto with version 0). The history is kept, so loom_redo brings the change back.",
        .read_components: "Read the user component library (components.loom) and Telegram's shared constants with their values: pageInset, rowInset, headerInset, sectionGap, listRowHeight, cardCornerRadius and the rest. The library applies to every screen that isn't locked or sensitive.",
        .write_components: "Replace the user component library and install it at once. Redefine a shared constant (let pageInset = 24) to change spacing on every screen: the preferred way to make all of Telegram more compact or more airy. Every install is a version of id components for loom_undo, loom_redo and loom_goto. dry_run returns the diff without installing.",
        .history: "List the versions of a Telegram screen, or of components, with the user's request, the date and a short summary; version 0 is the original. Returns {current, versions}.",
        .undo: "Step a Telegram screen (or components) back to its previous version and install it live. Returns {diff, version, versions, canUndo, canRedo}.",
        .redo: "Step a Telegram screen (or components) forward to the version an undo left and install it live. A new change after an undo drops the versions ahead of it.",
        .goto: "Install one version from loom_history live; version 0 is the original screen."
    ]

    private static let fields: [String: (type: String, description: String)] = [
        "id": ("string", "Screen id from loom_list_screens or loom_current_screen, such as main.tabbar; components for the user component library in loom_history, loom_undo, loom_redo and loom_goto."),
        "source": ("string", "Complete Loom source."),
        "request": ("string", "What the user asked for, in their words; kept with the version and shown in the history."),
        "dry_run": ("boolean", "Check and return the diff without installing."),
        "steps": ("integer", "How many versions to move, default 1."),
        "version": ("integer", "A version number from loom_history; 0 is the original."),
        "query": ("string", "A topic, a name or words to search.")
    ]

    static let instructions = "Telegram for macOS draws its interface from Loom documents. To change how Telegram itself looks or works (hide or reorder tabs, restyle a settings page, tighten spacing), call loom_current_screen or loom_list_screens, read the screen with loom_read_screen, then change it with loom_edit_screen and pass the user's words as request. A change installs at once; loom_undo, loom_redo, loom_goto, loom_history and loom_revert_screen step through its versions. For spacing across the whole app, redefine a shared constant with loom_write_components. loom_docs explains the language. The loom_*_project and file tools build separate add-ons."

    private let client: DeveloperClient
    private var initialized = false
    private let configuredName: String?

    public init(client: DeveloperClient = DeveloperClient()) {
        self.client = client
        configuredName = client.name
    }

    private static func schema(_ method: DeveloperMethod) -> [String: Any] {
        var properties: [String: Any] = [:]
        for key in method.required + method.optional {
            if key == "kind" { properties[key] = ["type": "string", "enum": ["plugin", "screen"]] as [String: Any] }
            else if key == "since" { properties[key] = ["type": "number", "minimum": 0] as [String: Any] }
            else if key == "edits" {
                let edit: [String: Any] = ["type": "object", "properties": ["old": ["type": "string"], "new": ["type": "string"]], "required": ["old", "new"], "additionalProperties": false]
                properties[key] = ["type": "array", "items": edit, "minItems": 1, "maxItems": 64,
                                   "description": "Replacements [{\"old\": exact text from loom_read_screen, \"new\": its replacement}]; each old must occur exactly once."] as [String: Any]
            } else if let field = fields[key] {
                var property: [String: Any] = ["type": field.type, "description": field.description]
                if field.type == "integer" { property["minimum"] = 0 }
                properties[key] = property
            } else { properties[key] = ["type": "string"] }
        }
        var input: [String: Any] = ["type": "object", "properties": properties, "required": method.required, "additionalProperties": false]
        if method == .write_file { input["oneOf"] = [["required": ["text"]], ["required": ["base64"]]] }
        return ["name": "loom_" + method.rawValue, "description": descriptions[method] ?? "", "inputSchema": input]
    }

    public func respond(_ data: Data) -> [String: Any]? {
        var id: Any = NSNull()
        func error(_ code: Int, _ message: String) -> [String: Any] {
            ["jsonrpc": "2.0", "id": id, "error": ["code": code, "message": message] as [String: Any]]
        }
        guard data.count <= DeveloperWire.frameLimit, let json = try? JSONSerialization.jsonObject(with: data) else { return error(-32700, "Invalid JSON.") }
        guard let request = json as? [String: Any], request["jsonrpc"] as? String == "2.0", let method = request["method"] as? String else { return error(-32600, "Invalid JSON-RPC request.") }
        guard let value = request["id"] else { return nil }
        guard value is String || value is NSNumber && CFGetTypeID(value as CFTypeRef) != CFBooleanGetTypeID() else { return error(-32600, "Invalid request id.") }
        id = value
        let params = request["params"] as? [String: Any] ?? [:]
        var result: [String: Any]
        switch method {
        case "initialize":
            guard !initialized, let version = params["protocolVersion"] as? String else { return error(-32602, "Invalid initialization.") }
            let info = params["clientInfo"] as? [String: Any]
            let name = info?["name"] as? String ?? "MCP client"
            client.name = configuredName ?? (DeveloperMethod.validName(name) ? name : "MCP client")
            initialized = true
            result = ["protocolVersion": Self.versions.contains(version) ? version : Self.versions[0], "capabilities": ["tools": [:]],
                      "serverInfo": ["name": "loom", "version": "1"], "instructions": Self.instructions]
        case "ping": result = [:]
        case "tools/list" where initialized:
            result = ["tools": Self.descriptions.keys.sorted { $0.rawValue < $1.rawValue }.map(Self.schema)]
        case "tools/call" where initialized:
            guard let name = params["name"] as? String, name.hasPrefix("loom_"),
                  let op = DeveloperMethod(rawValue: String(name.dropFirst(5))), Self.descriptions[op] != nil else { return error(-32602, "Unknown Loom tool.") }
            guard let arguments = (params["arguments"] ?? [:]) as? [String: Any] else { return error(-32602, "Expected an arguments object.") }
            var fields: [String: String] = [:]
            for (key, value) in arguments {
                guard let field = Self.wireValue(key, value) else { return error(-32602, "Invalid argument type for \(key).") }
                fields[key] = field
            }
            do {
                let value = try client.call(op, params: fields, autoPair: true)
                if op == .screenshot, let image = value as? [String: String], let bytes = image["base64"] {
                    result = ["content": [["type": "image", "data": bytes, "mimeType": "image/png"]]]
                } else {
                    let data = try JSONSerialization.data(withJSONObject: value, options: [.fragmentsAllowed, .sortedKeys])
                    result = ["content": [["type": "text", "text": String(decoding: data, as: UTF8.self)]]]
                }
            } catch {
                result = ["isError": true, "content": [["type": "text", "text": error.localizedDescription]]]
            }
        default: return error(-32601, initialized ? "Unknown method." : "Initialize the server first.")
        }
        return ["jsonrpc": "2.0", "id": id, "result": result]
    }

    static func wireValue(_ key: String, _ value: Any) -> String? {
        let number = value as? NSNumber
        let isBool = number.map { CFGetTypeID($0) == CFBooleanGetTypeID() } ?? false
        switch key {
        case "since":
            guard let number, !isBool else { return nil }
            return number.stringValue
        case "steps", "version":
            guard let number, !isBool, number.doubleValue == number.doubleValue.rounded(), number.doubleValue >= 0, number.doubleValue <= 1_000_000 else { return nil }
            return String(number.intValue)
        case "dry_run":
            guard let number, isBool else { return nil }
            return number.boolValue ? "true" : "false"
        case "edits":
            if let text = value as? String { return text }
            guard let list = value as? [[String: Any]], list.allSatisfy({ $0.values.allSatisfy { $0 is String } }),
                  let data = try? JSONSerialization.data(withJSONObject: list, options: [.sortedKeys]) else { return nil }
            return String(decoding: data, as: UTF8.self)
        default:
            return value as? String
        }
    }

    public static func serve(name: String? = nil) {
        DeveloperMCP(client: DeveloperClient(name: name)).serve(input: .standardInput, output: .standardOutput)
    }

    public func serve(input: FileHandle, output: FileHandle) {
        var line = Data()
        var oversized = false
        var buffer = [UInt8](repeating: 0, count: 32768)
        while true {
            let received = Darwin.read(input.fileDescriptor, &buffer, buffer.count)
            if received < 0 && errno == EINTR { continue }
            guard received > 0 else { return }
            let data = Data(buffer.prefix(received))
            for chunk in data.split(separator: 10, omittingEmptySubsequences: false).enumerated() {
                if chunk.offset > 0 {
                    if let response = respond(oversized ? Data() : line),
                       let bytes = try? JSONSerialization.data(withJSONObject: response) { output.write(bytes + [10]) }
                    line = Data()
                    oversized = false
                }
                if chunk.element.count > DeveloperWire.frameLimit - line.count { oversized = true }
                if !oversized { line.append(chunk.element) }
            }
        }
    }
}
