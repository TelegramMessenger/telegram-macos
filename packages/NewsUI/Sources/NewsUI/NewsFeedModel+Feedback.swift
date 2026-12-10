import Cocoa
import AlertsUI
import LoomCore
import TGUIKit
import SwiftSignalKit
import Postbox
import TelegramCore
import TelegramContext
import TelegramTheme
import TelegramUtils
import Localization
import InAppSettings

extension NewsFeedModel {
    func afterFeedbackDelay(_ timeout: Double, _ action: @escaping () -> Void) {
        feedbackDisposable.add((Signal<Void, NoError>.single(Void()) |> delay(timeout, queue: .mainQueue())).startStrict(next: { _ in
            action()
        }))
    }

    @discardableResult func updateFeedback(_ f: (inout NewsPostFeedbackState) -> Bool) -> Bool {
        var applied = false
        updateState { current in
            var current = current
            applied = f(&current.feedback)
            return current
        }
        return applied
    }

    func postSwipeAction(_ action: NewsPostSwipeAction, post: NewsPost) {
        switch action {
        case .interesting:
            if updateFeedback({ $0.unlike(post.identity) }) {
                NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .default)
                return
            }
            guard updateFeedback({ $0.like(post.identity) }) else { return }
            castVote(.like, messageId: post.messageId)
            NSHapticFeedbackManager.defaultPerformer.perform(.levelChange, performanceTime: .default)
            showModalText(for: context.window, text: L.news.controllerMoreSimilar)
        case .notInterested:
            notInterested(post)
        }
    }

    func notInterested(_ post: NewsPost) {
        guard updateFeedback({ state in
            guard state.beginNotInterested(post.identity) else { return false }
            _ = state.unlike(post.identity)
            return true
        }) else {
            return
        }
        dislikedMessageIds[post.identity] = post.messageId
        castVote(.dislike, messageId: post.messageId)
        NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .default)
        let showPanel: () -> Void = { [weak self] in
            let now = CACurrentMediaTime()
            self?.updateState { current in
                var current = current
                if current.feedback.showPanel(post.identity) {
                    current.panelAppearTimes = NewsFeedbackTiming.pruned(current.panelAppearTimes, now: now)
                    current.panelAppearTimes[post.identity] = now
                }
                return current
            }
        }
        if post.isReaderPresentation {
            showPanel()
        } else {
            afterFeedbackDelay(NewsFeedbackTiming.fadeOut, showPanel)
        }
    }

    func undoFeedback(_ post: NewsPost, appears: Bool = true) {
        guard updateFeedback({ $0.beginUndo(post.identity) }) else {
            return
        }
        if let messageId = dislikedMessageIds.removeValue(forKey: post.identity) {
            castVote(.like, messageId: messageId)
        }
        let restorePost: () -> Void = { [weak self] in
            let now = CACurrentMediaTime()
            self?.updateState { current in
                var current = current
                if current.feedback.finishUndo(post.identity, channel: post.peer.id) {
                    current.postAppearTimes = NewsFeedbackTiming.pruned(current.postAppearTimes, now: now)
                    current.postAppearTimes[post.identity] = now
                    if appears {
                        current.morphRestored.remove(post.identity)
                    } else {
                        current.morphRestored.insert(post.identity)
                    }
                }
                return current
            }
        }
        if post.isReaderPresentation {
            restorePost()
        } else {
            afterFeedbackDelay(NewsFeedbackTiming.fadeOut, restorePost)
        }
    }

    func chooseFeedback(_ post: NewsPost, choice: NewsPostFeedbackChoice) {
        var others: [String] = []
        if choice.hidesChannel {
            let posts = feedbackPosts()
            let visible = visibleFeedbackPosts()
            others = stateValue.with { $0.feedback.others(of: post.identity, channel: post.peer.id, in: posts, visible: visible) }
        }
        guard updateFeedback({ $0.choose(post.identity, channel: post.peer.id, choice: choice, others: others) }) else {
            return
        }
        dislikedMessageIds.removeValue(forKey: post.identity)
        if choice.hidesChannel {
            post.report(.hideChannel, service: self.feedService)
        }
        NSHapticFeedbackManager.defaultPerformer.perform(.levelChange, performanceTime: .default)
        for (index, other) in others.enumerated() {
            afterFeedbackDelay(NewsFeedbackTiming.othersFadeDelay(index: index), { [weak self] in
                guard let self = self, self.updateFeedback({ $0.beginLingeringFade(other) }) else {
                    return
                }
                self.afterFeedbackDelay(NewsFeedbackTiming.fadeOut, { [weak self] in
                    self?.updateFeedback({ $0.finishLingeringFade(other) })
                })
            })
        }
        afterFeedbackDelay(NewsFeedbackTiming.panelLeaveDelay(othersCount: others.count), { [weak self] in
            guard let self = self, self.updateFeedback({ $0.beginPanelLeave(post.identity) }) else {
                return
            }
            self.afterFeedbackDelay(NewsFeedbackTiming.fadeOut, { [weak self] in
                self?.updateFeedback({ $0.finishPanelLeave(post.identity) })
            })
        })
    }

    func feedbackPosts() -> [(post: String, channel: PeerId)] {
        let items = stateValue.with { $0.forYou?.items } ?? []
        return items.compactMap { item in
            if case let .post(post) = item {
                return (post: post.identity, channel: post.peer.id)
            }
            return nil
        }
    }

    func visibleFeedbackPosts() -> Set<String> {
        guard isAttached else {
            return []
        }
        let tableView = forYouList.feed
        let topInset = tableView.contentInsets.top
        let viewport = NSMakeRect(0, tableView.documentOffset.y + topInset, tableView.frame.width, tableView.frame.height - topInset)
        var result = Set<String>()
        tableView.enumerateVisibleItems(with: { item in
            if let item = item as? NewsPostRowItem, tableView.rectOf(item: item).intersects(viewport) {
                result.insert(item.post.identity)
            }
            return true
        })
        return result
    }

    func castVote(_ vote: NewsPostVote, messageId: MessageId) {
        if let request = voteQueue.cast(vote, messageId: messageId) {
            sendVote(request)
        }
    }

    func sendVote(_ request: NewsPostVoteRequest) {
        let signal = self.feedService.vote(request.vote, messageId: request.messageId)
        _ = (signal |> deliverOnMainQueue).startStandalone(completed: { [weak self] in
            guard let self = self, let next = self.voteQueue.finished() else {
                return
            }
            self.sendVote(next)
        })
    }

    func toggleInterest(_ id: Int32) {
        let state = stateValue.with { $0 }
        var selection = state.selectedInterestIds
        if selection.contains(id) {
            selection.remove(id)
        } else {
            selection.insert(id)
        }
        let ordered = (state.interests?.categories.map { $0.id } ?? []).filter { selection.contains($0) }
        updateState { current in
            var current = current
            current.pendingInterests = ordered
            current.interestsTouched = true
            return current
        }

        interestsTimer?.invalidate()
        let timer = SwiftSignalKit.Timer(timeout: newsInterestsSaveDelay, repeat: false, completion: { [weak self] in
            self?.saveInterests()
        }, queue: Queue.mainQueue())
        interestsTimer = timer
        timer.start()
    }

    func saveInterests() {
        interestsTimer = nil
        guard let selection = stateValue.with({ $0.pendingInterests }) else {
            return
        }
        saveInterestsDisposable.set((self.feedService.setInterestCategories(ids: selection) |> deliverOnMainQueue).startStrict(completed: { [weak self] in
            guard let self = self, self.stateValue.with({ $0.pendingInterests }) == selection else {
                return
            }
            self.updateState { current in
                var current = current
                current.pendingInterests = nil
                return current
            }
            if self.stateValue.with({ $0.forYou?.hasPosts }) != true {
                self.forYouFeed?.refresh()
            }
        }))
    }

    func performEmptyAction(_ action: NewsEmptyAction) {
        switch action {
        case .retryForYou:
            forYouFeed?.loadMore()
        case .refreshForYou:
            resetForYouOpeningForManualRefresh()
            forYouFeed?.refresh()
        case .retryAdded:
            addedFeed?.reload()
        }
    }
}
