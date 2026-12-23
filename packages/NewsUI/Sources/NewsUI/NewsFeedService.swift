import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import HiddenChats

public func isNewsFeedEnabled(context: any AccountContextProtocol) -> Bool {
    return isNewsFeedEnabled(appConfiguration: context.appConfiguration, isPremium: context.isPremium)
}

public func newsFeedEnabled(context: any AccountContextProtocol) -> Signal<Bool, NoError> {
    let live = newsFeedAvailability(engine: context.engine, peerId: context.peerId)
    |> map { $0 == .available }
    let current: Signal<Bool, NoError> = deferred {
        return .single(isNewsFeedEnabled(context: context))
    }
    return (current |> then(live))
    |> distinctUntilChanged
}

protocol NewsFeedService: AnyObject {
    func makeForYouFeed() -> ForYouFeedContext
    func makeAddedFeed() -> AddedFeedContext
    func hidingHiddenChats(_ state: Signal<AddedFeedContext.State, NoError>) -> Signal<AddedFeedContext.State, NoError>
    func resolveMessages(ids: [MessageId]) -> Signal<NewsResolvedMessages, NoError>
    func search(query: String, limit: Int32) -> Signal<[EngineFeedEntry]?, NoError>
    func interestCategories() -> Signal<EngineInterestCategories?, NoError>
    func setInterestCategories(ids: [Int32]) -> Signal<Never, NoError>
    func vote(_ vote: NewsPostVote, messageId: MessageId) -> Signal<Bool, NoError>
    func reportEvent(_ action: EngineFeedAction, messageId: MessageId, surface: EngineFeedSurface, attribution: EngineFeedAttribution?, durationMs: Int32?, eventTime: Int32)
    func reportReadMetrics(peerId: PeerId, metrics: [TelegramMessageReadMetric]) -> Signal<Never, NoError>
    func feedSettings() -> Signal<EngineFeedSettings?, NoError>
    func refreshFeedSettings()
    func setSelectedTab(openAdded: Bool)
    func translatePosts(ids: [MessageId], toLanguage: String) -> Signal<Never, NoError>
    func setChannelHidden(peerId: PeerId, hidden: Bool) -> Signal<Never, EngineFeedSettingsError>
}

func makeNewsFeedService(context: any AccountContextProtocol) -> any NewsFeedService {
    return EngineNewsFeedService(context: context)
}

private final class EngineNewsFeedService: NewsFeedService {
    private let context: any AccountContextProtocol

    init(context: any AccountContextProtocol) {
        self.context = context
    }

    func makeForYouFeed() -> ForYouFeedContext {
        return self.context.engine.feed.forYouFeedContext(requestsHeld: false)
    }

    func makeAddedFeed() -> AddedFeedContext {
        return self.context.engine.feed.addedFeedContext(filterId: 0, requestsHeld: false)
    }

    func hidingHiddenChats(_ state: Signal<AddedFeedContext.State, NoError>) -> Signal<AddedFeedContext.State, NoError> {
        return combineLatest(state, HiddenChatsContext.context(for: self.context.account).visibility) |> map { state, visibility in
            var state = state
            state.entries = state.entries.filter { visibility.isVisible($0.peerId) }
            return state
        }
    }

    func resolveMessages(ids: [MessageId]) -> Signal<NewsResolvedMessages, NoError> {
        newsFeedMessages(engine: self.context.engine, ids: ids)
    }

    func search(query: String, limit: Int32) -> Signal<[EngineFeedEntry]?, NoError> {
        return self.context.engine.feed.searchForYouPosts(query: query, limit: limit)
    }

    func interestCategories() -> Signal<EngineInterestCategories?, NoError> {
        return self.context.engine.feed.interestCategories()
    }

    func setInterestCategories(ids: [Int32]) -> Signal<Never, NoError> {
        return self.context.engine.feed.setInterestCategories(ids: ids)
        |> `catch` { _ -> Signal<Never, NoError> in .complete() }
    }

    func vote(_ vote: NewsPostVote, messageId: MessageId) -> Signal<Bool, NoError> {
        switch vote {
        case .like: return self.context.engine.feed.likePost(id: messageId)
        case .dislike: return self.context.engine.feed.dislikePost(id: messageId)
        }
    }

    func reportEvent(_ action: EngineFeedAction, messageId: MessageId, surface: EngineFeedSurface, attribution: EngineFeedAttribution?, durationMs: Int32?, eventTime: Int32) {
        self.context.engine.feed.reportEvent(peerId: messageId.peerId, messageId: messageId.id, action: action, surface: surface, attribution: attribution, durationMs: durationMs, eventTime: eventTime)
    }

    func reportReadMetrics(peerId: PeerId, metrics: [TelegramMessageReadMetric]) -> Signal<Never, NoError> {
        return self.context.engine.messages.reportPeerReadMetrics(peerId: peerId, metrics: metrics)
    }

    func feedSettings() -> Signal<EngineFeedSettings?, NoError> {
        return self.context.engine.feed.settings()
    }

    func refreshFeedSettings() {
        _ = self.context.engine.feed.refreshSettings().startStandalone()
    }

    func setSelectedTab(openAdded: Bool) {
        _ = self.context.engine.feed.setSelectedTab(openAdded: openAdded).startStandalone()
    }

    func translatePosts(ids: [MessageId], toLanguage: String) -> Signal<Never, NoError> {
        self.context.engine.feed.translatePosts(ids: ids, toLanguage: toLanguage)
    }

    func setChannelHidden(peerId: PeerId, hidden: Bool) -> Signal<Never, EngineFeedSettingsError> {
        return self.context.engine.feed.setChannelHidden(peerId: peerId, hidden: hidden)
    }
}
