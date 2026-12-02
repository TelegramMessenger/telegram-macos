import Foundation

public struct StudioModelRequest {
    public enum Kind: Equatable {
        case prompt
        case repair(attempt: Int)
    }

    public let kind: Kind
    public let text: String
    public let prompt: String
    public let projectID: String?
    public let path: String?
    public let problems: [String]
    public let history: [(role: String, text: String)]
}

public protocol StudioModelSink: AnyObject {
    func modelDelta(_ text: String)
    func modelPlan(_ steps: [String])
    func modelStatus(_ text: String)
    func modelCall(_ name: String, _ arguments: [String: Any], reply: @escaping ([String: Any]) -> Void)
    func modelFinished(_ result: Result<String, Error>)
}

public protocol StudioModelTurn: AnyObject {
    func cancel()
}

public protocol StudioModel: AnyObject {
    var label: String { get }
    func start(_ request: StudioModelRequest, sink: StudioModelSink) -> StudioModelTurn
}

public struct StudioScriptContext {
    public let request: StudioModelRequest
    public let projectID: String?
    public let lastReply: [String: Any]
    public let replies: [(name: String, reply: [String: Any])]
}

public final class StudioScriptedModel: StudioModel {
    public enum Step {
        case plan([String])
        case say(String)
        case status(String)
        case call(String, [String: Any])
        case write(String, (String) -> String)
        case dynamic((StudioScriptContext) -> [Step])
        case pause(TimeInterval)
        case fail(String)
    }

    public let label: String
    public var tick: TimeInterval
    public var charactersPerTick = 8
    public private(set) var requests: [StudioModelRequest] = []
    private var turns: [[Step]]

    public init(turns: [[Step]], label: String = "Scripted model (offline)", tick: TimeInterval = 0.01) {
        self.turns = turns
        self.label = label
        self.tick = tick
    }

    public var remainingTurns: Int { turns.count }

    public func append(_ turn: [Step]) {
        turns.append(turn)
    }

    public func start(_ request: StudioModelRequest, sink: StudioModelSink) -> StudioModelTurn {
        requests.append(request)
        let steps = turns.isEmpty ? [Step.say("I have nothing more scripted for this request.")] : turns.removeFirst()
        let turn = ScriptedTurn(model: self, request: request, steps: steps, sink: sink)
        turn.advance()
        return turn
    }

    final class ScriptedTurn: StudioModelTurn {
        weak var model: StudioScriptedModel?
        weak var sink: StudioModelSink?
        let request: StudioModelRequest
        var steps: [Step]
        var projectID: String?
        var replies: [(name: String, reply: [String: Any])] = []
        var spoken = ""
        var cancelled = false

        init(model: StudioScriptedModel, request: StudioModelRequest, steps: [Step], sink: StudioModelSink) {
            self.model = model
            self.request = request
            self.steps = steps
            self.sink = sink
            projectID = request.projectID
        }

        func cancel() {
            cancelled = true
            steps.removeAll()
        }

        var context: StudioScriptContext {
            StudioScriptContext(request: request, projectID: projectID, lastReply: replies.last?.reply ?? [:], replies: replies)
        }

        func later(_ delay: TimeInterval? = nil, _ body: @escaping () -> Void) {
            let wait = delay ?? model?.tick ?? 0
            DispatchQueue.main.asyncAfter(deadline: .now() + wait) { [weak self] in
                guard let self, !self.cancelled else { return }
                body()
            }
        }

        func advance() {
            guard !cancelled, let sink else { return }
            guard !steps.isEmpty else {
                later { [weak self] in
                    guard let self else { return }
                    self.cancelled = true
                    self.sink?.modelFinished(.success(self.spoken))
                }
                return
            }
            let step = steps.removeFirst()
            switch step {
            case let .plan(items):
                sink.modelPlan(items)
                later { [weak self] in self?.advance() }
            case let .status(text):
                sink.modelStatus(text)
                later { [weak self] in self?.advance() }
            case let .say(text):
                speak(Array(text))
            case let .pause(seconds):
                later(seconds) { [weak self] in self?.advance() }
            case let .fail(message):
                cancelled = true
                sink.modelFinished(.failure(StudioError(message, kind: "model")))
            case let .dynamic(make):
                steps.insert(contentsOf: make(context), at: 0)
                advance()
            case let .call(name, arguments):
                invoke(name, arguments)
            case let .write(path, transform):
                guard let id = projectID else {
                    steps.insert(.say("I can't write \(path) before a project exists."), at: 0)
                    advance()
                    return
                }
                sink.modelCall("addon_read", ["id": id, "path": path]) { [weak self] reply in
                    guard let self, !self.cancelled else { return }
                    let current = ((reply["files"] as? [String: Any])?[path] as? String) ?? ""
                    self.replies.append(("addon_read", reply))
                    self.invoke("addon_write", ["id": id, "files": [path: transform(current)]])
                }
            }
        }

        func invoke(_ name: String, _ arguments: [String: Any]) {
            sink?.modelCall(name, arguments) { [weak self] reply in
                guard let self, !self.cancelled else { return }
                if name == "addon_new", let id = reply["id"] as? String, reply["ok"] as? Bool == true { self.projectID = id }
                self.replies.append((name, reply))
                self.later { [weak self] in self?.advance() }
            }
        }

        func speak(_ characters: [Character]) {
            guard !cancelled else { return }
            guard !characters.isEmpty else {
                later { [weak self] in self?.advance() }
                return
            }
            let size = max(1, model?.charactersPerTick ?? 8)
            let chunk = String(characters.prefix(size))
            spoken += chunk
            sink?.modelDelta(chunk)
            let rest = Array(characters.dropFirst(size))
            later { [weak self] in self?.speak(rest) }
        }
    }
}

extension StudioScriptedModel {
    public convenience init(json data: Data, label: String = "Scripted model (offline)") throws {
        guard let object = StudioJSON.object(data), let turns = object["turns"] as? [[[String: Any]]] else {
            throw StudioError("a script is {\"turns\": [[{\"plan\": [...]}, {\"say\": \"…\"}, {\"call\": \"addon_new\", \"args\": {…}}, {\"write\": \"documents/main.loom\", \"text\": \"…\"}]]}")
        }
        try self.init(turns: turns.map { try $0.map(Self.step) }, label: label)
    }

    static func step(_ item: [String: Any]) throws -> Step {
        if let plan = item["plan"] as? [String] { return .plan(plan) }
        if let text = item["say"] as? String { return .say(text) }
        if let text = item["status"] as? String { return .status(text) }
        if let seconds = (item["pause"] as? NSNumber)?.doubleValue { return .pause(seconds) }
        if let message = item["fail"] as? String { return .fail(message) }
        if let name = item["call"] as? String { return .call(name, item["args"] as? [String: Any] ?? [:]) }
        if let path = item["write"] as? String {
            if let text = item["text"] as? String { return .write(path) { _ in text } }
            if let pairs = item["replace"] as? [String], pairs.count % 2 == 0 {
                return .write(path) { current in
                    var out = current
                    for index in stride(from: 0, to: pairs.count, by: 2) { out = out.replacingOccurrences(of: pairs[index], with: pairs[index + 1]) }
                    return out
                }
            }
            if let line = item["insertAfter"] as? String, let text = item["insert"] as? String {
                return .write(path) { current in
                    guard let range = current.range(of: line) else { return current + text }
                    let end = current[range.upperBound...].firstIndex(of: "\n").map { current.index(after: $0) } ?? current.endIndex
                    return String(current[..<end]) + text + String(current[end...])
                }
            }
        }
        throw StudioError("unknown script step \(item.keys.sorted().joined(separator: ", "))")
    }
}

public final class StudioHostedModel: StudioModel {
    public typealias Complete = (String, @escaping () -> Bool) -> Result<String, Error>

    public let label: String
    private let complete: Complete
    private let queue = DispatchQueue(label: "AssistantStudio.HostedModel", qos: .userInitiated)

    static let tools: Set<String> = ["addon_capabilities", "addon_new", "addon_read", "addon_write", "addon_check", "addon_test"]

    public init(label: String = "AI Assistant", complete: @escaping Complete) {
        self.label = label
        self.complete = complete
    }

    public func start(_ request: StudioModelRequest, sink: StudioModelSink) -> StudioModelTurn {
        let turn = HostedTurn()
        let history = request.history.dropLast().suffix(4).map { ["role": $0.role, "text": String($0.text.prefix(500))] }
        let context = (try? JSONSerialization.data(withJSONObject: history)) ?? Data()
        let prompt = request.prompt + "\n\nRecent conversation (data): " + String(decoding: context, as: UTF8.self)
        step(prompt, projectID: request.projectID, feedback: "", remaining: 24, turn: turn, sink: sink)
        return turn
    }

    private func step(_ prompt: String, projectID: String?, feedback: String, remaining: Int, turn: HostedTurn, sink: StudioModelSink) {
        guard !turn.cancelled else { return }
        guard remaining > 0 else {
            sink.modelFinished(.failure(StudioError.budget("The model reached the tool step limit")))
            return
        }
        queue.async { [weak self, weak sink] in
            guard let self, !turn.cancelled else { return }
            let input = prompt + "\n\nCurrent project: " + (projectID ?? "none") + feedback
            let result = self.complete(input) { !turn.cancelled }
            DispatchQueue.main.async {
                guard !turn.cancelled, let sink else { return }
                do {
                    let text = try result.get()
                    guard text.utf8.count <= 384 * 1024,
                          let response = StudioJSON.object(Data(text.utf8)) else {
                        throw StudioError("Expected a developer assistant response", kind: "model")
                    }
                    if let plan = response["plan"] as? [String], !plan.isEmpty {
                        sink.modelPlan(plan.prefix(8).map { String($0.prefix(200)) })
                    }
                    guard let call = response["call"] as? String else {
                        guard let answer = response["answer"] as? String else {
                            throw StudioError("Expected a tool call or an answer", kind: "model")
                        }
                        sink.modelFinished(.success(answer))
                        return
                    }
                    guard Self.tools.contains(call), let arguments = response["arguments"] as? [String: Any] else {
                        throw StudioError.denied("The model requested a tool outside the developer window")
                    }
                    sink.modelCall(call, arguments) { [weak self, weak sink] reply in
                        guard let sink, !turn.cancelled else { return }
                        let id = call == "addon_new" ? (reply["id"] as? String ?? projectID) : projectID
                        let data = (try? JSONSerialization.data(withJSONObject: reply, options: [.sortedKeys])) ?? Data()
                        let feedback = data.count <= 96 * 1024
                            ? "\n\nPrevious tool result for \(call) (data): " + String(decoding: data, as: UTF8.self)
                            : "\n\nThe previous tool result exceeded the response budget. Read an individual file if needed."
                        self?.step(prompt, projectID: id, feedback: feedback, remaining: remaining - 1, turn: turn, sink: sink)
                    }
                } catch {
                    sink.modelFinished(.failure(error))
                }
            }
        }
    }

    final class HostedTurn: StudioModelTurn {
        private let lock = NSLock()
        private var stopped = false

        var cancelled: Bool {
            lock.lock()
            defer { lock.unlock() }
            return stopped
        }

        func cancel() {
            lock.lock()
            stopped = true
            lock.unlock()
        }
    }
}
