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

    public static let screenMethods: Set<DeveloperMethod> = [.list_screens, .current_screen, .read_screen, .edit_screen, .write_screen, .revert_screen,
                                                             .read_components, .write_components, .history, .undo, .redo, .goto]

    public var changesScreen: Bool {
        [.edit_screen, .write_screen, .revert_screen, .write_components, .undo, .redo, .goto].contains(self)
    }

    public var required: [String] {
        switch self {
        case .hello, .list_projects, .stop, .list_screens, .current_screen, .read_components: return []
        case .pair: return ["name"]
        case .create_project: return ["kind", "name"]
        case .open_folder: return ["path"]
        case .docs: return ["query"]
        case .write_file, .delete_file, .read_file: return ["project", "path"]
        case .read_screen, .revert_screen, .history, .undo, .redo: return ["id"]
        case .edit_screen: return ["id", "edits"]
        case .write_screen: return ["id", "source"]
        case .write_components: return ["source"]
        case .goto: return ["id", "version"]
        default: return ["project"]
        }
    }

    public var optional: [String] {
        switch self {
        case .logs: return ["since"]
        case .write_file: return ["text", "base64"]
        case .edit_screen, .write_components: return ["request", "dry_run"]
        case .write_screen: return ["request"]
        case .undo, .redo: return ["steps"]
        default: return []
        }
    }

    public func validate(_ params: [String: String]) throws {
        let keys = Set(params.keys)
        guard keys.isSuperset(of: required), keys.isSubset(of: required + optional),
              params.allSatisfy({ key, value in
                  switch key {
                  case "text": return value.utf8.count <= DeveloperWire.fileLimit
                  case "base64": return value.utf8.count <= (DeveloperWire.fileLimit + 2) / 3 * 4
                  case "name": return self == .pair ? Self.validName(value) : Self.validProjectName(value)
                  case "kind": return ["plugin", "screen"].contains(value)
                  case "since": return Double(value).map { $0.isFinite && $0 >= 0 } == true
                  case "source", "edits": return !value.isEmpty && value.utf8.count <= DeveloperWire.screenLimit && !value.utf8.contains(0)
                  case "id": return Self.validScreenID(value)
                  case "dry_run": return value == "true" || value == "false"
                  case "steps", "version": return (1...7).contains(value.utf8.count) && value.utf8.allSatisfy { (48...57).contains($0) }
                  default: return !value.isEmpty && value.utf8.count <= 4096 && !value.utf8.contains(0)
                  }
              }), self != .write_file || (params["text"] == nil) != (params["base64"] == nil) else {
            throw DeveloperBridgeError("invalid_params", "Invalid arguments for \(rawValue).")
        }
    }

    public static func validScreenID(_ value: String) -> Bool {
        (1...96).contains(value.utf8.count) && !value.hasPrefix(".") && !value.contains("..")
            && value.utf8.allSatisfy { (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) || $0 == 46 || $0 == 95 || $0 == 45 }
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

public struct DeveloperFrame {
    private var buffer = Data()
    public init() {}

    public mutating func append(_ data: Data) throws -> Data? {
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

    private func save(_ updated: [Tool]) throws {
        try folder.write("clients", bytes: JSONEncoder().encode(updated), preservePermissions: false)
        tools = updated
    }

    public func allow(_ name: String) throws -> String {
        var updated = tools.filter { $0.name != name }
        guard DeveloperMethod.validName(name), updated.count < 32 else { throw DeveloperBridgeError("pairing_limit", "Invalid name or too many paired tools.") }
        var bytes = [UInt8](repeating: 0, count: 32)
        guard SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) == errSecSuccess else {
            throw DeveloperBridgeError("random_failed", "Could not generate a pairing token.")
        }
        updated.append(Tool(name: name, date: Date(), hash: Self.hash(bytes)))
        try save(updated)
        return Data(bytes).base64EncodedString()
    }

    public func remove(_ name: String) throws {
        try save(tools.filter { $0.name != name })
    }

    public func tool(for token: String?) throws -> Tool {
        guard let token, token.utf8.count == 44, let bytes = Data(base64Encoded: token), bytes.count == 32 else {
            throw DeveloperBridgeError("unauthorized", "Pair this tool in Loom Developer.")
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
