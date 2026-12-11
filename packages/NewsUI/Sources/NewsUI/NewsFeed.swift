import Foundation
import FoundationUtils
import Postbox
import SwiftSignalKit
import TelegramCore
import TelegramTheme

struct NewsPost: Equatable {
    let identity: String
    let position: EngineFeedPosition
    let messageId: MessageId
    let message: Message
    let mediaMessage: Message?
    let media: Media?
    let peer: Peer
    var albumMessages: [Message] = []
    var recommendations: [EngineFeedRecommendation] = []
    var surface: EngineFeedSurface = .feed

    func recommendation(for messageId: MessageId) -> EngineFeedRecommendation? {
        return recommendations.first(where: { $0.messageId == messageId })
    }

    func attribution(for messageId: MessageId) -> EngineFeedAttribution? {
        return recommendation(for: messageId).map { EngineFeedAttribution(recommendation: $0, role: .preview) }
    }

    func report(_ action: EngineFeedAction, service: any NewsFeedService, messageId: MessageId? = nil, durationMs: Int32? = nil, eventTime: Int32 = Int32(clamping: Int64(Date().timeIntervalSince1970))) {
        let id = messageId ?? self.messageId
        service.reportEvent(action, messageId: id, surface: surface, attribution: attribution(for: id), durationMs: durationMs, eventTime: eventTime)
    }
    var displayMode: NewsDisplayMode = .compact
    var isTextExpanded = false
    var translateTo: String?
    var animatesPresentation = true
    var presentationScope = 0
    var locksDisplayMode = false

    var isReaderPresentation: Bool {
        locksDisplayMode && displayMode == .expanded
    }

    var galleryItems: [(Message, Media)] {
        (albumMessages.isEmpty ? [message] : albumMessages).flatMap { message -> [(Message, Media)] in
            guard !message.containsSecretMedia, message.paidContent == nil, !message.attributes.contains(where: { $0 is MediaSpoilerMessageAttribute }) else { return [] }
            return message.media.compactMap { media in
                if let image = media as? TelegramMediaImage, !image.representations.isEmpty { return (message, media) }
                if let file = media as? TelegramMediaFile, file.isVideo, !file.isInstantVideo, !file.isAnimated, !file.isSticker { return (message, media) }
                return nil
            }
        }
    }

    var timestamp: Int32 {
        return position.date
    }

    var isInNews: Bool {
        if let channel = peer as? TelegramChannel {
            return channel.flags.contains(.isInNews)
        }
        return false
    }

    var isJoined: Bool {
        if let channel = peer as? TelegramChannel, case .member = channel.participationStatus {
            return true
        }
        return false
    }

    static func ==(lhs: NewsPost, rhs: NewsPost) -> Bool {
        if lhs.displayMode != rhs.displayMode || lhs.locksDisplayMode != rhs.locksDisplayMode || lhs.isTextExpanded != rhs.isTextExpanded || lhs.translateTo != rhs.translateTo || lhs.albumMessages.count != rhs.albumMessages.count || lhs.recommendations != rhs.recommendations || lhs.surface != rhs.surface { return false }
        if !zip(lhs.albumMessages, rhs.albumMessages).allSatisfy({ $0.id == $1.id && $0.stableVersion == $1.stableVersion }) { return false }
        if lhs.identity != rhs.identity || lhs.position != rhs.position || lhs.messageId != rhs.messageId {
            return false
        }
        if lhs.message.id != rhs.message.id || lhs.message.stableVersion != rhs.message.stableVersion {
            return false
        }
        if lhs.mediaMessage?.id != rhs.mediaMessage?.id || lhs.mediaMessage?.stableVersion != rhs.mediaMessage?.stableVersion {
            return false
        }
        if let lhsMedia = lhs.media, let rhsMedia = rhs.media {
            if !lhsMedia.isEqual(to: rhsMedia) {
                return false
            }
        } else if (lhs.media == nil) != (rhs.media == nil) {
            return false
        }
        return lhs.peer.isEqual(rhs.peer)
    }
}

enum NewsFeedItem: Equatable {
    case post(NewsPost)
    case interests
}

struct NewsForYouFeed: Equatable {
    var state: ForYouFeedContext.State
    var items: [NewsFeedItem]

    var hasPosts: Bool {
        return items.contains(where: { item in
            if case .post = item {
                return true
            }
            return false
        })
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

struct NewsResolvedMessages {
    let ids: [MessageId]
    let messages: [MessageId: Message]
    let peers: [PeerId: Peer]
}

func newsPreviewMedia(_ message: Message) -> Media? {
    if message.containsSecretMedia {
        return nil
    }
    if message.attributes.contains(where: { $0 is MediaSpoilerMessageAttribute }) {
        return nil
    }
    for media in message.media {
        if let image = media as? TelegramMediaImage, largestImageRepresentation(image.representations) != nil {
            return image
        }
        if let file = media as? TelegramMediaFile, file.isVideo, !file.isSticker, !file.isAnimatedSticker, !file.isVideoSticker, file.dimensions != nil {
            return file
        }
    }
    return nil
}

private func newsPostIdentity(_ entry: EngineFeedEntry) -> String {
    if let groupingKey = entry.groupingKey {
        return "album_\(entry.peerId.toInt64())_\(groupingKey)"
    }
    let first = entry.messageIds[0]
    return "post_\(entry.peerId.toInt64())_\(first.namespace)_\(first.id)"
}

private func newsPost(entry: EngineFeedEntry, resolved: NewsResolvedMessages) -> NewsPost? {
    let items = entry.messageIds.compactMap { resolved.messages[$0] }
    guard let first = items.first, let peer = resolved.peers[entry.peerId] ?? first.peers[first.id.peerId] ?? first.author else {
        return nil
    }
    if items.contains(where: { $0.media.contains(where: { $0 is TelegramMediaAction }) }) {
        return nil
    }
    let textMessage = items.first(where: { !$0.text.isEmpty }) ?? first
    var mediaMessage: Message?
    var media: Media?
    for item in items {
        if let value = newsPreviewMedia(item) {
            mediaMessage = item
            media = value
            break
        }
    }
    return NewsPost(identity: newsPostIdentity(entry), position: entry.position, messageId: first.id, message: textMessage, mediaMessage: mediaMessage, media: media, peer: peer, albumMessages: items, recommendations: entry.recommendations ?? [])
}

private func newsResolvedMessages(service: any NewsFeedService, ids: Signal<[MessageId], NoError>) -> Signal<NewsResolvedMessages, NoError> {
    return ids
    |> distinctUntilChanged
    |> mapToSignal { service.resolveMessages(ids: $0) }
}

private func newsForYouMessageIds(_ items: [EngineForYouItem]) -> [MessageId] {
    var ids: [MessageId] = []
    for item in items {
        if case let .post(entry) = item {
            ids.append(contentsOf: entry.messageIds)
        }
    }
    return ids
}

func newsForYouFeed(service: any NewsFeedService, feed: any NewsForYouFeedSource) -> Signal<NewsForYouFeed, NoError> {
    let state = feed.state
    let ids = state
    |> map { state -> [MessageId] in
        return newsForYouMessageIds(state.items)
    }
    return combineLatest(state, newsResolvedMessages(service: service, ids: ids))
    |> filter { state, resolved in
        return newsForYouMessageIds(state.items) == resolved.ids
    }
    |> deliverOn(prepareQueue)
    |> map { state, resolved -> NewsForYouFeed in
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
        return NewsForYouFeed(state: state, items: items)
    }
}

func newsAddedFeed(service: any NewsFeedService, feed: any NewsAddedFeedSource) -> Signal<NewsAddedFeed, NoError> {
    let state = feed.state
    let ids = state
    |> map { state -> [MessageId] in
        return state.entries.flatMap { $0.messageIds }
    }
    return combineLatest(state, newsResolvedMessages(service: service, ids: ids))
    |> deliverOn(prepareQueue)
    |> map { state, resolved -> NewsAddedFeed in
        var posts: [NewsPost] = []
        var identities = Set<String>()
        for entry in state.entries {
            if let post = newsPost(entry: entry, resolved: resolved), identities.insert(post.identity).inserted {
                posts.append(post)
            }
        }
        let isResolved = state.entries.flatMap { $0.messageIds } == resolved.ids
        return NewsAddedFeed(state: state, posts: posts, isResolved: isResolved)
    }
}

func newsSearchPosts(service: any NewsFeedService, entries: [EngineFeedEntry]) -> Signal<[NewsPost], NoError> {
    return newsResolvedMessages(service: service, ids: .single(entries.flatMap { $0.messageIds }))
    |> map { resolved -> [NewsPost] in
        var posts: [NewsPost] = []
        var identities = Set<String>()
        for entry in entries {
            if let post = newsPost(entry: entry, resolved: resolved), identities.insert(post.identity).inserted {
                posts.append(post)
            }
        }
        return posts
    }
}

func newsAddedFirstUnreadPost(_ posts: [NewsPost], readMark: EngineFeedPosition?) -> NewsPost? {
    guard let readMark = readMark else {
        return nil
    }
    let unread = posts.prefix(while: { $0.position > readMark })
    return unread.last
}
