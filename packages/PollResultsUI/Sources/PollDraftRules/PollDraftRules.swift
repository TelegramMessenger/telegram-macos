import Foundation

public enum PollDraftOptionRules {
    public static func optionIdentifier(forPreparedText text: String, index: Int) -> Data? {
        text.isEmpty ? nil : Data(String(index).utf8)
    }
}

public enum NewPollMode: Equatable {
    case normal(anonymous: Bool)
    case quiz(anonymous: Bool)
    case multiple(anonymous: Bool)

    public init(editorMode: String?, anonymous: Bool) {
        switch editorMode {
        case "quiz": self = .quiz(anonymous: anonymous)
        case "multiple": self = .multiple(anonymous: anonymous)
        default: self = .normal(anonymous: anonymous)
        }
    }

    public var isAnonymous: Bool {
        switch self {
        case let .normal(anonymous), let .quiz(anonymous), let .multiple(anonymous):
            return anonymous
        }
    }

    public var isQuiz: Bool {
        if case .quiz = self { return true }
        return false
    }

    public func allowsAddingOptions(requested: Bool) -> Bool {
        requested && !isAnonymous
    }
}
