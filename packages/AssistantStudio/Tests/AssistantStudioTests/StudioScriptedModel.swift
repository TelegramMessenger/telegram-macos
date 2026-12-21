@_spi(StudioLab) import AssistantStudio
import Foundation
@_spi(LoomPluginTools) import LoomPlugins

enum StudioLabEnvironment {
    static func installFixtureMetadata() {
        LoomPluginMetadata.installDeveloperFixtureParser { data in
            guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw LoomPluginError.invalid("Expected a fixture manifest") }
            return object
        }
    }
}

struct StudioScriptContext {
    let request: StudioModelRequest
}

final class StudioScriptedModel: StudioModel {
    enum Step {
        case plan([String])
        case say(String)
        case call(String, [String: Any])
        case write(String, (String) -> String)
        case dynamic((StudioScriptContext) -> [Step])
        case pause(TimeInterval)
    }

    let label: String
    var tick: TimeInterval
    var charactersPerTick = 8
    private(set) var requests: [StudioModelRequest] = []
    private var turns: [[Step]]

    init(turns: [[Step]], label: String = "Scripted model (offline)", tick: TimeInterval = 0.01) {
        self.turns = turns
        self.label = label
        self.tick = tick
    }

    func append(_ turn: [Step]) { turns.append(turn) }

    func start(_ request: StudioModelRequest, sink: StudioModelSink) -> StudioModelTurn {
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

        func later(_ delay: TimeInterval? = nil, _ body: @escaping () -> Void) {
            DispatchQueue.main.asyncAfter(deadline: .now() + (delay ?? model?.tick ?? 0)) { [weak self] in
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
            switch steps.removeFirst() {
            case let .plan(items):
                sink.modelPlan(items)
                later { [weak self] in self?.advance() }
            case let .say(text):
                spoken += text
                later { [weak self] in self?.advance() }
            case let .pause(seconds):
                later(seconds) { [weak self] in self?.advance() }
            case let .dynamic(make):
                steps.insert(contentsOf: make(StudioScriptContext(request: request)), at: 0)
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
                    self.invoke("addon_write", ["id": id, "files": [path: transform(current)]])
                }
            }
        }

        func invoke(_ name: String, _ arguments: [String: Any]) {
            sink?.modelCall(name, arguments) { [weak self] reply in
                guard let self, !self.cancelled else { return }
                if name == "addon_new", let id = reply["id"] as? String, reply["ok"] as? Bool == true { self.projectID = id }
                self.later { [weak self] in self?.advance() }
            }
        }
    }
}
