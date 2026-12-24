import Foundation

public struct StudioModelRequest {
    public enum Kind: Equatable {
        case prompt
        case repair(attempt: Int)
    }

    public let prompt: String
    public let projectID: String?
    public let history: [(role: String, text: String)]

    package init(prompt: String, projectID: String?, history: [(role: String, text: String)]) {
        self.prompt = prompt
        self.projectID = projectID
        self.history = history
    }
}

public protocol StudioModelSink: AnyObject {
    func modelPlan(_ steps: [String])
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

public final class StudioHostedModel: StudioModel {
    public typealias Complete = (String, @escaping () -> Bool) -> Result<String, Error>

    public let label: String
    private let complete: Complete
    private let queue = DispatchQueue(label: "AssistantStudio.HostedModel", qos: .userInitiated)

    package static let tools: Set<String> = ["addon_capabilities", "addon_new", "addon_read", "addon_write", "addon_check", "addon_test"]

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
