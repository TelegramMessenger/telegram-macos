import Foundation
import TelegramCore
import Postbox
import InputView
import FoundationUtils
import Strings
import PollDraftRules

private let maxRewriteQuestionLength = 255
private let maxRewriteOptionLength = 100

public enum NewPollSource {
    case new
    case addOption(messageId: MessageId, existingOptions: [String])
}

enum NewPollMedia: Equatable {
    case file(path: String, media: Media)
    case sticker(TelegramMediaFile)
    case cloud(Media)
    case location(TelegramMediaMap, hasThumbnail: Bool)

    static func == (lhs: NewPollMedia, rhs: NewPollMedia) -> Bool {
        switch (lhs, rhs) {
        case let (.file(lPath, lMedia), .file(rPath, rMedia)):
            return lMedia.isEqual(to: rMedia) && lPath == rPath
        case let (.sticker(lFile), .sticker(rFile)):
            return lFile.isEqual(to: rFile)
        case let (.cloud(lMedia), .cloud(rMedia)):
            return lMedia.isEqual(to: rMedia)
        case let (.location(lMap, lThumb), .location(rMap, rThumb)):
            return lMap == rMap && lThumb == rThumb
        default:
            return false
        }
    }

    var hasThumbnail: Bool {
        if case let .location(_, hasThumbnail) = self { return hasThumbnail }
        return false
    }

    var media: Media {
        switch self {
        case let .file(_, media):
            return media
        case let .sticker(file):
            return file
        case let .cloud(media):
            return media
        case let .location(map, _):
            return map
        }
    }
}

struct NewPollOption: Equatable {
    let identifier: String
    var textState: Updated_ChatTextInputState
    let selected: Bool
    private(set) var media: NewPollMedia?
}

typealias NewPollMode = PollDraftRules.NewPollMode

extension NewPollMode {
    var publicity: TelegramMediaPollPublicity {
        return isAnonymous ? .anonymous : .public
    }

    var kind: TelegramMediaPollKind {
        switch self {
        case .normal:
            return .poll(multipleAnswers: false)
        case .multiple:
            return .poll(multipleAnswers: true)
        case .quiz:
            return .quiz(multipleAnswers: false)
        }
    }
}

struct NewPollState: Equatable {
    var options: [NewPollOption]
    var mode: NewPollMode
    var quizExplanation: Updated_ChatTextInputState = .init()
    var textState: Updated_ChatTextInputState
    var descriptionState: Updated_ChatTextInputState = .init()
    var descriptionMedia: NewPollMedia?
    var solutionMedia: NewPollMedia?
    var allowAddingOptions: Bool = false
    var allowRevoting: Bool = false
    var shuffleOptions: Bool = false
    var limitDuration: Bool = false
    var deadlineTimeout: Int32?
    var deadlineDate: Date?
    var hideResults: Bool = false
    var restrictToSubscribers: Bool = false
    var limitByCountry: Bool = false
    var countries: [String] = []

    func forSending(isPremium: Bool) -> NewPollState {
        if isPremium {
            return self
        }
        var state = self
        state.textState = pollTextInputForSending(textState.textInputState(), isPremium: isPremium).textInputState()
        state.descriptionState = pollTextInputForSending(descriptionState.textInputState(), isPremium: isPremium).textInputState()
        state.quizExplanation = pollTextInputForSending(quizExplanation.textInputState(), isPremium: isPremium).textInputState()
        for index in state.options.indices {
            state.options[index].textState = pollTextInputForSending(options[index].textState.textInputState(), isPremium: isPremium).textInputState()
        }
        return state
    }

    func addedOption(existingOptionCount: Int, accountPeerId: PeerId, timestamp: Int32, isPremium: Bool) -> TelegramMediaPollOption? {
        guard let option = options.first else {
            return nil
        }
        let input = pollTextInputForSending(option.textState.textInputState(), isPremium: isPremium).textInputState().trimmed.textInputState()
        guard let opaqueIdentifier = PollDraftOptionRules.optionIdentifier(forPreparedText: input.inputText, index: existingOptionCount) else {
            return nil
        }
        return TelegramMediaPollOption(text: input.inputText, entities: input.messageTextEntities(), opaqueIdentifier: opaqueIdentifier, media: option.media?.media, date: timestamp, addedBy: accountPeerId)
    }

    var agentPayload: PollAgentPayload? {
        guard textState.textInputState().messageTextEntities().isEmpty else {
            return nil
        }
        let filled = options.filter { !$0.textState.string.trimmed.isEmpty }
        guard filled.allSatisfy({ $0.textState.textInputState().messageTextEntities().isEmpty }) else {
            return nil
        }
        return PollAgentPayload(kind: mode.isQuiz ? "quiz" : "poll", question: textState.string.trimmed, options: filled.map { $0.textState.string.trimmed }, questionLimit: maxRewriteQuestionLength, optionLimit: maxRewriteOptionLength)
    }

    func media(accountPeerId: PeerId) -> TelegramMediaPoll {
        var pollOptions: [TelegramMediaPollOption] = []
        var answers: [Data]?
        for (i, option) in self.options.enumerated() {
            let input = option.textState.trimmed.textInputState()
            guard let identifier = PollDraftOptionRules.optionIdentifier(forPreparedText: input.inputText, index: i) else { continue }
            pollOptions.append(TelegramMediaPollOption(text: input.inputText, entities: input.messageTextEntities(), opaqueIdentifier: identifier, media: option.media?.media, date: nil, addedBy: accountPeerId))
            if option.selected {
                answers = [identifier]
            }
        }

        let solution: TelegramMediaPollResults.Solution?
        if mode.isQuiz && (!self.quizExplanation.string.isEmpty || self.solutionMedia != nil) {
            solution = TelegramMediaPollResults.Solution(text: self.quizExplanation.string, entities: self.quizExplanation.textInputState().messageTextEntities(), media: self.solutionMedia?.media)
        } else {
            solution = nil
        }

        var computedDeadlineTimeout: Int32? = nil
        if limitDuration {
            if let deadlineDate {
                let seconds = Int32(deadlineDate.timeIntervalSince1970 - Date().timeIntervalSince1970)
                if seconds > 0 {
                    computedDeadlineTimeout = seconds
                }
            } else if let deadlineTimeout {
                computedDeadlineTimeout = deadlineTimeout
            }
        }

        let question = textState.trimmed.textInputState()
        let effectiveCountries: [String] = self.limitByCountry ? self.countries : []
        return TelegramMediaPoll(
            pollId: MediaId(namespace: Namespaces.Media.LocalPoll, id: Int64.random(in: .min ... .max)),
            publicity: mode.publicity,
            kind: mode.kind,
            text: question.inputText,
            textEntities: question.messageTextEntities(),
            options: pollOptions,
            correctAnswers: answers,
            results: TelegramMediaPollResults(voters: nil, totalVoters: nil, recentVoters: [], solution: solution, hasUnseenVotes: nil, canViewStats: false),
            isClosed: false,
            deadlineTimeout: computedDeadlineTimeout,
            deadlineDate: limitDuration ? deadlineDate.flatMap({ Int32($0.timeIntervalSince1970) }) : nil,
            pollHash: 0,
            openAnswers: mode.allowsAddingOptions(requested: allowAddingOptions),
            revotingDisabled: !self.allowRevoting,
            shuffleAnswers: self.shuffleOptions,
            hideResultsUntilClose: limitDuration && self.hideResults,
            attachedMedia: self.descriptionMedia?.media,
            restrictToSubscribers: self.restrictToSubscribers,
            countries: effectiveCountries
        )
    }
}
