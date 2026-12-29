import Foundation
import FoundationUtils
import HiddenChats
import NewsRules
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramUtils

struct NewsPost: Equatable {
    let identity: String
    let position: EngineFeedPosition
    let messageId: EngineMessage.Id
    let message: EngineMessage
    let mediaMessage: EngineMessage?
    let media: EngineMedia?
    let peer: EnginePeer
    var albumMessages: [EngineMessage] = []
    var coveredMedia = Set<EngineMessage.Id>()
    var recommendations: [EngineFeedRecommendation] = []
    var surface: EngineFeedSurface = .feed

    func recommendation(for messageId: EngineMessage.Id) -> EngineFeedRecommendation? {
        return recommendations.first(where: { $0.messageId == messageId })
    }

    func attribution(for messageId: EngineMessage.Id) -> EngineFeedAttribution? {
        return recommendation(for: messageId).map { EngineFeedAttribution(recommendation: $0, role: .preview) }
    }

    func report(_ action: EngineFeedAction, context: any AccountContextProtocol, messageId: EngineMessage.Id? = nil, durationMs: Int32? = nil, eventTime: Int32 = Int32(clamping: Int64(Date().timeIntervalSince1970))) {
        let id = messageId ?? self.messageId
        context.engine.feed.reportEvent(peerId: id.peerId, messageId: id.id, action: action, surface: surface, attribution: attribution(for: id), durationMs: durationMs, eventTime: eventTime)
    }
    var displayMode: NewsDisplayMode = .compact
    var isTextExpanded = false
    var translateTo: String?
    var translating = false
    var animatesPresentation = true
    var presentationScope = 0
    var locksDisplayMode = false
    var searchQuery: String?

    var isReaderPresentation: Bool {
        locksDisplayMode && displayMode == .expanded
    }

    var channelTitle: String { peer._asPeer().displayTitle }
    var isCopyProtected: Bool { message._asMessage().isCopyProtected() }

    var galleryItems: [(EngineMessage, EngineMedia)] {
        (albumMessages.isEmpty ? [message] : albumMessages).flatMap { message -> [(EngineMessage, EngineMedia)] in
            guard !message.containsSecretMedia, message._asMessage().paidContent == nil, !coveredMedia.contains(message.id) else { return [] }
            return message.media.compactMap { media in
                if let image = media as? TelegramMediaImage, !image.representations.isEmpty { return (message, .image(image)) }
                if let file = media as? TelegramMediaFile, file.isVideo, !file.isInstantVideo, !file.isAnimated, !file.isSticker { return (message, .file(file)) }
                return nil
            }
        }
    }

    var timestamp: Int32 {
        return position.date
    }

    func changeRow(feedback: Bool) -> NewsChangeRow {
        if let key = message.groupingKey ?? albumMessages.first?.groupingKey {
            return .album(peer: peer.id.toInt64(), key: key, feedback: feedback)
        }
        return .post(peer: peer.id.toInt64(), namespace: messageId.namespace, id: messageId.id, feedback: feedback)
    }

    var isInNews: Bool {
        guard case let .channel(channel) = peer else { return false }
        return channel.flags.contains(.isInNews)
    }

    var isJoined: Bool {
        guard case let .channel(channel) = peer else { return false }
        return channel.participationStatus == .member
    }

    static func ==(lhs: NewsPost, rhs: NewsPost) -> Bool {
        guard lhs.displayMode == rhs.displayMode, lhs.locksDisplayMode == rhs.locksDisplayMode, lhs.isTextExpanded == rhs.isTextExpanded,
              lhs.translateTo == rhs.translateTo, lhs.translating == rhs.translating, lhs.recommendations == rhs.recommendations, lhs.surface == rhs.surface, lhs.searchQuery == rhs.searchQuery,
              lhs.albumMessages.elementsEqual(rhs.albumMessages, by: isSameVersion), lhs.coveredMedia == rhs.coveredMedia,
              lhs.identity == rhs.identity, lhs.position == rhs.position, lhs.messageId == rhs.messageId,
              isSameVersion(lhs.message, rhs.message), isSameVersion(lhs.mediaMessage, rhs.mediaMessage) else { return false }
        return lhs.media == rhs.media && lhs.peer == rhs.peer
    }

    private static func isSameVersion(_ lhs: EngineMessage?, _ rhs: EngineMessage?) -> Bool {
        lhs?.id == rhs?.id && lhs?.stableVersion == rhs?.stableVersion
    }
}

enum NewsFeedItem: Equatable {
    case post(NewsPost)
    case interests

    var post: NewsPost? {
        if case let .post(post) = self { return post }
        return nil
    }
}

struct NewsForYouFeed: Equatable {
    var state: ForYouFeedContext.State
    var readingHead: Bool
    var items: [NewsFeedItem]

    var hasPosts: Bool {
        return items.contains { $0.post != nil }
    }
}

func newsForYouLoadsAfterRefresh(wasRefreshing: Bool, isRefreshing: Bool, isLoadingMore: Bool, hasPosts: Bool, hasError: Bool, isExhausted: Bool) -> Bool {
    return wasRefreshing && !isRefreshing && !isLoadingMore && !hasPosts && !hasError && !isExhausted
}

struct NewsAddedFeed: Equatable {
    var state: AddedFeedContext.State
    var posts: [NewsPost]
    var isResolved: Bool
}

func newsPreviewMedia(_ message: EngineMessage) -> EngineMedia? {
    if message.containsSecretMedia {
        return nil
    }
    for media in message.media {
        if let image = media as? TelegramMediaImage, largestImageRepresentation(image.representations) != nil {
            return .image(image)
        }
        if let file = media as? TelegramMediaFile, file.isVideo, !file.isSticker, !file.isAnimatedSticker, !file.isVideoSticker, file.dimensions != nil {
            return .file(file)
        }
    }
    return nil
}

private func newsPreview(_ messages: [EngineMessage], covered: Set<EngineMessage.Id>) -> (message: EngineMessage, media: EngineMedia)? {
    for message in messages where !covered.contains(message.id) {
        if let media = newsPreviewMedia(message) { return (message, media) }
    }
    return nil
}

private func newsPost(entry: EngineFeedEntry, resolved: NewsResolvedMessages) -> NewsPost? {
    let items = entry.messageIds.compactMap { resolved.messages[$0] }
    guard let first = items.first, let peer = resolved.peers[entry.peerId, default: nil] ?? first.peers[first.id.peerId].map(EnginePeer.init) ?? first.author else {
        return nil
    }
    if items.contains(where: { $0.media.contains(where: { $0 is TelegramMediaAction }) }) {
        return nil
    }
    let textMessage = items.first(where: { !$0.text.isEmpty }) ?? first
    let preview = newsPreview(items, covered: resolved.coveredMedia)
    return NewsPost(identity: newsPostIdentity(entry), position: entry.position, messageId: first.id, message: textMessage, mediaMessage: preview?.message, media: preview?.media, peer: peer, albumMessages: items, coveredMedia: resolved.coveredMedia.intersection(entry.messageIds), recommendations: entry.recommendations ?? [])
}

func newsPosts(_ entries: [EngineFeedEntry], resolved: NewsResolvedMessages) -> [NewsPost] {
    var identities = Set<String>()
    return entries.compactMap { entry in
        guard let post = newsPost(entry: entry, resolved: resolved), identities.insert(post.identity).inserted else { return nil }
        return post
    }
}

private func newsResolvedMessages(context: any AccountContextProtocol, ids: Signal<[EngineMessage.Id], NoError>) -> Signal<NewsResolvedMessages, NoError> {
    return ids
    |> distinctUntilChanged
    |> mapToSignal { newsFeedMessages(context: context, ids: $0) }
}

private func newsForYouMessageIds(_ items: [EngineForYouItem]) -> [[EngineMessage.Id]] {
    items.compactMap { item in
        guard case let .post(entry) = item else { return nil }
        return entry.messageIds
    }
}

func newsForYouFeed(context: any AccountContextProtocol, feed: ForYouFeedContext, firstRead: Bool) -> Signal<NewsForYouFeed, NoError> {
    let state = feed.state
    let initial = Atomic(value: firstRead)
    let messages = state |> map { newsForYouMessageIds($0.items) } |> distinctUntilChanged
    |> mapToSignal { groups -> Signal<([[EngineMessage.Id]], NewsResolvedMessages), NoError> in
        let whole = newsFeedMessages(context: context, ids: groups.flatMap { $0 })
        guard !groups.isEmpty, initial.swap(false), groups.count > 20 else { return whole |> map { (groups, $0) } }
        let head = newsFeedMessages(context: context, ids: groups.prefix(20).flatMap { $0 }) |> take(1)
        return head |> then(whole) |> map { (groups, $0) }
    }
    return combineLatest(state, messages)
    |> filter { state, loaded in newsForYouMessageIds(state.items) == loaded.0 }
    |> deliverOn(prepareQueue)
    |> map { state, loaded -> NewsForYouFeed in
        let (groups, resolved) = loaded
        var items: [NewsFeedItem] = []
        var identities = Set<String>()
        var hasInterests = false
        for item in state.items {
            switch item {
            case let .post(entry):
                if let post = newsPost(entry: entry, resolved: resolved), identities.insert(post.identity).inserted {
                    items.append(.post(post))
                }
            case .interests:
                if !hasInterests {
                    hasInterests = true
                    items.append(.interests)
                }
            }
        }
        if !hasInterests {
            items.insert(.interests, at: 0)
        }
        return NewsForYouFeed(state: state, readingHead: resolved.ids.count < groups.joined().count, items: items)
    }
}

func newsAddedFeed(context: any AccountContextProtocol, feed: AddedFeedContext) -> Signal<NewsAddedFeed, NoError> {
    let state = combineLatest(feed.state, HiddenChatsContext.context(for: context.account).visibility) |> map { state, visibility in
        var state = state
        state.entries = state.entries.filter { visibility.isVisible($0.peerId) }
        return state
    }
    let ids = state
    |> map { state -> [EngineMessage.Id] in
        return state.entries.flatMap { $0.messageIds }
    }
    return combineLatest(state, newsResolvedMessages(context: context, ids: ids))
    |> deliverOn(prepareQueue)
    |> map { state, resolved -> NewsAddedFeed in
        let posts = newsPosts(state.entries, resolved: resolved)
        let isResolved = state.entries.flatMap { $0.messageIds } == resolved.ids
        return NewsAddedFeed(state: state, posts: posts, isResolved: isResolved)
    }
}

func newsSearchPosts(context: any AccountContextProtocol, entries: [EngineFeedEntry]) -> Signal<[NewsPost], NoError> {
    return newsResolvedMessages(context: context, ids: .single(entries.flatMap { $0.messageIds }))
    |> map { newsPosts(entries, resolved: $0) }
}

func newsAddedFirstUnreadPost(_ posts: [NewsPost], readMark: EngineFeedPosition?) -> NewsPost? {
    guard let readMark = readMark else {
        return nil
    }
    let unread = posts.prefix(while: { $0.position > readMark })
    return unread.last
}
