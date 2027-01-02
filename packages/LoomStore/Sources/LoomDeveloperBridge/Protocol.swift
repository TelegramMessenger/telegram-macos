import ContentDigest
import DeveloperSocket
import Foundation
import TelegramRust

public struct DeveloperBridgeError: LocalizedError {
    public let code: String
    public let message: String
    public var errorDescription: String? { message }

    public init(_ code: String, _ message: String) {
        self.code = code
        self.message = message
    }
}

public enum DeveloperMethod: String, CaseIterable {
    case hello, pair, list_projects, create_project, open_folder, list_files, read_file, write_file, delete_file
    case run, stop, check, diagnostics, logs, screenshot, tree, docs
    case list_screens, current_screen, read_screen, edit_screen, write_screen, revert_screen
    case read_components, write_components, history, undo, redo, goto
    case list_apps, create_app, read_app, write_app, run_app, stop_app, inspect_app
    case why, diff, query, budget, graph, record_start, record_stop, replay, step, ast, previews, contract_test, task, examples, component, api, design_review

    case skin_history, skin_undo, skin_redo, skin_goto, skin_create, skin_list, skin_read, skin_set_tokens, skin_override, skin_add_screen
    case skin_preview, skin_screenshot, skin_validate, skin_export, skin_reset, skin_import, skin_contracts, skin_delete

    public static let skinMethods = Set(allCases.filter { $0.rawValue.hasPrefix("skin_") })
    public static let lookupMethods: Set<DeveloperMethod> = [.docs, .examples, .component, .api]

    public static let screenMethods: Set<DeveloperMethod> = [.why, .diff, .query, .budget, .graph, .record_start, .record_stop, .replay, .step, .ast, .previews, .contract_test, .task, .list_screens, .current_screen, .read_screen, .edit_screen, .write_screen, .revert_screen,
                                                             .read_components, .write_components, .history, .undo, .redo, .goto, .design_review]
    public static let appMethods: Set<DeveloperMethod> = [.list_apps, .create_app, .read_app, .write_app, .run_app, .stop_app, .inspect_app]

    public var changesScreen: Bool {
        [.task, .ast, .edit_screen, .write_screen, .revert_screen, .write_components, .undo, .redo, .goto].contains(self)
    }

    private var arguments: [String: [String]] { DeveloperWire.rules(0, [rawValue]) as? [String: [String]] ?? [:] }

    public var required: [String] { arguments["required"] ?? [] }
    public var optional: [String] { arguments["optional"] ?? [] }

    public func validate(_ params: [String: String]) throws {
        guard DeveloperWire.rules(1, [rawValue] + params.flatMap { [$0.key, $0.value] }) != nil,
              params["name"].map({ self == .component || (self == .pair ? Self.validName($0) : Self.validProjectName($0)) }) != false,
              params["since"].map({ Double($0).map { $0.isFinite && $0 >= 0 } == true }) != false else {
            throw DeveloperBridgeError("invalid_params", "Invalid arguments for \(rawValue).")
        }
    }

    public static func validScreenID(_ value: String) -> Bool { DeveloperWire.rules(5, [value]) != nil }

    public static func validName(_ value: String) -> Bool {
        value.utf8.allSatisfy { $0 < 128 } && validProjectName(value)
    }

    fileprivate static func validProjectName(_ value: String) -> Bool {
        !value.isEmpty && value.utf8.count <= 64 && value == value.trimmingCharacters(in: .whitespaces)
            && value.unicodeScalars.allSatisfy { CharacterSet.alphanumerics.contains($0) || " ._-".unicodeScalars.contains($0) }
    }
}

public struct DeveloperRequest: Codable {
    public let v: Int
    public let id: String
    public let method: String
    public let token: String?
    public let params: [String: String]

    public init(id: String = UUID().uuidString, method: String, token: String? = nil, params: [String: String] = [:]) {
        self.v = 1
        self.id = id
        self.method = method
        self.token = token
        self.params = params
    }
}

public enum DeveloperWire {
    public static func rules(_ operation: UInt8, _ words: [String] = [], _ body: [UInt8] = []) -> Any? {
        var message: [UInt8] = [96, operation]
        for word in words { message.append(counted: word.utf8) }
        message += body
        return telegram_helper_rules(0, message, message.count).bytes.flatMap { try? JSONSerialization.jsonObject(with: Data($0), options: .fragmentsAllowed) }
    }
    public static let frameLimit = 8 << 20
    public static let fileLimit = 4 << 20
    public static let screenLimit = 1 << 20

    public static func response(id: String?, result: Any) -> [String: Any] {
        ["v": 1, "id": id as Any? ?? NSNull(), "ok": true, "result": result]
    }

    public static func failure(id: String?, _ error: Error) -> [String: Any] {
        let issue = error as? DeveloperBridgeError
        return ["v": 1, "id": id as Any? ?? NSNull(), "ok": false,
                "error": ["code": issue?.code ?? "project_error", "message": String(error.localizedDescription.prefix(1500))]]
    }

    public static func encode(_ object: [String: Any]) throws -> Data {
        guard JSONSerialization.isValidJSONObject(object) else { throw DeveloperBridgeError("invalid_response", "Response contains a non-JSON value.") }
        var bytes = try JSONSerialization.data(withJSONObject: object, options: [])
        guard bytes.count <= frameLimit else { throw DeveloperBridgeError("too_large", "Frame exceeds 8 MiB.") }
        bytes.append(10)
        return bytes
    }
}

struct DeveloperFrame {
    private var buffer = Data()
    init() {}

    mutating func append(_ data: Data) throws -> Data? {
        let end = data.firstIndex(of: 10)
        let chunk = data[..<(end ?? data.endIndex)]
        guard chunk.count <= DeveloperWire.frameLimit - buffer.count else {
            throw DeveloperBridgeError("too_large", "Frame exceeds 8 MiB.")
        }
        buffer.append(chunk)
        guard let end else { return nil }
        guard end + 1 == data.endIndex else { throw DeveloperBridgeError("invalid_frame", "Send one request per connection.") }
        return buffer
    }
}

public final class DeveloperPairings {
    public struct Tool: Codable {
        public let name: String
        public let date: Date
        public var identifier: String { hash.base64EncodedString() }
        let hash: Data
        public internal(set) var remembered = true

        private enum CodingKeys: String, CodingKey {
            case name, date, hash
        }
    }

    private let folder: DeveloperDirectory
    public private(set) var tools: [Tool]

    public init(folder: DeveloperDirectory) throws {
        self.folder = folder
        if try folder.exists("clients") {
            let records = try JSONDecoder().decode([Tool].self, from: folder.read("clients", limit: 16384))
            guard records.count <= 32, Set(records.map(\.name)).count == records.count,
                  records.allSatisfy({ DeveloperMethod.validProjectName($0.name) && $0.hash.count == 32 }) else {
                throw DeveloperBridgeError("invalid_pairings", "Could not load the paired tools.")
            }
            tools = records.filter { DeveloperMethod.validName($0.name) }
        } else {
            tools = []
        }
    }

    static func hash(_ bytes: [UInt8]) -> Data {
        Data(SHA256Digest.hash(bytes))
    }

    private func draftURL(_ tool: Tool) -> URL {
        folder.url.appendingPathComponent("Skins-" + tool.identifier.replacingOccurrences(of: "/", with: "_"))
    }

    public func skinDrafts(for token: String?) throws -> DeveloperDirectory {
        try DeveloperDirectory.privateFolder(draftURL(tool(for: token)))
    }

    private func replaceTools(_ updated: [Tool]) {
        let remaining = Set(updated.map(\.identifier))
        let removed = tools.filter { !remaining.contains($0.identifier) }
        tools = updated
        for tool in removed {
            try? FileManager.default.removeItem(at: draftURL(tool))
        }
    }

    private func save(_ updated: [Tool]) throws {
        let remembered = updated.filter(\.remembered)
        if remembered.map(\.hash) != tools.filter(\.remembered).map(\.hash) {
            try folder.write("clients", bytes: JSONEncoder().encode(remembered), preservePermissions: false)
        }
        replaceTools(updated)
    }

    public func allow(_ name: String, remember: Bool = true) throws -> String {
        var updated = tools.filter { $0.name != name }
        guard DeveloperMethod.validName(name), updated.count < 32 else { throw DeveloperBridgeError("pairing_limit", "Invalid name or too many paired tools.") }
        var bytes = [UInt8](repeating: 0, count: 32)
        guard loom_developer_random_bytes(&bytes, bytes.count) else {
            throw DeveloperBridgeError("random_failed", "Could not generate a pairing token.")
        }
        updated.append(Tool(name: name, date: Date(), hash: Self.hash(bytes), remembered: remember))
        try save(updated)
        return Data(bytes).base64EncodedString()
    }

    public func remove(_ name: String) throws {
        try save(tools.filter { $0.name != name })
    }

    public func endSession() {
        replaceTools(tools.filter(\.remembered))
    }

    public func tool(for token: String?) throws -> Tool {
        guard let token, token.utf8.count == 44, let bytes = Data(base64Encoded: token), bytes.count == 32 else {
            throw DeveloperBridgeError("unauthorized", "Pair this tool with Telegram first.")
        }
        let digest = Self.hash(Array(bytes))
        guard let tool = tools.first(where: { $0.hash.count == digest.count && zip($0.hash, digest).reduce(UInt8(0)) { $0 | ($1.0 ^ $1.1) } == 0 }) else {
            throw DeveloperBridgeError("unauthorized", "This tool is no longer paired.")
        }
        return tool
    }

    public func authorize(_ request: DeveloperRequest) throws -> DeveloperMethod {
        guard request.v == 1, !request.id.isEmpty, request.id.utf8.count <= 64 else {
            throw DeveloperBridgeError("invalid_request", "Expected a version 1 request and a short id.")
        }
        if request.method != "hello" && request.method != "pair" {
            _ = try tool(for: request.token)
        }
        guard let method = DeveloperMethod(rawValue: request.method) else { throw DeveloperBridgeError("unknown_method", "Unknown project operation.") }
        try method.validate(request.params)
        return method
    }
}
