import InputDataUI
import Foundation
import TelegramCore
import SwiftSignalKit
import ChatHistoryModel
import LoomUI

extension EngineRawMessage {
    func applyingProfilePolls(_ edits: [EngineMessage.Id: TelegramMediaPoll]) -> EngineRawMessage {
        guard let poll = edits[id] else { return self }
        return withUpdatedMedia([poll]).withUpdatedStableVersion(stableVersion: stableVersion &+ 1)
    }
}

extension ChatController {
    func updateProfileHistory(_ step: ChatHistoryStep) {
        let query = step.applied.frame.inputs.search.query
        guard query == profileResults.query else { return }
        let empty = step.view.filteredEntries.isEmpty
        _ = page?.handle("profileHistory", [.string(query), .bool(step.applied.isLoading), .bool(empty)])
        guard !step.applied.isLoading else { return }
        if profileResetScroll {
            page?.pageScrollToTop(animated: false) { _ in }
            profileResetScroll = false
        }
        if query.isEmpty ? step.view.originalView?.earlierId != nil : profileCursor != nil {
            pageProfile(.none, visible: visibleHistoryRows)
        }
        if !uiState.pollAnswers.isEmpty {
            for rows in [step.transition.inserted, step.transition.updated] {
                for (_, item) in rows {
                    guard let message = (item as? ChatHistoryMessageRow)?.message, let answer = uiState.pollAnswers[message.id],
                          !answer.isLoading, let poll = message.anyMedia as? TelegramMediaPoll else { continue }
                    let valid = answer.identifiers.filter { option in poll.options.contains { $0.opaqueIdentifier == option } }
                    if valid != answer.identifiers {
                        mutateState { $0.pollAnswers[message.id] = valid.isEmpty ? nil : .init(identifiers: valid) }
                    }
                }
            }
        }
        for id in profileVotes.keys { resolveProfileVote(id, settled: true) }
    }

    private func resolveProfileVote(_ id: EngineMessage.Id, settled: Bool) {
        guard let poll = messageInCurrentHistoryView(id)?.anyMedia as? TelegramMediaPoll else {
            if settled { profileVotes[id] = nil }
            return
        }
        guard ChatPollVoteFeedback.selected(in: poll) == profileVotes[id] else { return }
        profileVotes[id] = nil
        ChatPollVoteFeedback.give(poll, for: id, interaction: chatInteraction)
    }

    func confirmProfilePoll(_ poll: TelegramMediaPoll, for id: EngineMessage.Id, vote: Bool = true) {
        profileVotes[id] = vote ? ChatPollVoteFeedback.selected(in: poll) : nil
        if vote, !profileResults.isLoading { resolveProfileVote(id, settled: false) }
        guard !profileResults.query.isEmpty else { return }
        profilePollEdits[id] = poll
        guard let index = profileResults.messages.firstIndex(where: { $0.id == id }) else { return }
        var messages = profileResults.messages
        messages[index] = messages[index].applyingProfilePolls(profilePollEdits)
        profileResults = .init(profileResults.query, messages)
        searchState.set(profileResults)
    }

    private func canChangePoll(_ id: EngineMessage.Id, options: [Data] = []) -> Bool {
        guard chatInteraction.isProfileTab else { return true }
        guard profilePollRequests[id] == nil,
              let poll = messageInCurrentHistoryView(id)?.anyMedia as? TelegramMediaPoll else { return false }
        return options.allSatisfy { option in poll.options.contains { $0.opaqueIdentifier == option } }
    }

    private func runPoll<T, E>(_ request: Signal<T, E>, for id: EngineMessage.Id, retracting: Bool = false, vote: ((T) -> TelegramMediaPoll?)? = nil,
                               recover: ((E) -> Signal<T, E>)? = nil, start: (Signal<T, E>) -> Disposable) {
        guard chatInteraction.isProfileTab else {
            guard let signal = retracting ? chatInteraction.messageWait(request, on: id) : request else { return }
            return run(.poll(id), start(signal))
        }
        let work = MetaDisposable()
        profilePollRequests[id] = work
        var operation = request
        if chatInteraction.isPeerSavedMessages {
            var needsRefresh = true
            operation = request |> deliverOnMainQueue |> beforeNext { needsRefresh = vote?($0) == nil } |> afterCompleted { [weak self] in
                guard let self, !self.didCleanup, let refreshes = self.profilePollRefreshes else { return }
                guard needsRefresh else { return refreshes.set(nil, forKey: id) }
                let refresh = self.context.account.stateManager.pollStateUpdateCompletion()
                |> mapToSignal { [context = self.context] _ in
                    context.engine.messages.getMessagesLoadIfNecessary([id], strategy: .cloud(skipLocal: true)) |> `catch` { _ in .complete() }
                }
                |> deliverOnMainQueue
                refreshes.set(refresh.start(next: { [weak self] result in
                    if case let .result(messages) = result, let poll = messages.first?.anyMedia as? TelegramMediaPoll {
                        self?.confirmProfilePoll(poll, for: id, vote: vote != nil)
                    }
                }, completed: { [weak refreshes] in refreshes?.set(nil, forKey: id) }), forKey: id)
            }
        }
        if let recover { operation = operation |> `catch`(recover) }
        let tracked = operation |> afterDisposed { [weak self, weak work] in
            let release = {
                if let work, self?.profilePollRequests[id] === work { self?.profilePollRequests[id] = nil }
            }
            if Thread.isMainThread { release() } else { Queue.mainQueue().async(release) }
        }
        let signal = retracting ? withLoomSpinner(tracked, progress: LoomSpinnerBinding.current ?? chatInteraction.messageProgress(id),
                                                 window: context.window, delay: LoomSpinnerBinding.control) : tracked
        work.set(start(signal))
    }

    func installPollsActions() {
        let context = self.context
        let chatInteraction = self.chatInteraction
        chatInteraction.revealFactCheck = { [weak self] messageId in
            self?.mutateState { current in
                current.factCheck.formSymmetricDifference([messageId])
            }
        }

        chatInteraction.togglePollSolution = { [weak self] messageId in
            self?.mutateState { current in
                current.solutionRevealed.formSymmetricDifference([messageId])
            }
        }

        chatInteraction.vote = { [weak self] messageId, opaqueIdentifiers, submit in
            guard let self, self.canChangePoll(messageId, options: opaqueIdentifiers) else { return }
            let profile = self.chatInteraction.isProfileTab

            self.mutateState { state in
                state.solutionRevealed.remove(messageId)
                state.pollAnswers[messageId] = profile && opaqueIdentifiers.isEmpty ? nil : ChatPollStateData(identifiers: opaqueIdentifiers, isLoading: submit && !opaqueIdentifiers.isEmpty)
            }
            
            if submit {
                func restriction() -> Signal<TelegramMediaPoll?, RequestMessageSelectPollOptionError> {
                    context.engine.data.get(TelegramEngine.EngineData.Item.Messages.Message(id: messageId))
                    |> deliverOnMainQueue
                    |> map { result -> TelegramMediaPoll? in
                        if let message = result?._asMessage(), let poll = message.anyMedia as? TelegramMediaPoll,
                           let text = pollVoteRestrictionText(poll: poll, chatPeer: message.peers[message.id.peerId]) {
                            LoomAppUI.toast(text, for: context.window)
                        } else {
                            LoomAppUI.info(L.unscoped.unknownError, for: context.window)
                        }
                        return nil
                    }
                    |> castError(RequestMessageSelectPollOptionError.self)
                }
                let request = context.engine.messages.requestMessageSelectPollOption(messageId: messageId, opaqueIdentifiers: opaqueIdentifiers) |> deliverOnMainQueue
                func recover(_ error: RequestMessageSelectPollOptionError) -> Signal<TelegramMediaPoll?, RequestMessageSelectPollOptionError> {
                    guard case .restrictedToSubscribers = error else { return .fail(error) }
                    return restriction()
                }
                if profile { self.profileVotes[messageId] = nil }
                self.runPoll(request, for: messageId, retracting: opaqueIdentifiers.isEmpty, vote: { $0 },
                             recover: self.chatInteraction.isPeerSavedMessages ? recover : nil) { signal in
                    signal.start(next: { [weak self] poll in
                        self?.mutateState { $0.pollAnswers.removeValue(forKey: messageId) }
                        if profile, let poll {
                            self?.confirmProfilePoll(poll, for: messageId)
                        } else if !profile {
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in
                                if let self, let poll { ChatPollVoteFeedback.give(poll, for: messageId, interaction: self.chatInteraction) }
                            }
                        }
                    }, error: { [weak self] _ in
                        if profile {
                            LoomAppUI.info(L.unscoped.unknownError, for: context.window)
                        } else {
                            _ = restriction().start()
                        }
                        self?.mutateState { $0.pollAnswers.removeValue(forKey: messageId) }
                    })
                }
            }
        }

        chatInteraction.closePoll = { [weak self] messageId in
            guard let self, self.canChangePoll(messageId) else { return }
            let request = context.engine.messages.requestClosePoll(messageId: messageId)
            self.runPoll(request, for: messageId) { $0.start() }
        }

        chatInteraction.addPollOption = { [weak self] messageId, pollOption, answered in
            guard let self, self.canChangePoll(messageId) else { return answered(false) }
            let request = context.engine.messages.addPollOption(messageId: messageId, text: pollOption.text, entities: pollOption.entities,
                                                                 mediaReference: pollOption.media.map { AnyMediaReference.standalone(media: $0) })
            if self.chatInteraction.isProfileTab {
                self.runPoll(request, for: messageId) { context.sayIfRefused($0, answered: answered) }
            } else {
                context.sayIfRefused(request, answered: answered)
            }
        }

        chatInteraction.deletePollOption = { [weak self] messageId, opaqueIdentifier in
            guard let self, self.canChangePoll(messageId, options: [opaqueIdentifier]) else { return }
            let request = context.engine.messages.deletePollOption(messageId: messageId, opaqueIdentifier: opaqueIdentifier)
            self.runPoll(request, for: messageId) { context.sayIfRefused($0) }
        }
    }
}
