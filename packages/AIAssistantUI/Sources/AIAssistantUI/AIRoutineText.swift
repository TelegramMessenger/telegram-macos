import LocalAgent

extension LocalAgentRoutine {
    var key: String {
        switch self {
        case let .automation(automation):
            return "a\(automation.id)"
        case let .hook(hook):
            return "h\(hook.id)"
        }
    }

    var isHook: Bool {
        if case .hook = self {
            return true
        }
        return false
    }
}
