import Foundation
import TelegramCore
import Localization

public extension TelegramMediaPoll {
    var title: String {
        if isClosed {
            return L.chat.pollTypeClosed
        } else {
            switch self.kind {
            case .quiz:
                switch self.publicity {
                case .anonymous:
                    return L.chat.pollTypeAnonymousQuiz
                case .public:
                    return L.chat.pollTypeQuiz
                }
            case .poll:
                switch self.publicity {
                case .anonymous:
                    return L.chat.pollTypeAnonymous
                case .public:
                    return L.chat.pollTypePublic
                }
            }
        }
    }

    var isMultiple: Bool {
        switch kind {
        case let .poll(multipleAnswers):
            return multipleAnswers
        case let .quiz(multipleAnswers):
            return multipleAnswers
        }
    }

    var isQuiz: Bool {
        switch kind {
        case .poll:
            return false
        case .quiz:
            return true
        }
    }
}
