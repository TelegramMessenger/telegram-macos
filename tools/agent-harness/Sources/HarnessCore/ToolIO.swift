import Foundation

public struct ToolIO: Equatable {
    public let id: String
    public let name: String
    public let input: String
    public let output: String

    static let inputLimit = 2000
    static let outputLimit = 4000

    static func clip(_ text: String, _ limit: Int) -> String {
        return text.count > limit ? String(text.prefix(limit)) + "\n…" : text
    }

    static func pretty(_ arguments: String) -> String {
        guard let data = arguments.data(using: .utf8), let object = try? JSONSerialization.jsonObject(with: data), object is [String: Any] || object is [Any], let formatted = try? JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]) else {
            return arguments
        }
        return String(decoding: formatted, as: UTF8.self)
    }

    static func text(_ content: Any?) -> String {
        if let text = content as? String {
            return text
        }
        if let parts = content as? [[String: Any]] {
            return parts.compactMap { part in
                if let text = part["text"] as? String {
                    return text
                }
                if let type = part["type"] as? String, type.contains("image") {
                    return "[image]"
                }
                return nil
            }.joined(separator: "\n")
        }
        return ""
    }

    public static func latest(_ body: Data, redact: (String) -> String = { $0 }) -> [ToolIO] {
        return latest((try? JSONSerialization.jsonObject(with: body)) as? [String: Any] ?? [:], redact: redact)
    }

    public static func latest(_ chat: [String: Any], redact: (String) -> String = { $0 }) -> [ToolIO] {
        guard let messages = chat["messages"] as? [[String: Any]], let last = messages.lastIndex(where: { $0["role"] as? String == "assistant" }) else {
            return []
        }
        let results = messages[last...].dropFirst()
        guard !results.isEmpty, results.allSatisfy({ $0["role"] as? String == "tool" }) else {
            return []
        }
        let outputs = Dictionary(results.compactMap { message -> (String, String)? in
            guard let id = message["tool_call_id"] as? String else { return nil }
            return (id, text(message["content"]))
        }, uniquingKeysWith: { first, _ in first })
        return (messages[last]["tool_calls"] as? [[String: Any]] ?? []).compactMap { call in
            guard let id = call["id"] as? String, let function = call["function"] as? [String: Any], let name = function["name"] as? String, let output = outputs[id] else {
                return nil
            }
            let input = redact(clip(pretty(function["arguments"] as? String ?? ""), inputLimit))
            return ToolIO(id: id, name: name, input: input, output: redact(clip(output.trimmingCharacters(in: .whitespacesAndNewlines), outputLimit)))
        }
    }
}

public struct ToolProgressUpdate: Equatable {
    public let text: String
    public let title: String?
    public let fraction: Double?
    public let done: Int?
    public let total: Int?

    static let textLimit = 120

    public init(text: String, title: String? = nil, fraction: Double? = nil, done: Int? = nil, total: Int? = nil) {
        let line = text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.last(where: { !$0.isEmpty }) ?? ""
        self.text = line.count > ToolProgressUpdate.textLimit ? String(line.prefix(ToolProgressUpdate.textLimit - 1)) + "…" : line
        self.title = title
        if let fraction, fraction.isFinite {
            self.fraction = min(1, max(0, fraction))
        } else if let done, let total, total > 0 {
            self.fraction = min(1, max(0, Double(done) / Double(total)))
        } else {
            self.fraction = nil
        }
        self.done = done
        self.total = total
    }

    var json: [String: Any] {
        var object: [String: Any] = ["text": text]
        if let title, !title.isEmpty {
            object["title"] = title
        }
        if let fraction {
            object["fraction"] = (fraction * 1000).rounded() / 1000
        }
        if let done {
            object["done"] = done
        }
        if let total {
            object["total"] = total
        }
        return object
    }
}

public enum ToolProgress {
    private static let lock = NSLock()
    private static var sinkValue: ((Set<String>, ToolProgressUpdate) -> Void)?

    public static var sink: ((Set<String>, ToolProgressUpdate) -> Void)? {
        get {
            lock.lock()
            defer { lock.unlock() }
            return sinkValue
        }
        set {
            lock.lock()
            sinkValue = newValue
            lock.unlock()
        }
    }

    public static func report(_ tools: Set<String>, _ update: ToolProgressUpdate) {
        guard !update.text.isEmpty || update.fraction != nil || update.title?.isEmpty == false else {
            return
        }
        sink?(tools, update)
    }

    public static func poll(_ tools: Set<String>, every interval: TimeInterval = 1, read: @escaping () -> ToolProgressUpdate?) -> () -> Void {
        let timer = DispatchSource.makeTimerSource(queue: DispatchQueue.global(qos: .utility))
        timer.schedule(deadline: .now() + interval, repeating: interval)
        timer.setEventHandler {
            if let update = read() {
                report(tools, update)
            }
        }
        timer.resume()
        return { timer.cancel() }
    }
}

struct ToolProgressThrottle {
    static let interval: TimeInterval = 0.25

    private var last: [String: (at: TimeInterval, text: String, fraction: Double?)] = [:]

    mutating func allows(_ id: String, _ update: ToolProgressUpdate, now: TimeInterval) -> Bool {
        if let previous = last[id] {
            if previous.text == update.text, previous.fraction == update.fraction {
                return false
            }
            if now - previous.at < ToolProgressThrottle.interval, update.fraction != 1 {
                return false
            }
        }
        last[id] = (now, update.text, update.fraction)
        return true
    }

    mutating func forget(keeping ids: Set<String>) {
        last = last.filter { ids.contains($0.key) }
    }
}

final class ToolIORouter {
    private struct Live {
        let route: Int
        let name: String
        let order: Int
        let sink: ([String: Any]) -> Void
        var delivered = false
    }

    static let remembered = 400

    private let lock = NSLock()
    private var live: [String: Live] = [:]
    private var order = 0
    private var nextRoute = 0
    private var delivered: [String] = []

    func route() -> Int {
        lock.lock()
        defer { lock.unlock() }
        nextRoute += 1
        return nextRoute
    }

    func track(_ progress: [String: Any], route: Int, sink: @escaping ([String: Any]) -> Void) {
        guard progress["type"] as? String == "tool", let id = progress["id"] as? String, let name = progress["tool"] as? String else {
            return
        }
        lock.lock()
        if live[id] == nil, !delivered.contains(id) {
            order += 1
            live[id] = Live(route: route, name: name, order: order, sink: sink)
        }
        lock.unlock()
    }

    func end(route: Int) {
        lock.lock()
        live = live.filter { $0.value.route != route }
        throttle.forget(keeping: Set(live.keys))
        lock.unlock()
    }

    private var throttle = ToolProgressThrottle()

    @discardableResult
    func progress(_ tools: Set<String>, _ update: ToolProgressUpdate, now: TimeInterval = Date().timeIntervalSince1970) -> Bool {
        lock.lock()
        let candidates = live.filter { entry in !entry.value.delivered && tools.contains { ToolIORouter.sameTool(entry.value.name, $0) } }
        guard Set(candidates.values.map(\.route)).count == 1, let target = candidates.max(by: { $0.value.order < $1.value.order }), throttle.allows(target.key, update, now: now) else {
            lock.unlock()
            return false
        }
        let sink = target.value.sink
        lock.unlock()
        var progress = update.json
        progress["type"] = "tool_progress"
        progress["id"] = target.key
        sink(progress)
        return true
    }

    static func sameTool(_ lhs: String, _ rhs: String) -> Bool {
        if lhs == rhs {
            return true
        }
        let left = lhs.split(separator: "_").last.map(String.init) ?? lhs
        let right = rhs.split(separator: "_").last.map(String.init) ?? rhs
        return (lhs.hasSuffix(rhs) || rhs.hasSuffix(lhs)) && left == right
    }

    @discardableResult
    func deliver(_ items: [ToolIO]) -> Int {
        var sends: [(([String: Any]) -> Void, [String: Any])] = []
        lock.lock()
        for item in items {
            var target: String?
            if let entry = live[item.id], !entry.delivered {
                target = item.id
            } else {
                let candidates = live.filter { !$0.value.delivered && ToolIORouter.sameTool($0.value.name, item.name) }
                let routes = Set(candidates.values.map(\.route))
                if routes.count == 1 {
                    target = candidates.min { $0.value.order < $1.value.order }?.key
                }
            }
            guard let target, var entry = live[target] else { continue }
            entry.delivered = true
            live[target] = entry
            delivered.append(target)
            if delivered.count > ToolIORouter.remembered {
                delivered.removeFirst(delivered.count - ToolIORouter.remembered)
            }
            sends.append((entry.sink, ["type": "tool_io", "id": target, "input": item.input, "output": item.output]))
        }
        lock.unlock()
        for (sink, progress) in sends {
            sink(progress)
        }
        return sends.count
    }
}
