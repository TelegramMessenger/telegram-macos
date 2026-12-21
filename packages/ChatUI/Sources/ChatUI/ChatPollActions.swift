import InputDataUI
import Foundation
import TelegramCore
import Postbox

struct SeededRandomNumberGenerator: RandomNumberGenerator {
    private var state: UInt64
    init(seed: UInt64) {
        self.state = seed
    }
    mutating func next() -> UInt64 {
        state &+= 0x9e3779b97f4a7c15
        var z = state
        z = (z ^ (z >> 30)) &* 0xbf58476d1ce4e5b9
        z = (z ^ (z >> 27)) &* 0x94d049bb133111eb
        return z ^ (z >> 31)
    }
}

enum ChatPollActions {
    struct VoteState {
        let poll: TelegramMediaPoll
        let message: Message
        let identifiers: [Data]
        let hasSelected: Bool
        let isLoading: Bool
        let isClosed: Bool
        let isBotQuiz: Bool
    }

    private static func isPendingOrFailed(_ message: Message) -> Bool {
        !message.flags.isDisjoint(with: [.Failed, .Sending, .Unsent])
    }

    static func canAddOption(poll: TelegramMediaPoll, isClosed: Bool, appConfiguration: AppConfiguration) -> Bool {
        ChatCompactPollCard.canAddOption(poll, isClosed: isClosed, limit: Int(appConfiguration.getGeneralValue("poll_answers_max", orElse: 10)))
    }

    static func actionButtonText(poll: TelegramMediaPoll, isClosed: Bool, isBotQuiz: Bool, hasSelected: Bool) -> String? {
        if isBotQuiz { return nil }
        let totalCount = poll.results.totalVoters ?? 0
        if isClosed {
            return totalCount != 0 && poll.publicity != .anonymous ? L.chatPoll.viewVotes(Int(totalCount)) : nil
        }
        if poll.isMultiple, !hasSelected {
            return L.chat.pollSubmitVote
        }
        return hasSelected && poll.publicity != .anonymous ? L.chatPoll.viewVotes(Int(totalCount)) : nil
    }

    static func actionButtonIsEnabled(poll: TelegramMediaPoll, message: Message, hasSelected: Bool) -> Bool {
        !isPendingOrFailed(message) && (!poll.isMultiple || hasSelected)
    }

    static func displayOptions(_ poll: TelegramMediaPoll) -> [TelegramMediaPollOption] {
        guard poll.shuffleAnswers else { return poll.options }
        var rng = SeededRandomNumberGenerator(seed: UInt64(bitPattern: poll.pollId.id))
        return Array(0..<poll.options.count).shuffled(using: &rng).map { poll.options[$0] }
    }

    static func vote(_ option: TelegramMediaPollOption, state: VoteState, interaction chatInteraction: ChatInteraction) {
        let message = state.message
        if canInvokeVote(state), !state.hasSelected {
            var identifiers = state.identifiers
            if let index = identifiers.firstIndex(of: option.opaqueIdentifier) {
                identifiers.remove(at: index)
            } else {
                identifiers.append(option.opaqueIdentifier)
            }
            chatInteraction.vote(message.id, identifiers, !state.poll.isMultiple)
        } else if state.poll.hideResultsUntilClose && !state.isClosed && state.hasSelected {
            LoomAppUI.toast(L.chatPoll.resultsAfterEnd, for: chatInteraction.interactionContext.window)
        } else if state.hasSelected || state.isClosed, state.poll.publicity == .public, !isPendingOrFailed(message), !state.isLoading {
            invokeAction(state, fromOption: option.opaqueIdentifier, interaction: chatInteraction)
        }
    }

    private static func canInvokeVote(_ state: VoteState) -> Bool {
        !isPendingOrFailed(state.message) && !state.isClosed && !state.isLoading
    }

    static func invokeAction(_ state: VoteState, fromOption: Data? = nil, interaction chatInteraction: ChatInteraction) {
        let context = chatInteraction.interactionContext
        if canInvokeVote(state), !state.hasSelected {
            chatInteraction.vote(state.message.id, state.identifiers, true)
        } else {
            if !state.isBotQuiz, let totalVoters = state.poll.results.totalVoters, totalVoters > 0 {
                ChatNavigationHooks.shared.showPollResult(context, state.message, fromOption, context.window)
            }
        }
    }
}
