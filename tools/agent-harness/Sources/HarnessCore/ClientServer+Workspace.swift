import Foundation

extension ClientServer {
    func handleWorkspace(_ request: HTTPRequest, writer: SocketWriter) -> Bool {
        switch (request.method, request.path) {
        case ("GET", "/v1/tasks"):
            guard let tasks else {
                writer.respondJSON(status: 404, ["error": "background tasks are not available"])
                return true
            }
            writer.respondJSON(status: 200, ["tasks": tasks.all.reversed().map { task -> [String: Any] in
                var json = task.json
                json["chat"] = task.chat
                return json
            }])
        case ("POST", "/v1/tasks/detail"):
            guard let tasks,
                  let object = (try? JSONSerialization.jsonObject(with: request.body)) as? [String: Any],
                  let id = (object["id"] as? NSNumber)?.intValue else {
                writer.respondJSON(status: 400, ["error": "expected {\"id\": <task>}"])
                return true
            }
            guard let task = tasks.task(id: id) else {
                writer.respondJSON(status: 404, ["error": "no background task #\(id)"])
                return true
            }
            writer.respondJSON(status: 200, ["task": task.detailJSON])
        case ("POST", "/v1/tasks/stop"), ("POST", "/v1/tasks/remove"), ("POST", "/v1/tasks/retry"):
            guard let tasks,
                  let object = (try? JSONSerialization.jsonObject(with: request.body)) as? [String: Any],
                  let id = (object["id"] as? NSNumber)?.intValue else {
                writer.respondJSON(status: 400, ["error": "expected {\"id\": <task>}"])
                return true
            }
            if request.path.hasSuffix("/retry") {
                switch tasks.retry(id: id) {
                case let .success(task):
                    writer.respondJSON(status: 200, ["ok": true, "task": task.json])
                case let .failure(error):
                    writer.respondJSON(status: 409, ["error": error.message])
                }
                return true
            }
            if request.path.hasSuffix("/remove") {
                writer.respondJSON(status: tasks.remove(id: id) ? 200 : 404, ["ok": true])
                return true
            }
            switch tasks.stop(id: id) {
            case let .success(task):
                writer.respondJSON(status: 200, ["ok": true, "task": task.json])
            case let .failure(error):
                writer.respondJSON(status: 409, ["error": error.message])
            }
        case ("GET", "/v1/automations"):
            writer.respondJSON(status: automations == nil ? 404 : 200, ["automations": (automations?.all ?? []).map(\.json)])
        case ("POST", "/v1/automations/remove"), ("POST", "/v1/automations/pause"):
            guard let automations,
                  let object = (try? JSONSerialization.jsonObject(with: request.body)) as? [String: Any],
                  let id = (object["id"] as? NSNumber)?.intValue else {
                writer.respondJSON(status: 400, ["error": "expected {\"id\": <automation>}"])
                return true
            }
            let done = request.path.hasSuffix("/remove") ? automations.remove(id: id) : automations.setPaused(id: id, object["paused"] as? Bool ?? true)
            writer.respondJSON(status: done ? 200 : 404, done ? ["ok": true] : ["error": "no automation #\(id)"])
        case ("GET", "/v1/plugins"):
            writer.respondJSON(status: integrations == nil ? 404 : 200, ["plugins": (integrations?.all ?? []).map { $0.json(installed: integrations?.installedAt($0.id), storedSecrets: []) }])
        case ("GET", "/v1/model"):
            writer.respondJSON(status: 200, hooks.modelInfo())
        case ("GET", "/v1/models"):
            switch hooks.models() {
            case let .success(models):
                writer.respondJSON(status: 200, ["models": models])
            case let .failure(error):
                writer.respondJSON(status: 422, ["error": error.message])
            }
        case ("POST", "/v1/model"):
            guard let object = (try? JSONSerialization.jsonObject(with: request.body)) as? [String: Any] else {
                writer.respondJSON(status: 400, ["error": "expected {\"model\"?, \"effort\"?}"])
                return true
            }
            switch hooks.setModel(object["model"] as? String, object["effort"] as? String, object["provider"] as? String) {
            case let .success(value):
                var info = hooks.modelInfo()
                info["model"] = value.model
                info["effort"] = value.effort
                writer.respondJSON(status: 200, info)
            case let .failure(error):
                writer.respondJSON(status: 422, ["error": error.message])
            }
        case ("POST", "/v1/plugins/install"):
            guard let object = (try? JSONSerialization.jsonObject(with: request.body)) as? [String: Any], let id = object["id"] as? String else {
                writer.respondJSON(status: 400, ["error": "expected {\"id\"}"])
                return true
            }
            switch hooks.installPlugin(id) {
            case .success:
                writer.respondJSON(status: 200, ["ok": true])
            case let .failure(error):
                writer.respondJSON(status: 422, ["error": error.message])
            }
        case ("GET", "/v1/agents"):
            writer.respondJSON(status: agents == nil ? 404 : 200, ["agents": (agents?.visible ?? []).map(agentJSON)])
        case ("POST", "/v1/agents"):
            guard let agents, let object = (try? JSONSerialization.jsonObject(with: request.body)) as? [String: Any] else {
                writer.respondJSON(status: 400, ["error": "expected {\"name\": ..., \"instructions\": ...}"])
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
            let result = (object["id"] as? NSNumber).map { agents.update(id: $0.intValue, name: object["name"] as? String, instructions: object["instructions"] as? String, speed: object["speed"] as? String, avatar: avatar) } ?? agents.create(name: object["name"] as? String ?? "", instructions: object["instructions"] as? String ?? "", speed: object["speed"] as? String, avatar: avatar)
            switch result {
            case let .success(agent):
                writer.respondJSON(status: 200, ["ok": true, "agent": agentJSON(agent)])
            case let .failure(error):
                writer.respondJSON(status: 422, ["error": error.message])
            }
        case ("POST", "/v1/agents/remove"):
            guard let agents, let object = (try? JSONSerialization.jsonObject(with: request.body)) as? [String: Any], let id = (object["id"] as? NSNumber)?.intValue else {
                writer.respondJSON(status: 400, ["error": "expected {\"id\": <agent>}"])
                return true
            }
            guard let removal = agents.remove(id: id, automations: automations, appHooks: appHooks, groups: groups) else {
                writer.respondJSON(status: 404, ["error": "no agent #\(id)"])
                return true
            }
            goals?.forget(agent: id)
            writer.respondJSON(status: 200, ["ok": true, "removed": removal.json])
        case ("GET", "/v1/memory"):
            guard let memory else {
                writer.respondJSON(status: 404, ["error": "memory is not available"])
                return true
            }
            var reply: [String: Any] = ["memories": memory.all.map(\.json), "learnUsage": appUsage?.isEnabled ?? false]
            if let deepMemory, deepMemory.isInstalled {
                reply["deep"] = deepMemory.status(memory: memory).json.merging(["paused": deepMemory.isPaused]) { $1 }
            }
            writer.respondJSON(status: 200, reply)
        case ("GET", "/v1/memory/deep"):
            guard let deepMemory, deepMemory.isInstalled else {
                writer.respondJSON(status: 404, ["error": "deep memory is not installed"])
                return true
            }
            let lines = URLComponents(string: request.target)?.queryItems?.first { $0.name == "lines" }?.value.flatMap(Int.init) ?? 200
            writer.respondJSON(status: 200, deepMemory.diagnostics(logLines: lines))
        case ("GET", "/v1/memory/recall"):
            guard let deepMemory, deepMemory.isInstalled else {
                writer.respondJSON(status: 404, ["error": "deep memory is not installed"])
                return true
            }
            guard let query = URLComponents(string: request.target)?.queryItems?.first(where: { $0.name == "q" })?.value, !query.isEmpty else {
                writer.respondJSON(status: 400, ["error": "give q"])
                return true
            }
            let items = URLComponents(string: request.target)?.queryItems ?? []
            if let raw = items.first(where: { $0.name == "options" })?.value {
                let options = (try? JSONSerialization.jsonObject(with: Data(raw.utf8))) as? [String: Any] ?? [:]
                let started = Date()
                let traced = deepMemory.recallTrace(query, options: options)
                let seconds = Date().timeIntervalSince(started)
                switch traced {
                case let .success(object):
                    writer.respondJSON(status: 200, ["seconds": seconds, "count": (object["results"] as? [Any])?.count ?? 0, "trace": object["trace"] ?? NSNull()])
                case let .failure(error):
                    writer.respondJSON(status: 502, ["seconds": seconds, "error": error.message])
                }
                return true
            }
            let started = Date()
            let result = deepMemory.recall(query, budget: "low", maxTokens: 600, timeout: DeepMemory.recallTimeout)
            let seconds = Date().timeIntervalSince(started)
            switch result {
            case let .success(found):
                writer.respondJSON(status: 200, ["seconds": seconds, "found": found.map(\.json), "fast": seconds <= DeepMemory.contextTimeout])
            case let .failure(error):
                writer.respondJSON(status: 502, ["seconds": seconds, "error": error.message])
            }
        case ("POST", "/v1/memory/settings"):
            guard let object = (try? JSONSerialization.jsonObject(with: request.body)) as? [String: Any] else {
                writer.respondJSON(status: 400, ["error": "expected {\"learnUsage\": true|false, \"deep\": true|false}"])
                return true
            }
            if let learn = object["learnUsage"] as? Bool, let appUsage {
                appUsage.setEnabled(learn)
            }
            if let deep = object["deep"] as? Bool, let deepMemory {
                deepMemory.setPaused(!deep)
            }
            writer.respondJSON(status: 200, ["ok": true, "learnUsage": appUsage?.isEnabled ?? false, "deep": deepMemory.map { $0.isInstalled && !$0.isPaused } ?? false])
        case ("POST", "/v1/usage"):
            guard let appUsage else {
                writer.respondJSON(status: 404, ["error": "usage learning is not available"])
                return true
            }
            guard let object = (try? JSONSerialization.jsonObject(with: request.body)) as? [String: Any], let raw = object["events"] as? [[String: Any]] else {
                writer.respondJSON(status: 400, ["error": "expected {\"events\": [{\"kind\": \"chat\"|\"feature\", \"name\": \"…\", \"type\": \"group\", \"at\": <unix seconds>}]}"])
                return true
            }
            let events = raw.prefix(500).compactMap { entry -> UsageEvent? in
                guard let kind = (entry["kind"] as? String).flatMap(UsageEvent.Kind.init(rawValue:)), let name = entry["name"] as? String, let at = (entry["at"] as? NSNumber)?.doubleValue else {
                    return nil
                }
                return UsageEvent(kind: kind, name: name, type: entry["type"] as? String, date: Date(timeIntervalSince1970: at))
            }
            let recorded = appUsage.record(events)
            writer.respondJSON(status: 200, ["ok": true, "recorded": recorded, "learnUsage": appUsage.isEnabled])
        case ("POST", "/v1/memory/forget"):
            guard let memory, let object = (try? JSONSerialization.jsonObject(with: request.body)) as? [String: Any], let id = (object["id"] as? NSNumber)?.intValue else {
                writer.respondJSON(status: 400, ["error": "expected {\"id\": <memory id>}"])
                return true
            }
            guard memory.forget(id: id) else {
                writer.respondJSON(status: 404, ["error": "no memory #\(id)"])
                return true
            }
            journal.log("memory", "forgot #\(id) from a client")
            writer.respondJSON(status: 200, ["ok": true])
        default:
            return false
        }
        return true
    }
}

extension ClientServer {
    func routines(of agent: Int) -> [[String: Any]] {
        let owned = (automations?.all ?? []).filter { $0.agent == agent }.map { $0.json.merging(["type": $0.kind.rawValue]) { $1 } }
        return owned + (appHooks?.all ?? []).filter { $0.agent == agent }.map { $0.json.merging(["type": "hook"]) { $1 } }
    }

    func agentJSON(_ agent: CustomAgent) -> [String: Any] {
        let count = (automations?.all ?? []).filter { $0.agent == agent.id }.count + (appHooks?.all ?? []).filter { $0.agent == agent.id }.count
        return agent.json.merging(["routines": count]) { $1 }
    }
}

extension ClientServer {
    static let titlePrompt = "You name chats in a Telegram assistant's chat list. Reply with only a title of 2 to 5 words that captures what the user wants, in the language of their message. Use sentence case. No quotes, no emoji, no trailing period."

    static func titleRequest(text: String, reply: String?) -> String {
        var request = "User's first message:\n" + String(text.prefix(1500))
        if let reply = reply?.trimmingCharacters(in: .whitespacesAndNewlines), !reply.isEmpty {
            request += "\n\nAssistant's reply:\n" + String(reply.prefix(600))
        }
        return request
    }

    static func cleanTitle(_ raw: String) -> String? {
        var title = raw.components(separatedBy: .newlines).first { !$0.trimmingCharacters(in: .whitespaces).isEmpty } ?? ""
        title = title.trimmingCharacters(in: .whitespaces)
        if title.lowercased().hasPrefix("title:") {
            title = String(title.dropFirst(6))
        }
        title = title.trimmingCharacters(in: CharacterSet(charactersIn: " \"'“”«»*#`.").union(.whitespaces))
        guard !title.isEmpty else {
            return nil
        }
        return title.count > 48 ? String(title.prefix(47)).trimmingCharacters(in: .whitespaces) + "…" : title
    }
}
