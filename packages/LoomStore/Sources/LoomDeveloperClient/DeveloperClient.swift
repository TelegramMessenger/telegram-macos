import Foundation
import LoomDeveloperBridge

public final class DeveloperClient {
    private struct Tokens: Codable {
        var active: String?
        var clients: [String: String] = [:]
    }

    let directory: URL
    private let endpoints: [URL]
    private let profile: String
    private var autoPairPaused = false
    public var name: String?

    public init(name: String? = nil, directory: URL? = nil, endpoints: [URL] = DeveloperEndpoint.candidates()) {
        self.name = name
        self.endpoints = endpoints
        self.directory = directory ?? ((try? DeveloperEndpoint.supportFolder()) ?? FileManager.default.homeDirectoryForCurrentUser).appendingPathComponent("Loom Developer CLI")
        profile = endpoints.first?.deletingLastPathComponent().lastPathComponent ?? "LoomDev"
    }

    private func tokenFile<T>(_ update: Bool = false, body: (inout Tokens) throws -> T) throws -> T {
        let folder = try DeveloperDirectory.privateFolder(directory)
        return try folder.exclusively {
            var profiles: [String: Tokens] = try folder.exists("token") ? JSONDecoder().decode([String: Tokens].self, from: folder.read("token", limit: 1 << 20)) : [:]
            var tokens = profiles[profile] ?? Tokens()
            let result = try body(&tokens)
            if update {
                profiles[profile] = tokens
                try folder.write("token", bytes: JSONEncoder().encode(profiles), preservePermissions: false)
            }
            return result
        }
    }

    @discardableResult
    public func pair(_ name: String) throws -> [String: String] {
        try DeveloperMethod.pair.validate(["name": name])
        let result = try DeveloperConnection.call(DeveloperRequest(method: "pair", params: ["name": name]), endpoints: endpoints)
        guard let fields = result as? [String: String], let token = fields["token"], Data(base64Encoded: token)?.count == 32 else {
            throw DeveloperBridgeError("invalid_response", "The pairing response contains no valid token.")
        }
        try tokenFile(true) {
            $0.active = name
            $0.clients[name] = token
        }
        self.name = name
        return ["paired": name]
    }

    public func call(_ method: DeveloperMethod, params: [String: String], autoPair: Bool = false) throws -> Any {
        try method.validate(params)
        let (client, saved) = try tokenFile { tokens -> (String, String?) in
            let client = self.name ?? tokens.active ?? "Loom CLI"
            return (client, tokens.clients[client])
        }
        if let saved {
            do {
                return try DeveloperConnection.call(DeveloperRequest(method: method.rawValue, token: saved, params: params), endpoints: endpoints)
            } catch let error as DeveloperBridgeError where error.code == "unauthorized" && autoPair && !autoPairPaused {
                try tokenFile(true) { tokens in
                    if tokens.clients[client] == saved { tokens.clients[client] = nil }
                }
            }
        }
        guard autoPair, !autoPairPaused else { throw DeveloperBridgeError("unauthorized", "Run loom dev pair --name \"\(client)\" first.") }
        do { try pair(client) }
        catch let error as DeveloperBridgeError where ["denied", "timeout", "cooldown"].contains(error.code) {
            autoPairPaused = true
            throw DeveloperBridgeError(error.code, "\(error.message) Run loom dev pair --name \"\(client)\".")
        }
        guard let token = try tokenFile(body: { $0.clients[client] }) else { throw DeveloperBridgeError("unauthorized", "Run loom dev pair --name \"\(client)\" first.") }
        return try DeveloperConnection.call(DeveloperRequest(method: method.rawValue, token: token, params: params), endpoints: endpoints)
    }
}
