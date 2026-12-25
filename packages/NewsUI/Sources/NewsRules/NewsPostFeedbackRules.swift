import Foundation
import PlatformServices

package enum NewsPostFeedbackChoice: String {
    case hideChannel
    case fewerLikeThis

    package var hidesChannel: Bool {
        self == .hideChannel
    }
}

package enum NewsPostFeedbackPhase: Equatable {
    case asking
    case done(NewsPostFeedbackChoice)

    package var choice: NewsPostFeedbackChoice? {
        guard case let .done(choice) = self else { return nil }
        return choice
    }
}

package enum NewsFeedbackTiming {
    package static let appearDelay: Double = 0.08
    package static let appearWindow: Double = 0.3

    package static func pruned(_ times: [String: Double], now: Double) -> [String: Double] {
        return times.filter { now - $0.value < appearWindow }
    }
}

package enum NewsLikedPostsStore {
    private static let key = "NewsLikedPosts"
    private static let limit = 500

    package static func load() -> Set<String> {
        Set(UserDefaults.settings.stringArray(forKey: key) ?? [])
    }

    package static func save(_ posts: Set<String>) {
        UserDefaults.settings.set(Array(posts.sorted().suffix(limit)), forKey: key)
    }
}

package enum NewsPostVote: Equatable {
    case like
    case dislike
}

package struct NewsPostVoteRequest<ID: Equatable>: Equatable {
    package let messageId: ID
    package let vote: NewsPostVote
}

package struct NewsPostVoteQueue<ID: Equatable> {
    private var pending: [NewsPostVoteRequest<ID>] = []
    private var isSending = false

    package init() {}

    package mutating func cast(_ vote: NewsPostVote, messageId: ID) -> NewsPostVoteRequest<ID>? {
        pending.append(NewsPostVoteRequest(messageId: messageId, vote: vote))
        if isSending {
            return nil
        }
        return takeNext()
    }

    package mutating func finished() -> NewsPostVoteRequest<ID>? {
        isSending = false
        return takeNext()
    }

    private mutating func takeNext() -> NewsPostVoteRequest<ID>? {
        guard !pending.isEmpty else {
            return nil
        }
        isSending = true
        return pending.removeFirst()
    }
}
