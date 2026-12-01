import CryptoKit
import Foundation

public struct ToolService {
    public let id: String
    public let instructions: String
    public let unavailable: String
    public let timeout: Int
    public let parallel: Bool
    public let parallelTools: [String]
    public let tools: [[String: Any]]

    public init(id: String, instructions: String, unavailable: String, timeout: Int = 240, parallel: Bool = false, parallelTools: [String] = [], tools: [[String: Any]]) {
        self.id = id
        self.instructions = instructions
        self.unavailable = unavailable
        self.timeout = timeout
        self.parallel = parallel
        self.parallelTools = parallelTools
        self.tools = tools
    }

    public var runsInParallel: Bool {
        return parallel || !parallelTools.isEmpty
    }

    var serverArguments: [String] {
        if parallel {
            return ["parallel"]
        }
        return parallelTools.isEmpty ? [] : ["parallel=" + parallelTools.joined(separator: ","), "wait=\(serialWait)"]
    }

    static let longestConfirmation = 190

    var serialWait: Int {
        return max(10, timeout - ToolService.longestConfirmation)
    }

    public var names: [String] {
        return tools.compactMap { $0["name"] as? String }
    }

    public var json: [String: Any] {
        return ["tools": tools.map(ToolSchemas.relaxed), "instructions": instructions]
    }
}

public struct ToolReply {
    public var body: [String: Any]

    public static func ok(_ result: Any, _ extra: [String: Any] = [:]) -> ToolReply {
        var body = extra
        body["ok"] = true
        body["result"] = result
        return ToolReply(body: body)
    }

    public static func fail(_ message: String) -> ToolReply {
        return ToolReply(body: ["ok": false, "error": message])
    }

    public static func from<T>(_ result: Result<T, HarnessFailure>, _ transform: (T) -> Any) -> ToolReply {
        switch result {
        case let .success(value):
            return .ok(transform(value))
        case let .failure(error):
            return .fail(error.message)
        }
    }
}

public protocol ToolHandler: AnyObject {
    func call(_ tool: String, body: Data) -> ToolReply
}

public struct ToolArguments {
    public let object: [String: Any]

    public init(_ body: Data) {
        object = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any] ?? [:]
    }

    public init(_ object: [String: Any]) {
        self.object = object
    }

    public subscript(_ key: String) -> Any? {
        let value = object[key]
        return value is NSNull ? nil : value
    }

    public func string(_ key: String) -> String {
        return object[key] as? String ?? ""
    }

    public func trimmed(_ key: String) -> String {
        return string(key).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public func optionalString(_ key: String) -> String? {
        return object[key] as? String
    }

    public func int(_ key: String) -> Int? {
        return (object[key] as? NSNumber)?.intValue
    }

    public func bool(_ key: String) -> Bool? {
        return object[key] as? Bool
    }
}

public enum ToolCatalog {
    public static var services: [ToolService] {
        return [telegram, mac, secrets, tasks, widgets, plugins, macMCP, harness, memory, web, media, gmail, phone]
    }

    public static func service(_ id: String) -> ToolService? {
        return services.first { $0.id == id }
    }

    public static func generation(config: HarnessConfig) -> String {
        let tools = services.flatMap(\.names)
        let digest = SHA256.hash(data: Data((GuestFiles.soul(config: config) + tools.joined(separator: ",")).utf8))
        return digest.prefix(8).map { String(format: "%02x", $0) }.joined()
    }

    static let maxSignature = 60

    public static func signature(_ properties: [String: Any], required: [String]) -> String {
        guard !properties.isEmpty else {
            return ""
        }
        let names = properties.keys.sorted { lhs, rhs in
            let left = required.contains(lhs), right = required.contains(rhs)
            return left != right ? left : lhs < rhs
        }
        var parts: [String] = []
        for name in names {
            let part = required.contains(name) ? name + "*" : name
            let candidate = (parts + [part]).joined(separator: ", ")
            if candidate.count + 2 > maxSignature && !required.contains(name) {
                parts.append("…")
                break
            }
            parts.append(part)
        }
        return "(" + parts.joined(separator: ", ") + ")"
    }

    public static func tool(_ name: String, _ description: String, _ properties: [String: Any], required: [String] = []) -> [String: Any] {
        let signature = signature(properties, required: required)
        let text = signature.isEmpty || description.hasPrefix("(") ? description : signature + " " + description
        return ["name": name, "description": text, "inputSchema": ["type": "object", "properties": properties, "required": required]]
    }
}

public final class ToolRouter {
    private let lock = NSLock()
    private var handlers: [String: ToolHandler] = [:]
    public var onCall: ((String, String, TimeInterval, ToolReply) -> Void)?
    public var lockdown: () -> Bool = { false }
    public var guardian: InjectionGuard?
    public var attribute: (String) -> ActiveCaller = { _ in ActiveCaller() }
    public var running: () -> [String] = { [] }
    public var deliver: (String) -> String = { $0 }
    public var chatForAgentSession: (String) -> String? = { _ in nil }

    public var learnAgentSession: (_ id: String, _ like: String) -> Void = { _, _ in }

    public func builtinCaller(agentSession: String, conversation: String = "", running: [String]) -> (session: String, scope: String?) {
        if !agentSession.isEmpty, let key = chatForAgentSession(agentSession) {
            return (key, key)
        }
        if !conversation.isEmpty, let key = chatForAgentSession(conversation) {
            if !agentSession.isEmpty {
                learnAgentSession(agentSession, conversation)
            }
            return (key, key)
        }
        let fallback: String
        if let restricted = running.first(where: { guardian?.isRestricted($0) == true }) {
            fallback = restricted
        } else if running.count == 1, let only = running.first {
            fallback = only
        } else {
            fallback = guardian?.strictest(running) ?? InjectionGuard.unattributed
        }
        let id = agentSession.isEmpty ? conversation : agentSession
        if !id.isEmpty {
            return (fallback, "hermes:" + id)
        }
        return (fallback, fallback == InjectionGuard.unattributed ? nil : fallback)
    }
    public static let hostOnlyParameters: Set<String> = [InjectionGuard.taintedParameter, InjectionGuard.saidParameter, InjectionGuard.sourceParameter, "_host", RedirectGates.parameter]

    public init() {}

    public func register(_ service: String, _ handler: ToolHandler?) {
        lock.lock()
        handlers[service] = handler
        lock.unlock()
    }

    public func handler(_ service: String) -> ToolHandler? {
        lock.lock()
        defer { lock.unlock() }
        return handlers[service]
    }

    public func call(service: String, tool: String, body: Data, fromUser: Bool = false) -> ToolReply? {
        guard let spec = ToolCatalog.service(service) else {
            return nil
        }
        guard !lockdown() || LockdownPolicy.allows(service: service, tool: tool) else {
            return .fail(LockdownPolicy.refusal(service: service, tool: tool))
        }
        guard let handler = handler(service) else {
            return .fail(spec.unavailable)
        }
        let started = Date()
        guard let guardian, !fromUser else {
            let reply = handler.call(tool, body: ToolRouter.marked(ToolSchemas.fit(body, tool: tool, in: spec), [:]))
            onCall?(service, tool, Date().timeIntervalSince(started), reply)
            return reply
        }
        let caller = attribute(tool)
        let busy = running()
        guardian.noteActive(busy)
        let session = guardian.session(for: caller, running: busy, deliver: deliver)
        if let refusal = guardian.check(session: session, chat: caller.chat, service: service, tool: tool, body: body) {
            onCall?(service, tool, Date().timeIntervalSince(started), refusal)
            return refusal
        }
        var extra: [String: Any] = [:]
        if service == "telegram" {
            extra = guardian.telegramMarks(session: session)
        } else if service == "memory" {
            extra[InjectionGuard.sourceParameter] = guardian.source(session: session)
        }
        var redirectGate: String?
        if service == "web", tool == "web_fetch" || tool == "web_download", session == InjectionGuard.unattributed || guardian.isTainted(session) {
            let chat = caller.chat
            let gate = RedirectGates.shared.register { [weak guardian] origin, url in
                guardian?.redirect(session: session, chat: chat, tool: tool, from: origin, to: url) ?? false
            }
            extra[RedirectGates.parameter] = gate
            redirectGate = gate
        }
        defer {
            if let redirectGate {
                RedirectGates.shared.remove(redirectGate)
            }
        }
        let fitted = ToolSchemas.fit(body, tool: tool, in: spec)
        let scoped = guardian.scopedCall(session: session, service: service, tool: tool, body: fitted)
        var reply = handler.call(tool, body: ToolRouter.marked(fitted, extra))
        var effect = guardian.effect(service: service, tool: tool)
        if scoped, let checked = guardian.scopedReply(session: session, service: service, tool: tool, reply: reply) {
            reply = checked
            effect = InjectionGuard.Effect(privateData: false, outside: true)
        }
        if service == "web", tool == "web_search", reply.body["ok"] as? Bool == true, let found = (reply.body["result"] as? [String: Any])?["results"] as? [[String: Any]] {
            guardian.noteSearchResults(session, urls: found.compactMap { $0["url"] as? String })
        }
        if service == "web", tool == "web_fetch", reply.body["ok"] as? Bool == true, let result = reply.body["result"] as? [String: Any] {
            let page = (result["url"] as? String) ?? ToolArguments(body).trimmed("url")
            let listed = (result["links"] as? [Any] ?? []).compactMap { ($0 as? String) ?? (($0 as? [String: Any])?["url"] as? String) }
            let text = ToolRouter.text(result.filter { $0.key != "links" }) ?? ""
            guardian.notePageLinks(session, page: page, links: Set(listed.map(InjectionGuard.key)).union(InjectionGuard.links(in: String(text.prefix(InjectionGuard.scanLimit)))))
        }
        if InjectionGuard.persistingTools[service]?.contains(tool) == true, reply.body["ok"] as? Bool == true {
            guardian.persistFinished(session, kind: service + "/" + tool)
        }
        if effect.outside, reply.body["ok"] as? Bool == true {
            guardian.noteOutside(session, privateData: effect.privateData, text: ToolRouter.text(reply.body["result"].map(InjectionGuard.withoutData)), because: "\(service)/\(tool)")
        } else if effect.privateData, reply.body["ok"] as? Bool == true {
            guardian.notePrivate(session, because: "\(service)/\(tool)")
        }
        reply = guardian.fenced(reply, effect: effect)
        onCall?(service, tool, Date().timeIntervalSince(started), reply)
        return reply
    }

    static func marked(_ body: Data, _ extra: [String: Any]) -> Data {
        guard var object = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any] else {
            return body
        }
        let stripped = object.keys.filter { ToolRouter.hostOnlyParameters.contains($0) }
        guard !stripped.isEmpty || !extra.isEmpty else {
            return body
        }
        stripped.forEach { object.removeValue(forKey: $0) }
        extra.forEach { object[$0.key] = $0.value }
        return (try? JSONSerialization.data(withJSONObject: object)) ?? body
    }

    static func text(_ value: Any?) -> String? {
        switch value {
        case nil:
            return nil
        case let text as String:
            return text
        case let value?:
            return (try? JSONSerialization.data(withJSONObject: value, options: [.fragmentsAllowed])).map { String(decoding: $0, as: UTF8.self) }
        }
    }
}
