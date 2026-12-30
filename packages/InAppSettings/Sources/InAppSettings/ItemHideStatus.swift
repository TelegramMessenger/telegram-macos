public enum ItemHideStatus: Equatable {
    case normal, collapsed, hidden(Bool)

    public var rawValue: Int {
        switch self {
        case .normal: return 0
        case .collapsed: return 1
        case .hidden: return 2
        }
    }

    public var isHidden: Bool {
        if case .hidden = self { return true }
        return false
    }

    public init?(rawValue: Int) {
        switch rawValue {
        case 0: self = .normal
        case 1: self = .collapsed
        case 2: self = .hidden(true)
        default: return nil
        }
    }
}
