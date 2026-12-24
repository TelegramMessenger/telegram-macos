import Foundation
import NewsRules
import Postbox
import TelegramCore
import TelegramContext

enum NewsEmptyAction: String {
    case retryForYou
    case refreshForYou
    case retryAdded
}

final class NewsArguments {
    let postContentCache: NewsPostContentCache
    let service: any NewsFeedService
    var expandText: (NewsPost) -> Void = { _ in }
    var undoFeedbackMorph: (NewsPost) -> Void = { _ in }
    var toggleDisplayMode: (NewsPost) -> Void = { _ in }
    let context: any AccountContextProtocol
    var recordReadActivity: () -> Void = {}
    var hideFromForYou: (NewsPost) -> Void = { _ in }
    let open: (NewsPost) -> Void
    let openPeer: (NewsPost) -> Void
    let removeFromNews: (Peer) -> Void
    let copyLink: (String) -> Void
    let toggleInterest: (Int32) -> Void
    let performEmptyAction: (NewsEmptyAction) -> Void
    let swipeAction: (NewsPost, NewsPostSwipeAction) -> Void
    let undoFeedback: (NewsPost) -> Void
    let chooseFeedback: (NewsPost, NewsPostFeedbackChoice) -> Void

    init(context: any AccountContextProtocol, service: any NewsFeedService, open: @escaping (NewsPost) -> Void, openPeer: @escaping (NewsPost) -> Void, removeFromNews: @escaping (Peer) -> Void, copyLink: @escaping (String) -> Void, toggleInterest: @escaping (Int32) -> Void, performEmptyAction: @escaping (NewsEmptyAction) -> Void, swipeAction: @escaping (NewsPost, NewsPostSwipeAction) -> Void, undoFeedback: @escaping (NewsPost) -> Void, chooseFeedback: @escaping (NewsPost, NewsPostFeedbackChoice) -> Void) {
        self.context = context
        self.service = service
        self.postContentCache = NewsPostContentCache(service: service)
        self.open = open
        self.openPeer = openPeer
        self.removeFromNews = removeFromNews
        self.copyLink = copyLink
        self.toggleInterest = toggleInterest
        self.performEmptyAction = performEmptyAction
        self.swipeAction = swipeAction
        self.undoFeedback = undoFeedback
        self.chooseFeedback = chooseFeedback
    }
}

enum NewsTab: Equatable {
    case recommended
    case added

    var index: Int { self == .recommended ? 0 : 1 }
}

struct NewsScopedPost: Equatable {
    let scope: Int
    let identity: String
}

struct NewsModeStage: Equatable {
    enum Phase: Equatable {
        case visible
        case remaining
    }

    let id: Int
    let tab: NewsTab
    let visiblePostIds: Set<String>
    let anchor: AnyHashable?
    let previousMode: NewsDisplayMode
    let previousOverrides: [Int: [String: NewsDisplayMode]]
    let displayedModes: [Int: [String: NewsDisplayMode]]
    var readyPostIds: [Int: Set<String>]
    var remainingPosts: [NewsScopedPost]
    var phase: Phase = .visible

    mutating func advance() {
        phase = .remaining
        let count = min(24, remainingPosts.count)
        for post in remainingPosts.prefix(count) {
            readyPostIds[post.scope, default: []].insert(post.identity)
        }
        remainingPosts.removeFirst(count)
    }
}

struct NewsState: Equatable {
    var tab = NewsTab.recommended
    var shown = false
    var displayMode: NewsDisplayMode = .saved
    var hasReader = false
    var forYouTranslateTo: String?
    var translating = Set<MessageId>()
    var readerMode: NewsDisplayMode = .expanded
    var rowModes: [Int: [String: NewsDisplayMode]] = [:]
    var modeStage: NewsModeStage?
    var expandedText = Set<String>()
    var searchVisible = false
    var forYou: NewsForYouFeed?
    var hiddenForYouChannels = Set<PeerId>()
    var added: NewsAddedFeed?
    var addedReadMark: EngineFeedPosition?
    var addedReposition = 0
    var interests: EngineInterestCategories?
    var pendingInterests: [Int32]?
    var interestsTouched = false
    var selectedPostId: MessageId?
    var addedJumping = false
    var reloading: NewsTab?
    var feedback = NewsPostFeedbackState()
    var postAppearTimes: [String: Double] = [:]
    var morphRestored = Set<String>()
    var panelAppearTimes: [String: Double] = [:]

    var sidebarMode: NewsDisplayMode {
        hasReader ? .compact : displayMode
    }

    var selectedInterestIds: Set<Int32> {
        return Set(pendingInterests ?? interests?.selectedIds ?? [])
    }

    func leadingPosts(_ limit: Int) -> [NewsPost] {
        let forYouPosts = (forYou?.items ?? []).lazy.compactMap(\.post).prefix(limit)
        return Array(forYouPosts) + (added?.posts.prefix(limit) ?? [])
    }
}
