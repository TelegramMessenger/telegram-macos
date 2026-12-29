import Foundation

package struct HTMLMultiplayerLink: Equatable {
    let game: String
    package let key: String
    package let watching: Bool

    package init?(_ text: String, host: String, forceWatch: Bool) {
        guard let url = URL(string: text.trimmingCharacters(in: .whitespacesAndNewlines)), url.scheme?.lowercased() == "https", url.host?.lowercased() == host.lowercased(),
              let components = URLComponents(url: url, resolvingAgainstBaseURL: false), let key = components.queryItems?.first(where: { $0.name == "key" })?.value,
              key.count >= 24, key.count <= 100 else {
            return nil
        }
        let path = url.pathComponents.filter { $0 != "/" }
        guard path.count == 2, ["play", "watch"].contains(path[0]), path[1].allSatisfy({ $0.isLetter || $0.isNumber || $0 == "-" }) else {
            return nil
        }
        game = path[1]
        self.key = key
        watching = path[0] == "watch" || forceWatch
    }

    package var path: String {
        guard watching else {
            return "api/games/\(game)/join"
        }
        var query = URLComponents()
        query.queryItems = [URLQueryItem(name: "key", value: key)]
        return "api/games/\(game)/view" + (query.string ?? "")
    }
}

package struct HTMLMultiplayerConnection {
    private static let actionNames = ["raid": "attack", "reset": "rematch"]
    static let pendingLimit = 8
    static let pingInterval: TimeInterval = 5

    private(set) var isConnected = false
    private var attempts = 0
    private var nextRetry: TimeInterval = 0
    private var lastPing: TimeInterval = 0
    private var pending: [String: [String: Any]] = [:]

    package init() {}

    package static func playerName(_ name: String) -> String {
        var name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        while name.utf16.count > 24 { name.removeLast() }
        return name.isEmpty ? "Player" : name
    }

    package func canRetry(at now: TimeInterval) -> Bool {
        return now >= nextRetry
    }

    package mutating func takePing(at now: TimeInterval) -> Bool {
        guard isConnected, now - lastPing >= Self.pingInterval else {
            return false
        }
        lastPing = now
        return true
    }

    package mutating func loadFailed(at now: TimeInterval) {
        nextRetry = now + 4
    }

    package mutating func readFailed(at now: TimeInterval) {
        isConnected = false
        attempts += 1
        nextRetry = now + min(12, pow(1.6, Double(attempts)))
    }

    package mutating func writeFailed(at now: TimeInterval) {
        isConnected = false
        nextRetry = now + 2
    }

    package mutating func send(_ action: [String: Any], id: String) -> [String: Any]? {
        guard isConnected, pending.count < Self.pendingLimit else {
            return nil
        }
        var action = action
        if let type = action["type"] as? String, let name = Self.actionNames[type] {
            action["type"] = name
        }
        action["requestId"] = id
        pending[id] = action
        return action
    }

    package mutating func receive(_ message: [String: Any]) -> [[String: Any]] {
        switch message["type"] as? String {
        case "state":
            let unsent = isConnected ? [] : Array(pending.values)
            isConnected = true
            attempts = 0
            return unsent
        case "ack":
            if let id = message["requestId"] as? String { pending.removeValue(forKey: id) }
        case "error":
            if let id = message["requestId"] as? String { pending.removeValue(forKey: id) } else { pending.removeAll() }
        default:
            break
        }
        return []
    }

    package mutating func reset() {
        isConnected = false
        attempts = 0
        nextRetry = 0
        pending.removeAll()
    }
}
