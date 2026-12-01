import Foundation

extension ClientServer {
    static let features = ["groups", "profiles", "routines"]

    func handleGroups(_ request: HTTPRequest, writer: SocketWriter) -> Bool {
        let object: [String: Any]?
        switch (request.method, request.path) {
        case ("GET", "/v1/groups"):
            object = nil
        case ("POST", "/v1/groups"), ("POST", "/v1/groups/remove"), ("POST", "/v1/agents/profile"), ("POST", "/v1/automations/update"), ("POST", "/v1/hooks/pause"), ("POST", "/v1/hooks/remove"), ("POST", "/v1/hooks/update"):
            object = (try? JSONSerialization.jsonObject(with: request.body)) as? [String: Any]
        default:
            return false
        }
        let id = (object?["id"] as? NSNumber)?.intValue
        switch (request.method, request.path) {
        case ("GET", "/v1/groups"):
            writer.respondJSON(status: groups == nil ? 404 : 200, ["groups": (groups?.all ?? []).map(\.json)])
        case ("POST", "/v1/groups"):
            guard let groups, let object else {
                writer.respondJSON(status: 400, ["error": "expected {\"name\": ..., \"members\": [<agent id>]}"])
                return true
            }
            let avatar: AgentAvatar?
            switch AgentAvatar.parse(object["avatar"]) {
            case let .success(value):
                avatar = value
            case let .failure(error):
                writer.respondJSON(status: 422, ["error": error.message])
                return true
            }
            var members: [Int]?
            switch AgentGroups.memberIds(object["members"], agents: groups.agents) {
            case let .success(value)?:
                members = value
            case let .failure(error)?:
                writer.respondJSON(status: 422, ["error": error.message])
                return true
            case nil:
                members = nil
            }
            let discuss = object["discuss"] as? Bool
            let summary = object["summary"] as? Bool
            let result = id.map { groups.update(id: $0, name: object["name"] as? String, members: members, discuss: discuss, summary: summary, avatar: avatar) } ?? groups.create(name: object["name"] as? String ?? "", members: members ?? [], discuss: discuss, summary: summary, avatar: avatar)
            switch result {
            case let .success(group):
                writer.respondJSON(status: 200, ["ok": true, "group": group.json])
            case let .failure(error):
                writer.respondJSON(status: 422, ["error": error.message])
            }
        case ("POST", "/v1/groups/remove"):
            guard let groups, let id else {
                writer.respondJSON(status: 400, ["error": "expected {\"id\": <group>}"])
                return true
            }
            let removed = groups.remove(id: id)
            writer.respondJSON(status: removed ? 200 : 404, removed ? ["ok": true] : ["error": "no group #\(id)"])
        case ("POST", "/v1/agents/profile"):
            guard let agents, let id else {
                writer.respondJSON(status: 400, ["error": "expected {\"id\": <agent>}"])
                return true
            }
            guard let agent = agents.visible.first(where: { $0.id == id }) else {
                writer.respondJSON(status: 404, ["error": "This agent was removed."])
                return true
            }
            writer.respondJSON(status: 200, ["agent": agentJSON(agent), "routines": routines(of: id), "groups": (groups?.groups(containing: id) ?? []).map(\.json)])
        case ("POST", "/v1/automations/update"):
            guard let automations, let object, let id else {
                writer.respondJSON(status: 400, ["error": "expected {\"id\": <automation>, \"title\"?, \"instructions\"?, \"every_minutes\"?, \"at\"?, \"chat\"?}"])
                return true
            }
            guard automations.all.contains(where: { $0.id == id }) else {
                writer.respondJSON(status: 404, ["error": "no automation #\(id)"])
                return true
            }
            var at: Date?
            if let raw = object["at"], !(raw is NSNull) {
                guard let text = raw as? String, let parsed = ISO8601DateFormatter().date(from: text) else {
                    writer.respondJSON(status: 422, ["error": "at must be an ISO 8601 date with a time zone"])
                    return true
                }
                at = parsed
            }
            let chat = (object["chat"] as? String) ?? (object["chat"] as? NSNumber)?.stringValue
            let result = automations.update(id: id, title: object["title"] as? String, instructions: (object["instructions"] ?? object["prompt"]) as? String, everyMinutes: (object["every_minutes"] as? NSNumber)?.intValue, at: at, chat: chat)
            switch result {
            case let .success(automation):
                writer.respondJSON(status: 200, ["ok": true, "automation": automation.json])
            case let .failure(error):
                writer.respondJSON(status: 422, ["error": error.message])
            }
        case ("POST", "/v1/hooks/pause"), ("POST", "/v1/hooks/remove"), ("POST", "/v1/hooks/update"):
            guard let appHooks, let object, let id else {
                writer.respondJSON(status: 400, ["error": "expected {\"id\": <hook>}"])
                return true
            }
            guard appHooks.all.contains(where: { $0.id == id }) else {
                writer.respondJSON(status: 404, ["error": "no hook #\(id)"])
                return true
            }
            if request.path.hasSuffix("/remove") {
                let removed = appHooks.remove(id: id)
                writer.respondJSON(status: removed ? 200 : 404, removed ? ["ok": true] : ["error": "no hook #\(id)"])
                return true
            }
            if request.path.hasSuffix("/pause") {
                switch appHooks.pause(id: id, paused: object["paused"] as? Bool ?? true) {
                case .success:
                    writer.respondJSON(status: 200, ["ok": true])
                case let .failure(error):
                    writer.respondJSON(status: 404, ["error": error.message])
                }
                return true
            }
            var chats: [String]??
            if let raw = object["chats"] {
                if raw is NSNull {
                    chats = .some(nil)
                } else if let list = raw as? [Any] {
                    chats = .some(list.map { ($0 as? NSNumber)?.stringValue ?? "\($0)" })
                } else {
                    writer.respondJSON(status: 422, ["error": "chats must list chat ids, or be null for every chat"])
                    return true
                }
            }
            switch appHooks.update(id: id, title: object["title"] as? String, instructions: object["instructions"] as? String, chats: chats) {
            case let .success(hook):
                writer.respondJSON(status: 200, ["ok": true, "hook": hook.json])
            case let .failure(error):
                writer.respondJSON(status: 422, ["error": error.message])
            }
        default:
            return false
        }
        return true
    }
}
