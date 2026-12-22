#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif
import Foundation
import LoomDeveloperBridge

public final class DeveloperMCP {
    private static let versions = ["2025-11-25", "2025-06-18", "2025-03-26", "2024-11-05"]
    static func resource<T>(_ name: String) -> [String: T] {
        guard let file = Bundle.module.url(forResource: name, withExtension: "json"), let data = try? Data(contentsOf: file) else { return [:] }
        return (try? JSONSerialization.jsonObject(with: data) as? [String: T]) ?? [:]
    }

    private static let descriptions: [String: String] = resource("Tools")
    private static let fields: [String: [String: Any]] = resource("Fields")

    static let instructions = "To edit the open skin in Loom Developer, use the project id from loom_skin_list. For a new design or a restyle of the whole app (bubble shapes, accents, a platform look) make a skin: loom_skin_create (template desktop-base or empty), loom_skin_contracts to find the component, loom_skin_set_tokens and loom_skin_override, loom_skin_validate, loom_skin_preview to apply it live (later edits re-render at once), loom_skin_screenshot, then loom_skin_reset to return to the user's choice. See loom_docs skins and loom_examples skins. Telegram for macOS draws its interface from Loom documents. To change how Telegram itself looks or works (hide or reorder tabs, restyle a settings page, tighten spacing), call loom_current_screen or loom_list_screens, read the screen with loom_read_screen, then change it with loom_edit_screen and pass the user's words as request. A change installs at once; loom_undo, loom_redo, loom_goto, loom_history and loom_revert_screen step through its versions. For spacing across the whole app, redefine a shared constant with loom_write_components. loom_docs explains the language and searches the design guide, components and APIs; loom_component, loom_api and loom_examples answer which component or function fits and show real screens that use it; loom_design_review checks a screen against the design rules after a change. The loom_*_project and file tools build separate add-ons. The loom_*_app tools build Loom apps: one Loom document that runs as its own app next to Telegram and reloads live on every loom_write_app."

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
            if key == "source", DeveloperMethod.skinMethods.contains(method) {
                properties[key] = ["type": "string", "description": method == .skin_import ? "UTF-8 .tgskin JSON" : "Complete Loom source or an empty string to remove."]
            } else {
                properties[key] = fields[method == .task && key == "variants" ? "candidates" : key == "edits" && method == .ast ? "ast" : key] ?? ["type": "string"]
            }
        }
        var input: [String: Any] = ["type": "object", "properties": properties, "required": method.required, "additionalProperties": false]
        if method == .write_file { input["oneOf"] = [["required": ["text"]], ["required": ["base64"]]] }
        if method == .skin_import { input["oneOf"] = [["required": ["source"]], ["required": ["files"]]] }
        return ["name": "loom_" + method.rawValue, "description": descriptions[method.rawValue] ?? "", "inputSchema": input]
    }

    public func respond(_ data: Data) -> [String: Any]? {
        var id: Any = NSNull()
        func error(_ code: Int, _ message: String) -> [String: Any] {
            ["jsonrpc": "2.0", "id": id, "error": ["code": code, "message": message] as [String: Any]]
        }
        guard data.count <= DeveloperWire.frameLimit, let json = try? JSONSerialization.jsonObject(with: data) else { return error(-32700, "Invalid JSON.") }
        guard let request = json as? [String: Any], request["jsonrpc"] as? String == "2.0", let method = request["method"] as? String else { return error(-32600, "Invalid JSON-RPC request.") }
        guard let value = request["id"] else { return nil }
        guard value is String || Self.jsonNumber(value) != nil else { return error(-32600, "Invalid request id.") }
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
            result = ["protocolVersion": Self.versions.contains(version) ? version : Self.versions[0], "capabilities": ["tools": [String: Any]()],
                      "serverInfo": ["name": "loom", "version": "1"], "instructions": Self.instructions]
        case "ping": result = [:]
        case "tools/list" where initialized:
            result = ["tools": Self.descriptions.keys.sorted().compactMap(DeveloperMethod.init(rawValue:)).map(Self.schema)]
        case "tools/call" where initialized:
            guard let name = params["name"] as? String, name.hasPrefix("loom_"),
                  let op = DeveloperMethod(rawValue: String(name.dropFirst(5))), Self.descriptions[op.rawValue] != nil else { return error(-32602, "Unknown Loom tool.") }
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
                } else if op == .previews || op == .design_review || op == .skin_screenshot, var review = value as? [String: Any] {
                    let images = review.removeValue(forKey: "images") as? [[String: Any]] ?? []
                    let data = try JSONSerialization.data(withJSONObject: review, options: [.sortedKeys])
                    var content: [[String: Any]] = [["type": "text", "text": String(decoding: data, as: UTF8.self)]]
                    for image in images {
                        guard let bytes = image["base64"] as? String else { continue }
                        content.append(["type": "image", "data": bytes, "mimeType": "image/png"])
                    }
                    result = ["content": content]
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

    private static func isJSONBool(_ value: Any) -> Bool {
        #if canImport(CoreFoundation) && !os(Linux)
        if let number = value as? NSNumber {
            return CFGetTypeID(number) == CFBooleanGetTypeID()
        }
        #endif
        if type(of: value) == Bool.self { return true }
        if let number = value as? NSNumber {
            let code = String(cString: number.objCType)
            return code == "B" || code == "c"
        }
        return false
    }

    private static func jsonNumber(_ value: Any) -> NSNumber? {
        guard !isJSONBool(value) else { return nil }
        if let number = value as? NSNumber { return number }
        if let integer = value as? Int { return NSNumber(value: integer) }
        if let double = value as? Double { return NSNumber(value: double) }
        return nil
    }

    private static func jsonBool(_ value: Any) -> Bool? {
        guard isJSONBool(value) else { return nil }
        if let flag = value as? Bool { return flag }
        return (value as? NSNumber)?.boolValue
    }

    static func wireValue(_ key: String, _ value: Any) -> String? {
        switch key {
        case "style", "theme": guard value is [String: Any] else { return nil }
        case "files": guard value is [String: String] else { return nil }
        case "screens":
            guard let ids = value as? [String], ids.allSatisfy(DeveloperMethod.validScreenID) else { return nil }
            return ids.joined(separator: ",")
        case "since":
            guard let number = jsonNumber(value) else { return nil }
            return number.stringValue
        case "budget", "seconds", "step", "offset", "to", "points", "color", "steps", "version", "limit", "tokens", "width":
            guard let number = jsonNumber(value), number.doubleValue == number.doubleValue.rounded(), number.doubleValue >= 0, number.doubleValue <= 1_000_000 else { return nil }
            return String(number.intValue)
        case "anonymize", "discard", "dry_run":
            guard let flag = jsonBool(value) else { return nil }
            return flag ? "true" : "false"
        case "variants": guard let items = value as? [[String: Any]], (1...12).contains(items.count) else { return nil }
        case "edits":
            if let text = value as? String { return text }
            guard value is [[String: String]] else { return nil }
        default: return value as? String
        }
        guard JSONSerialization.isValidJSONObject(value), let data = try? JSONSerialization.data(withJSONObject: value, options: [.sortedKeys]) else { return nil }
        return String(decoding: data, as: UTF8.self)
    }

    public static func serve(name: String? = nil) {
        DeveloperMCP(client: DeveloperClient(name: name)).serve(input: .standardInput, output: .standardOutput)
    }

    public func serve(input: FileHandle, output: FileHandle) {
        var line = Data()
        var oversized = false
        var buffer = [UInt8](repeating: 0, count: 32768)
        while true {
            let received = read(input.fileDescriptor, &buffer, buffer.count)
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
