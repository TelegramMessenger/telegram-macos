import Foundation

extension ClientServer {
    static func queryFlag(_ query: String?, _ name: String) -> Bool {
        guard let query, let items = URLComponents(string: "?" + query)?.queryItems else {
            return false
        }
        guard let value = items.first(where: { $0.name == name })?.value else {
            return false
        }
        return value == "1" || value == "true"
    }

    func handleAppHooks(_ request: HTTPRequest, writer: SocketWriter) -> Bool {
        switch (request.method, request.path) {
        case ("GET", "/v1/hooks"):
            guard let appHooks else {
                writer.respondJSON(status: 404, ["error": "hooks are not available"])
                return true
            }
            if ClientServer.queryFlag(request.query, "all") {
                writer.respondJSON(status: 200, ["hooks": appHooks.all.map(appHooks.status), "version": appHooks.stamp])
                return true
            }
            writer.respondJSON(status: 200, ["hooks": hooks.lockdown() ? [] : appHooks.all.filter { !$0.paused }.map(\.clientJSON), "version": appHooks.stamp])
            return true
        case ("POST", "/v1/hooks/chat-agent"):
            guard let appHooks else {
                writer.respondJSON(status: 404, ["error": "hooks are not available"])
                return true
            }
            guard !hooks.lockdown() else {
                writer.respondJSON(status: 409, ["error": "Lockdown Mode is on in Telegram: agents can't be added to chats"])
                return true
            }
            guard let object = (try? JSONSerialization.jsonObject(with: request.body)) as? [String: Any], let agentId = (object["agent"] as? NSNumber)?.intValue, let chat = ClientServer.chatId(object["chat"]) else {
                writer.respondJSON(status: 400, ["error": "expected {\"agent\": <agent id>, \"chat\": <chat id>, \"report_to\": <assistant chat>}"])
                return true
            }
            guard agents?.find(NSNumber(value: agentId)) != nil else {
                writer.respondJSON(status: 404, ["error": "no agent #\(agentId)"])
                return true
            }
            let reportTo = (object["report_to"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            switch appHooks.addToChat(agent: agentId, chat: chat, reportTo: reportTo) {
            case let .success(result):
                writer.respondJSON(status: 200, ["ok": true, "added": result.added, "hook": result.hook.json])
            case let .failure(error):
                writer.respondJSON(status: 422, ["error": error.message])
            }
            return true
        case ("POST", "/v1/hooks/run") where hooks.lockdown(), ("POST", "/v1/hooks/event") where hooks.lockdown():
            writer.respondJSON(status: 409, ["error": "Lockdown Mode is on in Telegram: hooks don't run", "matched": 0])
            return true
        case ("POST", "/v1/hooks/run"):
            guard let appHooks else {
                writer.respondJSON(status: 404, ["error": "hooks are not available"])
                return true
            }
            guard let object = (try? JSONSerialization.jsonObject(with: request.body)) as? [String: Any], let eventName = object["event"] as? String, let event = AppHook.Event(rawValue: eventName), event.isTransform, let chat = ClientServer.chatId(object["chat"]), let text = object["text"] as? String else {
                writer.respondJSON(status: 400, ["error": "expected {\"event\": \"before_send\", \"chat\": <id>, \"text\": str}"])
                return true
            }
            let (status, body) = runAppHooks(appHooks, event: event, chat: chat, text: text)
            writer.respondJSON(status: status, body)
            return true
        case ("POST", "/v1/hooks/event"):
            guard let appHooks else {
                writer.respondJSON(status: 404, ["error": "hooks are not available"])
                return true
            }
            guard let object = (try? JSONSerialization.jsonObject(with: request.body)) as? [String: Any], let eventName = object["event"] as? String, let event = AppHook.Event(rawValue: eventName), !event.isTransform, let chat = ClientServer.chatId(object["chat"]), let messages = (object["messages"] as? [[String: Any]]) ?? (object["message"] as? [String: Any]).map({ [$0] }), !messages.isEmpty else {
                writer.respondJSON(status: 400, ["error": "expected {\"event\": \"message_received\", \"chat\": <id>, \"kind\": \"private\", \"title\": str, \"message\": {\"id\", \"from\", \"text\"}}"])
                return true
            }
            let title = (object["title"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? chat
            let delivery = (object["delivery"] as? String).flatMap { $0.isEmpty ? nil : String($0.prefix(200)) }
            let result = appHooks.receive(event, chat: chat, kind: object["kind"] as? String, title: title, messages: Array(messages.prefix(AppHooks.maximumBatch)), delivery: delivery)
            writer.respondJSON(status: 202, ["matched": result.matched, "duplicate": result.duplicate])
            return true
        default:
            return false
        }
    }

    func runAppHooks(_ appHooks: AppHooks, event: AppHook.Event, chat: String, text: String) -> (Int, [String: Any]) {
        let active = appHooks.active(event, chat: chat)
        guard !active.isEmpty, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, text.count <= AppHooks.maximumText else {
            return (200, ["text": text, "changed": false, "hooks": [Int]()])
        }
        let started = Date()
        var current = text
        var applied: [Int] = []
        var route = "main model"
        for hook in active {
            let agent = hook.agent.flatMap { agents?.find(NSNumber(value: $0)) }
            let maxTokens = max(120, min(2_000, current.utf8.count / 2 + 120))
            let system = AppHooks.system(for: hook, agent: agent) + (event != .beforePollSend && AppHooks.hasTags(current) ? " " + AppHooks.tagRule : "")
            if agent?.lane != .deep, let onDevice = hooks.onDeviceTransform, case let .success(raw) = onDevice(system, current), let accepted = AppHooks.accept(raw, original: current, event: event) {
                appHooks.noteRun(id: hook.id)
                if accepted != current {
                    applied.append(hook.id)
                    current = accepted
                }
                route = "on device"
                continue
            }
            switch hooks.transform(system, current, maxTokens, AppHooks.transformTimeout) {
            case let .success(raw):
                appHooks.noteRun(id: hook.id)
                guard let accepted = AppHooks.accept(raw, original: current, event: event) else {
                    journal.log("hooks", "#\(hook.id) \(event.rawValue) answer not usable, kept the text")
                    continue
                }
                if accepted != current {
                    applied.append(hook.id)
                    current = accepted
                }
            case let .failure(error):
                journal.log("hooks", "#\(hook.id) \(event.rawValue) failed: \(error.message)")
                return (502, ["error": error.message])
            }
        }
        journal.log("hooks", "\(event.rawValue) in \(chat): \(active.count) hook(s), \(applied.isEmpty ? "unchanged" : "rewritten") in \(String(format: "%.1f", Date().timeIntervalSince(started)))s (\(route))")
        return (200, ["text": current, "changed": current != text, "hooks": applied])
    }
}
