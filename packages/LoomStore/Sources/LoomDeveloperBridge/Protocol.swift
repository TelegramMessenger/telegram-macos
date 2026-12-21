import CommonCrypto
import Darwin
import Foundation
import Security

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
    case run, stop, diagnostics, logs, screenshot, tree, docs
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

    private struct Arguments: Decodable {
        let required: [String]
        let optional: [String]
    }

    private static let arguments: [String: Arguments] = {
        guard let file = Bundle.module.url(forResource: "Arguments", withExtension: "json"),
              let data = try? Data(contentsOf: file) else { return [:] }
        return (try? JSONDecoder().decode([String: Arguments].self, from: data)) ?? [:]
    }()

    public var required: [String] { Self.arguments[rawValue]?.required ?? [] }
    public var optional: [String] { Self.arguments[rawValue]?.optional ?? [] }

    public func validate(_ params: [String: String]) throws {
        let keys = Set(params.keys)
        guard Self.arguments[rawValue] != nil, keys.isSuperset(of: required), keys.isSubset(of: required + optional),
              params.allSatisfy({ key, value in
                  switch key {
                  case "skin": return self == .contract_test && value == "builtin" || Self.validScreenID(value) && value.lowercased() == value && !["builtin", "add"].contains(value)
                  case "id", "screen", "component": return Self.validScreenID(value)
                  case "screens":
                      let ids = value.components(separatedBy: ",")
                      return (1...4).contains(ids.count) && ids.allSatisfy(Self.validScreenID)
                  case "slot": return ["settings", "chatList.leading"].contains(value)
                  case "brief": return (1...1024).contains(value.utf8.count) && !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                  case "style", "theme": return (2...16384).contains(value.utf8.count)
                  case "template": return value == "empty" || Self.validScreenID(value) && value.lowercased() == value && !["builtin", "add"].contains(value)
                  case "source" where self == .skin_import: return (1...2 << 20).contains(value.utf8.count)
                  case "files" where self == .skin_import: return (2...2 << 20).contains(value.utf8.count)
                  case "source" where self == .skin_override || self == .skin_add_screen:
                      return value.utf8.count <= 128 << 10 && !value.utf8.contains(0)
                  case "text": return value.utf8.count <= DeveloperWire.fileLimit
                  case "base64": return value.utf8.count <= (DeveloperWire.fileLimit + 2) / 3 * 4
                  case "name":
                      if self == .component { return (1...96).contains(value.utf8.count) && value.utf8.allSatisfy { (32...126).contains($0) } }
                      return self == .pair ? Self.validName(value) : Self.validProjectName(value)
                  case "kind": return ["plugin", "screen"].contains(value)
                  case "since": return Double(value).map { $0.isFinite && $0 >= 0 } == true
                  case "variants", "source", "edits": return !value.isEmpty && value.utf8.count <= DeveloperWire.screenLimit && !value.utf8.contains(0)
                  case "app": return Self.validAppID(value)
                  case "icon": return !value.isEmpty && value.utf8.count <= Self.appIconLimit
                  case "budget": return Int(value).map { (1...12).contains($0) } == true
                  case "seconds": return Int(value).map { (1...60).contains($0) } == true
                  case "direction": return ["forward", "back"].contains(value)
                  case "mode": return ["live", "mock"].contains(value)
                  case "discard", "anonymize", "dry_run": return value == "true" || value == "false"
                  case "step", "offset", "to", "points", "color", "steps", "version": return (1...7).contains(value.utf8.count) && value.utf8.allSatisfy { (48...57).contains($0) }
                  case "tokens": return Int(value).map { (256...64000).contains($0) } == true
                  case "width": return Int(value).map { (1...4096).contains($0) } == true
                  case "limit": return Int(value).map { (1...40).contains($0) } == true
                  default: return !value.isEmpty && value.utf8.count <= 4096 && !value.utf8.contains(0)
                  }
              }), self != .tree || (params["project"] == nil) != (params["screen"] == nil),
              self != .write_file || (params["text"] == nil) != (params["base64"] == nil),
              self != .skin_set_tokens || params["style"] != nil || params["theme"] != nil,
              self != .skin_create || params["brief"] != nil || params["template"] != nil,
              self != .skin_import || (params["source"] == nil) != (params["files"] == nil) else {
            throw DeveloperBridgeError("invalid_params", "Invalid arguments for \(rawValue).")
        }
    }

    public static func validScreenID(_ value: String) -> Bool {
        (1...96).contains(value.utf8.count) && !value.hasPrefix(".") && !value.contains("..")
            && value.utf8.allSatisfy { (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) || $0 == 46 || $0 == 95 || $0 == 45 }
    }

    public static let appIconLimit = (256 << 10) / 3 * 4 + 4

    public static func validAppID(_ value: String) -> Bool {
        let bytes = Array(value.utf8)
        guard (3...48).contains(bytes.count), let first = bytes.first, let last = bytes.last, (97...122).contains(first),
              (97...122).contains(last) || (48...57).contains(last), !value.contains(".."), !value.contains("--") else { return false }
        return bytes.allSatisfy { (97...122).contains($0) || (48...57).contains($0) || $0 == 46 || $0 == 45 }
    }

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

        init(name: String, date: Date, hash: Data, remembered: Bool) {
            self.name = name
            self.date = date
            self.hash = hash
            self.remembered = remembered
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

    private static func hash(_ bytes: [UInt8]) -> Data {
        var digest = [UInt8](repeating: 0, count: Int(CC_SHA256_DIGEST_LENGTH))
        _ = CC_SHA256(bytes, CC_LONG(bytes.count), &digest)
        return Data(digest)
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
        guard SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) == errSecSuccess else {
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
