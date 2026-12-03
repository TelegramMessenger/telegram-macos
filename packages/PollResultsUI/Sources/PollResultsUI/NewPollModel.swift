import Cocoa
import TelegramCore
import Postbox
import TGUIKit
import TelegramTheme
import InputView
import InputDataUI
import FoundationUtils
import Strings

private let maxTextLength: Int32 = 255
private let maxOptionLength: Int32 = 100

public enum NewPollSource {
    case new
    case addOption(messageId: MessageId, existingOptions: [String])
}

enum NewPollMedia: Equatable {
    case file(path: String, thumbnail: CGImage?, media: Media?)
    case sticker(TelegramMediaFile, thumbnail: CGImage?)
    case cloud(Media, thumbnail: CGImage?)
    case location(TelegramMediaMap, thumbnail: CGImage?)

    public static func == (lhs: NewPollMedia, rhs: NewPollMedia) -> Bool {
        switch (lhs, rhs) {
        case let (.file(lPath, _, lMedia), .file(rPath, _, rMedia)):
            if let lMedia, let rMedia {
                if !lMedia.isEqual(to: rMedia) {
                    return false
                }
            } else if (lMedia != nil) != (rMedia != nil) {
                return false
            }
            return lPath == rPath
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

    public var thumbnail: CGImage? {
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

    public var media: Media? {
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
    public let identifier: String
    public let textState: Updated_ChatTextInputState
    public let selected: Bool
    public let media: NewPollMedia?

    public init(identifier: String, textState: Updated_ChatTextInputState, selected: Bool, media: NewPollMedia? = nil) {
        self.identifier = identifier
        self.textState = textState
        self.selected = selected
        self.media = media
    }

    public var text: String {
        return textState.inputText.string
    }

    public func withUpdatedText(_ textState: Updated_ChatTextInputState) -> NewPollOption {
        return NewPollOption(identifier: self.identifier, textState: textState, selected: self.selected, media: self.media)
    }

    public func withUpdatedMedia(_ media: NewPollMedia?) -> NewPollOption {
        return NewPollOption(identifier: self.identifier, textState: self.textState, selected: self.selected, media: media)
    }
}

enum NewPollMode: Equatable {
    case normal(anonymous: Bool)
    case quiz(anonymous: Bool)
    case multiple(anonymous: Bool)

    public var isAnonymous: Bool {
        switch self {
        case let .normal(anonymous), let .quiz(anonymous), let .multiple(anonymous):
            return anonymous
        }
    }

    public func withUpdatedIsAnonymous(_ anonymous: Bool) -> NewPollMode {
        switch self {
        case .normal:
            return .normal(anonymous: anonymous)
        case .quiz:
            return .quiz(anonymous: anonymous)
        case .multiple:
            return .multiple(anonymous: anonymous)
        }
    }

    public var isQuiz: Bool {
        if case .quiz = self { return true }
        return false
    }

    public var isMultiple: Bool {
        if case .multiple = self { return true }
        return false
    }

    var publicity: TelegramMediaPollPublicity {
        return isAnonymous ? .anonymous : .public
    }

    public var kind: TelegramMediaPollKind {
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
    private let random: UInt32

    public var options: [NewPollOption]
    public var mode: NewPollMode
    public var isQuiz: Bool?
    public var quizExplanation: NSAttributedString
    public var textState: Updated_ChatTextInputState
    public var descriptionState: Updated_ChatTextInputState
    public var descriptionMedia: NewPollMedia?
    public var solutionMedia: NewPollMedia?
    public var allowAddingOptions: Bool
    public var allowRevoting: Bool
    public var shuffleOptions: Bool
    public var limitDuration: Bool
    public var deadlineTimeout: Int32?
    public var deadlineDate: Date?
    public var hideResults: Bool
    public var uploadingMedia: Set<String>
    public var uploadProgress: [String: Float] = [:]
    public var restrictToSubscribers: Bool = false
    public var limitByCountry: Bool = false
    public var countries: [Country] = []
    public var isAddOption: Bool = false

    public init(options: [NewPollOption], random: UInt32, mode: NewPollMode, isQuiz: Bool?, quizExplanation: NSAttributedString, textState: Updated_ChatTextInputState, descriptionState: Updated_ChatTextInputState = .init(), descriptionMedia: NewPollMedia? = nil, solutionMedia: NewPollMedia? = nil, allowAddingOptions: Bool = false, allowRevoting: Bool = false, shuffleOptions: Bool = false, limitDuration: Bool = false, deadlineTimeout: Int32? = nil, deadlineDate: Date? = nil, hideResults: Bool = false, uploadingMedia: Set<String> = [], restrictToSubscribers: Bool = false, limitByCountry: Bool = false, countries: [Country] = []) {
        self.options = options
        self.random = random
        self.mode = mode
        self.isQuiz = isQuiz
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
        self.uploadingMedia = uploadingMedia
        self.restrictToSubscribers = restrictToSubscribers
        self.limitByCountry = limitByCountry
        self.countries = countries
    }

    private func copy(options: [NewPollOption]? = nil, random: UInt32? = nil, mode: NewPollMode? = nil, quizExplanation: NSAttributedString? = nil, textState: Updated_ChatTextInputState? = nil, descriptionState: Updated_ChatTextInputState? = nil, descriptionMedia: NewPollMedia?? = nil, solutionMedia: NewPollMedia?? = nil, allowAddingOptions: Bool? = nil, allowRevoting: Bool? = nil, shuffleOptions: Bool? = nil, limitDuration: Bool? = nil, deadlineTimeout: Int32?? = nil, deadlineDate: Date?? = nil, hideResults: Bool? = nil, uploadingMedia: Set<String>? = nil, restrictToSubscribers: Bool? = nil, limitByCountry: Bool? = nil, countries: [Country]? = nil) -> NewPollState {
        var state = NewPollState(options: options ?? self.options, random: random ?? self.random, mode: mode ?? self.mode, isQuiz: self.isQuiz, quizExplanation: quizExplanation ?? self.quizExplanation, textState: textState ?? self.textState, descriptionState: descriptionState ?? self.descriptionState, descriptionMedia: descriptionMedia ?? self.descriptionMedia, solutionMedia: solutionMedia ?? self.solutionMedia, allowAddingOptions: allowAddingOptions ?? self.allowAddingOptions, allowRevoting: allowRevoting ?? self.allowRevoting, shuffleOptions: shuffleOptions ?? self.shuffleOptions, limitDuration: limitDuration ?? self.limitDuration, deadlineTimeout: deadlineTimeout ?? self.deadlineTimeout, deadlineDate: deadlineDate ?? self.deadlineDate, hideResults: hideResults ?? self.hideResults, uploadingMedia: uploadingMedia ?? self.uploadingMedia, restrictToSubscribers: restrictToSubscribers ?? self.restrictToSubscribers, limitByCountry: limitByCountry ?? self.limitByCountry, countries: countries ?? self.countries)
        state.isAddOption = self.isAddOption
        state.uploadProgress = self.uploadProgress
        return state
    }

    func forSending(isPremium: Bool) -> NewPollState {
        if isPremium {
            return self
        }
        var state = self
        state.textState = pollTextInputForSending(textState.textInputState(), isPremium: isPremium).textInputState()
        state.descriptionState = pollTextInputForSending(descriptionState.textInputState(), isPremium: isPremium).textInputState()
        state.quizExplanation = pollTextInputForSending(ChatTextInputState(attributedText: quizExplanation, selectionRange: 0 ..< 0), isPremium: isPremium).attributedString()
        state.options = options.map { option in
            return option.withUpdatedText(pollTextInputForSending(option.textState.textInputState(), isPremium: isPremium).textInputState())
        }
        return state
    }

    func addedOption(existingOptionCount: Int, accountPeerId: PeerId, timestamp: Int32, isPremium: Bool) -> TelegramMediaPollOption? {
        guard let option = options.first else {
            return nil
        }
        let input = pollTextInputForSending(option.textState.textInputState(), isPremium: isPremium)
        let text = input.inputText.trimmed
        if text.isEmpty {
            return nil
        }
        let opaqueIdentifier = "\(existingOptionCount)".data(using: .utf8) ?? Data()
        return TelegramMediaPollOption(text: text, entities: input.messageTextEntities(), opaqueIdentifier: opaqueIdentifier, media: option.media?.media, date: timestamp, addedBy: accountPeerId)
    }

    public func withUpdatedMode(_ mode: NewPollMode) -> NewPollState {
        return copy(mode: mode, allowAddingOptions: !mode.isAnonymous && self.allowAddingOptions)
    }

    public func withUpdatedAllowAddingOptions(_ allowAddingOptions: Bool) -> NewPollState {
        return copy(mode: allowAddingOptions ? self.mode.withUpdatedIsAnonymous(false) : self.mode, allowAddingOptions: allowAddingOptions)
    }

    public var title: String {
        return textState.inputText.string
    }

    public var isEnabled: Bool {
        if isAddOption {
            return !(options.last?.text.trimmed.isEmpty ?? true)
        }
        let isEnabled = !title.trimmed.isEmpty && options.filter({ !$0.text.trimmed.isEmpty }).count >= 1
        switch self.mode {
        case .quiz:
            if let option = self.options.first(where: { $0.selected }) {
                if option.text.trimmed.isEmpty {
                    return false
                }
            }
            return isEnabled
        default:
            return isEnabled
        }
    }

    public var shouldShowTooltipForQuiz: Bool {
        return self.mode.isQuiz && !self.options.contains(where: { $0.selected })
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

    func withAgentPayload(_ payload: PollAgentPayload) -> NewPollState {
        var state = self
        state.textState = Updated_ChatTextInputState(inputText: NSAttributedString(string: payload.question))
        var rewritten = payload.options.makeIterator()
        state.options = options.map { option in
            guard !option.text.trimmed.isEmpty, let text = rewritten.next() else {
                return option
            }
            return option.withUpdatedText(Updated_ChatTextInputState(inputText: NSAttributedString(string: text)))
        }
        return state
    }

    private static func resolvedMedia(_ pollMedia: NewPollMedia?) -> Media? {
        guard let pollMedia else { return nil }
        switch pollMedia {
        case let .file(path, _, media):
            if let media {
                return media
            }
            let randomId = Int64.random(in: Int64.min ... Int64.max)
            let mimeType = MIMEType(path)
            let attrs: [TelegramMediaFileAttribute] = [.FileName(fileName: path.nsstring.lastPathComponent)]
            return TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.LocalFile, id: randomId), partialReference: nil, resource: LocalFileReferenceMediaResource(localFilePath: path, randomId: randomId, size: fileSize(path)), previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: mimeType, size: nil, attributes: attrs, alternativeRepresentations: [])
        case let .sticker(file, _):
            return file
        case let .cloud(media, _):
            return media
        case let .location(map, _):
            return map
        }
    }

    public func media(accountPeerId: PeerId) -> TelegramMediaPoll {
        var pollOptions: [TelegramMediaPollOption] = []
        var answers: [Data]?
        for (i, option) in self.options.enumerated() {
            if !option.text.trimmed.isEmpty {
                let optionMedia = Self.resolvedMedia(option.media)
                pollOptions.append(TelegramMediaPollOption(text: option.text.trimmed, entities: option.textState.textInputState().messageTextEntities(), opaqueIdentifier: "\(i)".data(using: .utf8)!, media: optionMedia, date: nil, addedBy: accountPeerId))
                if option.selected {
                    answers = [pollOptions.last!.opaqueIdentifier]
                }
            }
        }

        let solution: TelegramMediaPollResults.Solution?
        if !self.quizExplanation.string.isEmpty {
            let entities = ChatTextInputState(inputText: self.quizExplanation.string, selectionRange: 0 ..< 0, attributes: chatTextAttributes(from: self.quizExplanation))
            solution = TelegramMediaPollResults.Solution(text: self.quizExplanation.string, entities: entities.messageTextEntities(), media: Self.resolvedMedia(self.solutionMedia))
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

        let effectiveCountries: [String] = self.limitByCountry ? self.countries.map { $0.id } : []
        return TelegramMediaPoll(
            pollId: MediaId(namespace: Namespaces.Media.LocalPoll, id: arc4random64()),
            publicity: mode.publicity,
            kind: mode.kind,
            text: title.trimmed,
            textEntities: self.textState.textInputState().messageTextEntities(),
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
            attachedMedia: Self.resolvedMedia(self.descriptionMedia),
            restrictToSubscribers: self.restrictToSubscribers,
            countries: effectiveCountries
        )
    }
}
