import LocalAgent
import LoomCore

extension LocalAgentError {
    var loomValue: Value {
        switch self {
        case .unavailable:
            return .record(["kind": .string("unavailable")])
        case .stopped:
            return .record(["kind": .string("stopped")])
        case let .transport(message):
            return .record(["kind": .string("transport"), "message": .string(message)])
        case let .agent(message):
            return .record(["kind": .string("agent"), "message": .string(message)])
        }
    }
}
