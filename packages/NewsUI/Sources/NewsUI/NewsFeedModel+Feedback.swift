import InputDataUI
import Foundation
import NewsRules
import SwiftSignalKit
import TelegramCore
import TelegramUtils
import PlatformServices

extension NewsFeedModel {
    @discardableResult func updateFeedback(_ f: (inout NewsPostFeedbackState) -> Bool) -> Bool {
        var applied = false
        updateState { applied = f(&$0.feedback) }
        return applied
    }

    func postSwipeAction(_ action: NewsPostSwipeAction, post: NewsPost) {
        switch action {
        case .interesting:
            if updateFeedback({ $0.apply(.unlike, post: post.identity) }) {
                Platform.current.haptics.perform(.alignment, performanceTime: .default)
                return
            }
            guard updateFeedback({ $0.apply(.like, post: post.identity) }) else { return }
            castVote(.like, messageId: post.messageId)
            Platform.current.haptics.perform(.levelChange, performanceTime: .default)
            LoomAppUI.toast(L.news.controllerMoreSimilar, for: context.window)
        case .notInterested:
            notInterested(post)
        }
    }

    func notInterested(_ post: NewsPost) {
        guard updateFeedback({ $0.apply(.notInterested, post: post.identity) }) else { return }
        dislikedMessageIds[post.identity] = post.messageId
        castVote(.dislike, messageId: post.messageId)
        Platform.current.haptics.perform(.generic, performanceTime: .default)
        feedInteraction?.reveal(post.identity, instant: post.isReaderPresentation)
    }

    func undoFeedback(_ post: NewsPost, appears: Bool = true) {
        guard updateFeedback({ $0.apply(.beginUndo, post: post.identity) }) else { return }
        if let messageId = dislikedMessageIds.removeValue(forKey: post.identity) { castVote(.like, messageId: messageId) }
        feedInteraction?.restore(post.identity, channel: post.peer.id, appears: appears, instant: post.isReaderPresentation)
    }

    func chooseFeedback(_ post: NewsPost, choice: NewsPostFeedbackChoice) {
        var others: [String] = []
        if choice.hidesChannel {
            let posts = feedbackPosts()
            let visible = visibleFeedbackPosts()
            others = stateValue.with { $0.feedback.others(of: post.identity, channel: post.peer.id, in: posts, visible: visible) }
        }
        guard updateFeedback({ $0.apply(.choose, post: post.identity, channel: post.peer.id, choice: choice, others: others) }) else { return }
        dislikedMessageIds.removeValue(forKey: post.identity)
        if choice.hidesChannel { post.report(.hideChannel, context: context) }
        Platform.current.haptics.perform(.levelChange, performanceTime: .default)
        feedInteraction?.leave(post.identity, others: others)
    }

    func applyScheduledFeedback(_ command: NewsPostFeedbackState.Command, post: String, channel: EnginePeer.Id?, appears: Bool) -> Bool {
        var applied = false
        updateState { state in
            applied = state.feedback.apply(command, post: post, channel: channel)
            guard applied else { return }
            switch command {
            case .showPanel:
                let now = PlatformClock.now
                state.panelAppearTimes = NewsFeedbackTiming.pruned(state.panelAppearTimes, now: now)
                state.panelAppearTimes[post] = now
            case .finishUndo:
                let now = PlatformClock.now
                state.postAppearTimes = NewsFeedbackTiming.pruned(state.postAppearTimes, now: now)
                state.postAppearTimes[post] = now
                if appears { state.morphRestored.remove(post) } else { state.morphRestored.insert(post) }
            default:
                break
            }
        }
        return applied
    }

    func feedbackPosts() -> [(post: String, channel: EnginePeer.Id)] {
        (stateValue.with { $0.forYou?.items } ?? []).compactMap { item in item.post.map { (post: $0.identity, channel: $0.peer.id) } }
    }

    func visibleFeedbackPosts() -> Set<String> {
        guard isAttached else { return [] }
        let tableView = forYouList.feed
        let viewport = visibleViewport(of: tableView)
        let shown = tableView.visibleItems().filter { tableView.rectOf(item: $0).intersects(viewport) }
        return Set(shown.compactMap { ($0 as? NewsPostRowItem)?.post.identity })
    }

    func castVote(_ vote: NewsPostVote, messageId: EngineMessage.Id) {
        if vote == .dislike { pendingDislikes += 1 }
        if let request = voteQueue.cast(vote, messageId: messageId) { sendVote(request) }
    }

    func sendVote(_ request: NewsPostVoteRequest<EngineMessage.Id>) {
        _ = ((request.vote == .like ? context.engine.feed.likePost(id: request.messageId) : context.engine.feed.dislikePost(id: request.messageId)) |> deliverOnMainQueue).startStandalone(next: { [weak self] accepted in
            guard let self else { return }
            let dislike = request.vote == .dislike
            if dislike { self.pendingDislikes -= 1 }
            if accepted {
                self.forYouFeed?.setPostDisliked(messageId: request.messageId, disliked: dislike)
                if dislike {
                    let rows = self.shownForYouRows()
                    if self.forYouFeed?.dropUnseenTail(shownMessageIds: Set(rows.compactMap { $0.feedPost?.messageId }), interestsShown: rows.contains { $0 is NewsInterestsRowItem }, restartsLoadMore: self.pendingDislikes == 0) == true {
                        self.checkEdges(.recommended, force: true)
                    }
                }
            }
            self.loadMoreForYou(retrying: true)
            if let next = self.voteQueue.finished() { self.sendVote(next) }
        })
    }

    func toggleInterest(_ id: Int32) {
        let state = stateValue.with { $0 }
        feedInteraction?.toggleInterest(id, categories: state.interests?.categories.map(\.id) ?? [], selected: state.selectedInterestIds)
    }

    func saveInterests() {
        guard let selection = stateValue.with(\.pendingInterests) else { return }
        saveInterestsDisposable.set((context.engine.feed.setInterestCategories(ids: selection) |> deliverOnMainQueue).startStrict(error: { [weak self] _ in
            guard let self else { return }
            LoomAppUI.toast(L.unscoped.unknownError, for: self.context.window)
            if self.stateValue.with(\.pendingInterests) == selection { self.updateState { $0.pendingInterests = nil } }
        }, completed: { [weak self] in
            guard let self, self.stateValue.with(\.pendingInterests) == selection else { return }
            self.updateState { $0.pendingInterests = nil }
            if self.stateValue.with({ $0.forYou?.hasPosts }) != true { self.forYouFeed?.refresh() }
        }))
    }

    func performEmptyAction(_ action: NewsEmptyAction) {
        switch action {
        case .retryForYou: loadMoreForYou()
        case .refreshForYou: resetForYouOpeningForManualRefresh(); forYouFeed?.refresh()
        case .retryAdded: addedFeed?.reload()
        }
    }
}
