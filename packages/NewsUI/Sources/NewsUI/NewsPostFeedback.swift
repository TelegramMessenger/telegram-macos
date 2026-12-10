import Foundation
import Postbox

enum NewsPostFeedbackChoice: Equatable {
    case hideChannel
    case fewerLikeThis

    var hidesChannel: Bool {
        switch self {
        case .hideChannel:
            return true
        case .fewerLikeThis:
            return false
        }
    }
}

enum NewsPostFeedbackPhase: Equatable {
    case asking
    case done(NewsPostFeedbackChoice)
}

enum NewsPostFeedbackRow: Equatable {
    case post(fading: Bool)
    case panel(NewsPostFeedbackPhase, fading: Bool)
    case hidden
}

struct NewsPostFeedbackState: Equatable {
    private(set) var panels: [String: NewsPostFeedbackPhase] = [:]
    private(set) var hiddenPosts = Set<String>()
    private(set) var hiddenChannels = Set<PeerId>()
    private(set) var lingering = Set<String>()
    private(set) var restoredPosts = Set<String>()
    private(set) var fadingPosts = Set<String>()
    private(set) var fadingPanels = Set<String>()
    private(set) var likedPosts = NewsLikedPostsStore.load()

    mutating func like(_ post: String) -> Bool {
        guard likedPosts.insert(post).inserted else { return false }
        NewsLikedPostsStore.save(likedPosts)
        return true
    }

    mutating func unlike(_ post: String) -> Bool {
        guard likedPosts.remove(post) != nil else { return false }
        NewsLikedPostsStore.save(likedPosts)
        return true
    }

    func row(post: String, channel: PeerId) -> NewsPostFeedbackRow {
        if let phase = panels[post] {
            return .panel(phase, fading: fadingPanels.contains(post))
        }
        if !lingering.contains(post) && (hiddenPosts.contains(post) || (hiddenChannels.contains(channel) && !restoredPosts.contains(post))) {
            return .hidden
        }
        return .post(fading: fadingPosts.contains(post))
    }

    func isLeaving(_ post: String) -> Bool {
        return lingering.contains(post) || fadingPosts.contains(post)
    }

    mutating func beginNotInterested(_ post: String) -> Bool {
        guard panels[post] == nil, !fadingPosts.contains(post), !lingering.contains(post) else {
            return false
        }
        fadingPosts.insert(post)
        return true
    }

    mutating func showPanel(_ post: String) -> Bool {
        guard panels[post] == nil, fadingPosts.contains(post) else {
            return false
        }
        fadingPosts.remove(post)
        panels[post] = .asking
        return true
    }

    mutating func beginUndo(_ post: String) -> Bool {
        guard panels[post] == .asking, !fadingPanels.contains(post) else {
            return false
        }
        fadingPanels.insert(post)
        return true
    }

    mutating func finishUndo(_ post: String, channel: PeerId) -> Bool {
        guard panels[post] == .asking, fadingPanels.contains(post) else {
            return false
        }
        panels[post] = nil
        fadingPanels.remove(post)
        if hiddenChannels.contains(channel) {
            restoredPosts.insert(post)
        }
        return true
    }

    mutating func choose(_ post: String, channel: PeerId, choice: NewsPostFeedbackChoice, others: [String]) -> Bool {
        guard panels[post] == .asking, !fadingPanels.contains(post) else {
            return false
        }
        panels[post] = .done(choice)
        hiddenPosts.insert(post)
        restoredPosts.remove(post)
        if choice.hidesChannel {
            hiddenChannels.insert(channel)
            lingering.formUnion(others)
        }
        return true
    }

    mutating func beginLingeringFade(_ post: String) -> Bool {
        guard lingering.contains(post), !fadingPosts.contains(post) else {
            return false
        }
        fadingPosts.insert(post)
        return true
    }

    mutating func finishLingeringFade(_ post: String) -> Bool {
        guard lingering.contains(post), fadingPosts.contains(post) else {
            return false
        }
        lingering.remove(post)
        fadingPosts.remove(post)
        return true
    }

    mutating func beginPanelLeave(_ post: String) -> Bool {
        guard case .done? = panels[post], !fadingPanels.contains(post) else {
            return false
        }
        fadingPanels.insert(post)
        return true
    }

    mutating func finishPanelLeave(_ post: String) -> Bool {
        guard case .done? = panels[post], fadingPanels.contains(post) else {
            return false
        }
        panels[post] = nil
        fadingPanels.remove(post)
        return true
    }

    func others(of post: String, channel: PeerId, in posts: [(post: String, channel: PeerId)], visible: Set<String>) -> [String] {
        return posts.compactMap { item in
            guard item.post != post, item.channel == channel, visible.contains(item.post), case .post(fading: false) = row(post: item.post, channel: item.channel) else {
                return nil
            }
            return item.post
        }
    }
}

enum NewsFeedbackTiming {
    static let fadeOut: Double = 0.16
    static let appearDelay: Double = 0.08
    static let appearWindow: Double = 0.3

    static func othersFadeDelay(index: Int) -> Double {
        return 0.45 + Double(index) * 0.12
    }

    static func panelLeaveDelay(othersCount: Int) -> Double {
        return max(1.7, 0.45 + Double(othersCount) * 0.12 + 0.6)
    }

    static func pruned(_ times: [String: Double], now: Double) -> [String: Double] {
        return times.filter { now - $0.value < appearWindow }
    }
}

enum NewsLikedPostsStore {
    private static let key = "NewsLikedPosts"
    private static let limit = 500

    static func load() -> Set<String> {
        Set(UserDefaults.standard.stringArray(forKey: key) ?? [])
    }

    static func save(_ posts: Set<String>) {
        UserDefaults.standard.set(Array(posts.sorted().suffix(limit)), forKey: key)
    }
}

enum NewsPostVote: Equatable {
    case like
    case dislike
}

struct NewsPostVoteRequest: Equatable {
    let messageId: MessageId
    let vote: NewsPostVote
}

struct NewsPostVoteQueue {
    private var pending: [NewsPostVoteRequest] = []
    private var isSending = false

    mutating func cast(_ vote: NewsPostVote, messageId: MessageId) -> NewsPostVoteRequest? {
        pending.append(NewsPostVoteRequest(messageId: messageId, vote: vote))
        if isSending {
            return nil
        }
        return takeNext()
    }

    mutating func finished() -> NewsPostVoteRequest? {
        isSending = false
        return takeNext()
    }

    private mutating func takeNext() -> NewsPostVoteRequest? {
        guard !pending.isEmpty else {
            return nil
        }
        isSending = true
        return pending.removeFirst()
    }
}
