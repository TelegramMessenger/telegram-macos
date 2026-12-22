import DeveloperSocket
import Foundation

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

    static func hash(_ bytes: [UInt8]) -> Data {
        let k: [UInt32] = [
            0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5,
            0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3, 0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174,
            0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
            0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967,
            0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13, 0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85,
            0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
            0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3,
            0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208, 0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2,
        ]
        var h: [UInt32] = [
            0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a,
            0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19,
        ]
        var padded = bytes
        let bitLength = UInt64(bytes.count) &* 8
        padded.append(0x80)
        while padded.count % 64 != 56 { padded.append(0) }
        for shift in stride(from: 56, through: 0, by: -8) {
            padded.append(UInt8(truncatingIfNeeded: bitLength >> shift))
        }
        var w = [UInt32](repeating: 0, count: 64)
        @inline(__always) func rotr(_ x: UInt32, _ n: UInt32) -> UInt32 { (x >> n) | (x << (32 - n)) }
        for offset in stride(from: 0, to: padded.count, by: 64) {
            for i in 0..<16 {
                let j = offset + i * 4
                w[i] = (UInt32(padded[j]) << 24) | (UInt32(padded[j + 1]) << 16) | (UInt32(padded[j + 2]) << 8) | UInt32(padded[j + 3])
            }
            for i in 16..<64 {
                let s0 = rotr(w[i - 15], 7) ^ rotr(w[i - 15], 18) ^ (w[i - 15] >> 3)
                let s1 = rotr(w[i - 2], 17) ^ rotr(w[i - 2], 19) ^ (w[i - 2] >> 10)
                w[i] = w[i - 16] &+ s0 &+ w[i - 7] &+ s1
            }
            var a = h[0], b = h[1], c = h[2], d = h[3], e = h[4], f = h[5], g = h[6], hh = h[7]
            for i in 0..<64 {
                let s1 = rotr(e, 6) ^ rotr(e, 11) ^ rotr(e, 25)
                let ch = (e & f) ^ ((~e) & g)
                let temp1 = hh &+ s1 &+ ch &+ k[i] &+ w[i]
                let s0 = rotr(a, 2) ^ rotr(a, 13) ^ rotr(a, 22)
                let maj = (a & b) ^ (a & c) ^ (b & c)
                let temp2 = s0 &+ maj
                hh = g; g = f; f = e; e = d &+ temp1
                d = c; c = b; b = a; a = temp1 &+ temp2
            }
            h[0] = h[0] &+ a; h[1] = h[1] &+ b; h[2] = h[2] &+ c; h[3] = h[3] &+ d
            h[4] = h[4] &+ e; h[5] = h[5] &+ f; h[6] = h[6] &+ g; h[7] = h[7] &+ hh
        }
        var digest = [UInt8]()
        digest.reserveCapacity(32)
        for word in h {
            digest.append(UInt8(truncatingIfNeeded: word >> 24))
            digest.append(UInt8(truncatingIfNeeded: word >> 16))
            digest.append(UInt8(truncatingIfNeeded: word >> 8))
            digest.append(UInt8(truncatingIfNeeded: word))
        }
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
