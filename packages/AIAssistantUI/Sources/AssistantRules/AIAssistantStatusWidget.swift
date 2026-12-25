import Foundation

public enum AIAssistantStatusWidget {
    public enum Stage {
        case offline, queued, settled
    }

    public enum State: String, CaseIterable {
        case offline, opening, retrying
        case queued, checking, replaying
        case answered, superseded

        public var stage: Stage {
            switch self {
            case .offline, .opening, .retrying: return .offline
            case .queued, .checking, .replaying: return .queued
            case .answered, .superseded: return .settled
            }
        }
    }

    public struct Card {
        public let state: State
        public let after: Int32?
        public var detail: String?

        public init(state: State, after: Int32?, detail: String? = nil) {
            self.state = state
            self.after = after
            self.detail = detail
        }

        public init?(data: String) {
            guard let object = (try? JSONSerialization.jsonObject(with: Data(data.utf8))) as? [String: Any], let state = (object["state"] as? String).flatMap(State.init) else { return nil }
            self.init(state: state, after: (object["after"] as? NSNumber).map { $0.int32Value }, detail: object["detail"] as? String)
        }

        public func object(title: String, kicker: String, text: String, waitingTitle: @autoclosure () -> String) -> [String: Any] {
            var object: [String: Any] = ["state": state.rawValue, "title": title, "text": text, "kicker": kicker]
            if let detail, state.stage == .queued {
                object["detail"] = detail
                if state == .queued {
                    object["title"] = waitingTitle()
                    object["text"] = detail
                }
            }
            if let after { object["after"] = Int(after) }
            return object
        }
    }

    public static func queuedDetail(_ text: String, prefix: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix(prefix) else { return nil }
        let rest = trimmed.dropFirst(prefix.count)
        guard rest.hasPrefix(":") else { return nil }
        let detail = rest.dropFirst().trimmingCharacters(in: .whitespacesAndNewlines)
        return detail.isEmpty ? nil : detail
    }
}
