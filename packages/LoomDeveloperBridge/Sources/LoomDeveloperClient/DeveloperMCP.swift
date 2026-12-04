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
        .docs: "Search the Loom documentation."
    ]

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
            else { properties[key] = ["type": "string"] }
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
                      "serverInfo": ["name": "loom", "version": "1"]]
        case "ping": result = [:]
        case "tools/list" where initialized:
            result = ["tools": Self.descriptions.keys.sorted { $0.rawValue < $1.rawValue }.map(Self.schema)]
        case "tools/call" where initialized:
            guard let name = params["name"] as? String, name.hasPrefix("loom_"),
                  let op = DeveloperMethod(rawValue: String(name.dropFirst(5))), Self.descriptions[op] != nil else { return error(-32602, "Unknown Loom tool.") }
            guard let arguments = (params["arguments"] ?? [:]) as? [String: Any] else { return error(-32602, "Expected an arguments object.") }
            var fields: [String: String] = [:]
            for (key, value) in arguments {
                if key == "since" {
                    guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() else { return error(-32602, "Expected a numeric timestamp.") }
                    fields[key] = number.stringValue
                } else if let value = value as? String { fields[key] = value }
                else { return error(-32602, "Invalid argument type.") }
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
