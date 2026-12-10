import Cocoa
import TGUIKit
import TelegramCore
import Postbox

public func isPollEffectivelyClosed(message: Message, poll: TelegramMediaPoll) -> Bool {
    if poll.isClosed {
        return true
    } /*else if let deadlineTimeout = poll.deadlineTimeout, message.id.namespace == Namespaces.Message.Cloud {
        let startDate: Int32
        if let forwardInfo = message.forwardInfo {
            startDate = forwardInfo.date
        } else {
            startDate = message.timestamp
        }
        
        let timestamp = Int32(CFAbsoluteTimeGetCurrent() + NSTimeIntervalSince1970)
        if timestamp >= startDate + deadlineTimeout {
            return true
        } else {
            return false
        }
    }*/ else {
        return false
    }
}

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

    static func canAddOption(poll: TelegramMediaPoll, isClosed: Bool, appConfiguration: AppConfiguration) -> Bool {
        let optionsLimit = Int(appConfiguration.getGeneralValue("poll_answers_max", orElse: 10))
        return poll.openAnswers && !isClosed && poll.pollId.namespace == Namespaces.Media.CloudPoll && poll.options.count < optionsLimit
    }

    static func actionButtonText(poll: TelegramMediaPoll, isClosed: Bool, isBotQuiz: Bool, hasSelected: Bool) -> String? {
        if isBotQuiz {
            return nil
        }
        let totalCount = poll.results.totalVoters ?? 0
        let viewVotesText = L.chatPoll.viewVotes(Int(totalCount))
        if isClosed {
            if totalCount == 0 {
                return nil
            }
            if poll.publicity != .anonymous {
                return viewVotesText
            } else {
                return nil
            }
        }
        if poll.isMultiple {
            if !hasSelected {
                return L.chat.pollSubmitVote
            } else {
                if poll.publicity != .anonymous {
                    if hasSelected {
                        return viewVotesText
                    }
                }
            }
        } else {
            if poll.publicity != .anonymous {
                if hasSelected {
                    return viewVotesText
                }
            }
        }
        return nil
    }

    static func actionButtonIsEnabled(poll: TelegramMediaPoll, message: Message, hasSelected: Bool) -> Bool {
        if message.flags.contains(.Failed) || message.flags.contains(.Sending) || message.flags.contains(.Unsent) {
            return false
        }
        if poll.isMultiple {
            return hasSelected
        } else {
            return true
        }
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
            showModalText(for: chatInteraction.interactionContext.window, text: L.chatPoll.resultsAfterEnd)
        } else {
            if state.hasSelected || state.isClosed, state.poll.publicity == .public {
                if message.flags.contains(.Failed) || message.flags.contains(.Unsent) || message.flags.contains(.Sending) || state.isLoading {
                    return
                }
                invokeAction(state, fromOption: option.opaqueIdentifier, interaction: chatInteraction)
            }
        }
    }

    private static func canInvokeVote(_ state: VoteState) -> Bool {
        let message = state.message
        if message.flags.contains(.Failed) || message.flags.contains(.Unsent) || message.flags.contains(.Sending) {
            return false
        }
        return !state.isClosed && !state.isLoading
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
