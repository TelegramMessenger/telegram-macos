import Foundation
import CoreGraphics
import TelegramCore
import Postbox
import TelegramTheme
import InputView
import FoundationUtils
import Strings

private let maxTextLength: Int32 = 255
private let maxOptionLength: Int32 = 100

public enum NewPollSource {
    case new
    case addOption(messageId: MessageId, existingOptions: [String])
}

enum NewPollMedia: Equatable {
    case file(path: String, thumbnail: CGImage?, media: Media)
    case sticker(TelegramMediaFile, thumbnail: CGImage?)
    case cloud(Media, thumbnail: CGImage?)
    case location(TelegramMediaMap, thumbnail: CGImage?)

    static func == (lhs: NewPollMedia, rhs: NewPollMedia) -> Bool {
        switch (lhs, rhs) {
        case let (.file(lPath, _, lMedia), .file(rPath, _, rMedia)):
            return lMedia.isEqual(to: rMedia) && lPath == rPath
        case let (.sticker(lFile, _), .sticker(rFile, _)):
            return lFile.isEqual(to: rFile)
        case let (.cloud(lMedia, _), .cloud(rMedia, _)):
            return lMedia.isEqual(to: rMedia)
        case let (.location(lMap, lThumb), .location(rMap, rThumb)):
            return lMap == rMap && (lThumb != nil) == (rThumb != nil)
        default:
            return false
        }
    }

    var thumbnail: CGImage? {
        switch self {
        case let .file(_, thumbnail, _):
            return thumbnail
        case let .sticker(_, thumbnail):
            return thumbnail
        case let .cloud(_, thumbnail):
            return thumbnail
        case let .location(_, thumbnail):
            return thumbnail
        }
    }

    var media: Media {
        switch self {
        case let .file(_, _, media):
            return media
        case let .sticker(file, _):
            return file
        case let .cloud(media, _):
            return media
        case let .location(map, _):
            return map
        }
    }
}

struct NewPollOption: Equatable {
    let identifier: String
    let textState: Updated_ChatTextInputState
    let selected: Bool
    let media: NewPollMedia?

    init(identifier: String, textState: Updated_ChatTextInputState, selected: Bool, media: NewPollMedia? = nil) {
        self.identifier = identifier
        self.textState = textState
        self.selected = selected
        self.media = media
    }

    var text: String {
        return textState.string
    }

    func withUpdatedText(_ textState: Updated_ChatTextInputState) -> NewPollOption {
        return NewPollOption(identifier: self.identifier, textState: textState, selected: self.selected, media: self.media)
    }
}

enum NewPollMode: Equatable {
    case normal(anonymous: Bool)
    case quiz(anonymous: Bool)
    case multiple(anonymous: Bool)

    var isAnonymous: Bool {
        switch self {
        case let .normal(anonymous), let .quiz(anonymous), let .multiple(anonymous):
            return anonymous
        }
    }

    var isQuiz: Bool {
        if case .quiz = self { return true }
        return false
    }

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
    var quizExplanation: Updated_ChatTextInputState
    var textState: Updated_ChatTextInputState
    var descriptionState: Updated_ChatTextInputState
    var descriptionMedia: NewPollMedia?
    var solutionMedia: NewPollMedia?
    var allowAddingOptions: Bool
    var allowRevoting: Bool
    var shuffleOptions: Bool
    var limitDuration: Bool
    var deadlineTimeout: Int32?
    var deadlineDate: Date?
    var hideResults: Bool
    var restrictToSubscribers: Bool = false
    var limitByCountry: Bool = false
    var countries: [String] = []

    init(options: [NewPollOption], mode: NewPollMode, quizExplanation: Updated_ChatTextInputState = .init(), textState: Updated_ChatTextInputState, descriptionState: Updated_ChatTextInputState = .init(), descriptionMedia: NewPollMedia? = nil, solutionMedia: NewPollMedia? = nil, allowAddingOptions: Bool = false, allowRevoting: Bool = false, shuffleOptions: Bool = false, limitDuration: Bool = false, deadlineTimeout: Int32? = nil, deadlineDate: Date? = nil, hideResults: Bool = false, restrictToSubscribers: Bool = false, limitByCountry: Bool = false, countries: [String] = []) {
        self.options = options
        self.mode = mode
        self.quizExplanation = quizExplanation
        self.textState = textState
        self.descriptionState = descriptionState
        self.descriptionMedia = descriptionMedia
        self.solutionMedia = solutionMedia
        self.allowAddingOptions = allowAddingOptions
        self.allowRevoting = allowRevoting
        self.shuffleOptions = shuffleOptions
        self.limitDuration = limitDuration
        self.deadlineTimeout = deadlineTimeout
        self.deadlineDate = deadlineDate
        self.hideResults = hideResults
        self.restrictToSubscribers = restrictToSubscribers
        self.limitByCountry = limitByCountry
        self.countries = countries
    }

    func forSending(isPremium: Bool) -> NewPollState {
        if isPremium {
            return self
        }
        var state = self
        state.textState = pollTextInputForSending(textState.textInputState(), isPremium: isPremium).textInputState()
        state.descriptionState = pollTextInputForSending(descriptionState.textInputState(), isPremium: isPremium).textInputState()
        state.quizExplanation = pollTextInputForSending(quizExplanation.textInputState(), isPremium: isPremium).textInputState()
        state.options = options.map { option in
            return option.withUpdatedText(pollTextInputForSending(option.textState.textInputState(), isPremium: isPremium).textInputState())
        }
        return state
    }

    func addedOption(existingOptionCount: Int, accountPeerId: PeerId, timestamp: Int32, isPremium: Bool) -> TelegramMediaPollOption? {
        guard let option = options.first else {
            return nil
        }
        let input = pollTextInputForSending(option.textState.textInputState(), isPremium: isPremium).textInputState().trimmed.textInputState()
        let text = input.inputText
        if text.isEmpty {
            return nil
        }
        let opaqueIdentifier = "\(existingOptionCount)".data(using: .utf8) ?? Data()
        return TelegramMediaPollOption(text: text, entities: input.messageTextEntities(), opaqueIdentifier: opaqueIdentifier, media: option.media?.media, date: timestamp, addedBy: accountPeerId)
    }

    var title: String {
        return textState.string
    }

    var agentPayload: PollAgentPayload? {
        guard textState.textInputState().messageTextEntities().isEmpty else {
            return nil
        }
        let filled = options.filter { !$0.text.trimmed.isEmpty }
        guard filled.allSatisfy({ $0.textState.textInputState().messageTextEntities().isEmpty }) else {
            return nil
        }
        return PollAgentPayload(kind: mode.isQuiz ? "quiz" : "poll", question: title.trimmed, options: filled.map { $0.text.trimmed }, questionLimit: Int(maxTextLength), optionLimit: Int(maxOptionLength))
    }

    func media(accountPeerId: PeerId) -> TelegramMediaPoll {
        var pollOptions: [TelegramMediaPollOption] = []
        var answers: [Data]?
        for (i, option) in self.options.enumerated() {
            let input = option.textState.trimmed.textInputState()
            if !input.inputText.isEmpty {
                pollOptions.append(TelegramMediaPollOption(text: input.inputText, entities: input.messageTextEntities(), opaqueIdentifier: "\(i)".data(using: .utf8)!, media: option.media?.media, date: nil, addedBy: accountPeerId))
                if option.selected {
                    answers = [pollOptions.last!.opaqueIdentifier]
                }
            }
        }

        let solution: TelegramMediaPollResults.Solution?
        if !self.quizExplanation.string.isEmpty {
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
            pollId: MediaId(namespace: Namespaces.Media.LocalPoll, id: arc4random64()),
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
            openAnswers: self.allowAddingOptions && !mode.isAnonymous,
            revotingDisabled: !self.allowRevoting,
            shuffleAnswers: self.shuffleOptions,
            hideResultsUntilClose: limitDuration && self.hideResults,
            attachedMedia: self.descriptionMedia?.media,
            restrictToSubscribers: self.restrictToSubscribers,
            countries: effectiveCountries
        )
    }
}
