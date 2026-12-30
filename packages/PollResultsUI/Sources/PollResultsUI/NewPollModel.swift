import Foundation
import TelegramCore
import InputView
import LoomCore
import Strings
import PollDraftRules

private let maxRewriteQuestionLength = 255
private let maxRewriteOptionLength = 100

struct NewPollMedia: Equatable {
    let media: EngineRawMedia
    var hasThumbnail = false

    static func == (lhs: NewPollMedia, rhs: NewPollMedia) -> Bool {
        lhs.media.isEqual(to: rhs.media) && lhs.hasThumbnail == rhs.hasThumbnail
    }
}

struct KeptPoll {
    struct PickedFile: Codable, Equatable {
        let path: String
        let isFile: Bool
    }

    static let fieldNames = [
        "question", "questionEntities", "description", "descriptionEntities", "explanation", "explanationEntities",
        "options", "nextOptionId", "rightAnswer", "beforeQuiz", "mode", "isAnonymous", "allowAddingOptions", "allowRevoting", "shuffleOptions",
        "limitDuration", "deadlineTimeout", "deadlineDate", "hideResults", "restrictToSubscribers", "limitByCountry", "countries",
    ]

    let fields: LoomRecord
    let media: [String: EngineRawMedia]
    let files: [String: PickedFile]

    var encoded: Data? {
        guard let object = LoomJSON.boundedObject(.record(fields)), let json = try? JSONSerialization.data(withJSONObject: object) else { return nil }
        let encoder = EnginePostboxEncoder()
        encoder.encodeData(json, forKey: "fields")
        encoder.encodeCodable(files, forKey: "files")
        encoder.encodeStringArray(Array(media.keys), forKey: "slots")
        media.forEach { encoder.encodeObject($1, forKey: "media_" + $0) }
        return encoder.makeData()
    }
}

extension KeptPoll {
    init?(_ data: Data) {
        let decoder = EnginePostboxDecoder(buffer: EngineMemoryBuffer(data: data))
        guard let json = decoder.decodeDataForKey("fields"),
              case let .record(fields)? = LoomJSON.decodeUTF8(json, maxBytes: 1 << 20, maxNodes: 1 << 16) else { return nil }
        let slots = decoder.decodeStringArrayForKey("slots").map { ($0, decoder.decodeObjectForKey("media_" + $0) as? EngineRawMedia) }
        self.fields = fields
        media = Dictionary(uniqueKeysWithValues: slots).compactMapValues { $0 }
        files = decoder.decodeCodable([String: PickedFile].self, forKey: "files") ?? [:]
    }
}

struct NewPollOption: Equatable {
    let identifier: String
    var textState: Updated_ChatTextInputState
    let selected: Bool
    private(set) var media: NewPollMedia?
}

struct NewPollState: Equatable {
    var fields: LoomRecord = [:]
    var options: [NewPollOption]
    var quizExplanation: Updated_ChatTextInputState = .init()
    var textState: Updated_ChatTextInputState = .init()
    var descriptionState: Updated_ChatTextInputState = .init()
    var descriptionMedia: NewPollMedia?
    var solutionMedia: NewPollMedia?

    private var isQuiz: Bool {
        fields["mode"]?.asString == "quiz"
    }

    private func flag(_ name: String) -> Bool {
        fields[name]?.isTruthy ?? false
    }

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

    func addedOption(existingOptionCount: Int, accountPeerId: EnginePeer.Id, timestamp: Int32, isPremium: Bool) -> TelegramMediaPollOption? {
        guard let option = options.first else {
            return nil
        }
        let input = pollTextInputForSending(option.textState.textInputState(), isPremium: isPremium).textInputState()
        return preparedOption(option, input: input, index: existingOptionCount, date: timestamp, addedBy: accountPeerId)
    }

    private func preparedOption(_ option: NewPollOption, input: Updated_ChatTextInputState, index: Int, date: Int32?, addedBy: EnginePeer.Id) -> TelegramMediaPollOption? {
        let prepared = input.trimmed.textInputState()
        guard let identifier = PollDraftOptionRules.optionIdentifier(forPreparedText: prepared.inputText, index: index) else {
            return nil
        }
        return TelegramMediaPollOption(text: prepared.inputText, entities: prepared.messageTextEntities(), opaqueIdentifier: identifier, media: option.media?.media, date: date, addedBy: addedBy)
    }

    var agentPayload: PollAgentPayload? {
        let filled = options.filter { !$0.textState.string.trimmed.isEmpty }
        guard textState.textInputState().messageTextEntities().isEmpty,
              filled.allSatisfy({ $0.textState.textInputState().messageTextEntities().isEmpty }) else {
            return nil
        }
        return PollAgentPayload(kind: isQuiz ? "quiz" : "poll", question: textState.string.trimmed, options: filled.map { $0.textState.string.trimmed }, questionLimit: maxRewriteQuestionLength, optionLimit: maxRewriteOptionLength)
    }

    func media(accountPeerId: EnginePeer.Id) -> TelegramMediaPoll {
        var pollOptions: [TelegramMediaPollOption] = []
        var answers: [Data]?
        for (i, option) in self.options.enumerated() {
            guard let prepared = preparedOption(option, input: option.textState, index: i, date: nil, addedBy: accountPeerId) else { continue }
            pollOptions.append(prepared)
            if option.selected {
                answers = [prepared.opaqueIdentifier]
            }
        }

        var solution: TelegramMediaPollResults.Solution?
        if isQuiz && (!self.quizExplanation.string.isEmpty || self.solutionMedia != nil) {
            solution = TelegramMediaPollResults.Solution(text: self.quizExplanation.string, entities: self.quizExplanation.textInputState().messageTextEntities(), media: self.solutionMedia?.media)
        }

        let isAnonymous = fields["isAnonymous"]?.isTruthy ?? true
        let limitDuration = flag("limitDuration")
        let deadline = limitDuration ? fields["deadlineDate"]?.asDouble.map { Date(timeIntervalSince1970: $0) } : nil
        var timeout = limitDuration ? fields["deadlineTimeout"]?.asInt.flatMap(Int32.init(exactly:)) : nil
        if let deadline {
            let seconds = Int32(deadline.timeIntervalSinceNow)
            timeout = seconds > 0 ? seconds : nil
        }

        let question = textState.trimmed.textInputState()
        return TelegramMediaPoll(
            pollId: EngineMedia.Id(namespace: Namespaces.Media.LocalPoll, id: Int64.random(in: .min ... .max)),
            publicity: isAnonymous ? .anonymous : .public,
            kind: isQuiz ? .quiz(multipleAnswers: false) : .poll(multipleAnswers: fields["mode"]?.asString == "multiple"),
            text: question.inputText,
            textEntities: question.messageTextEntities(),
            options: pollOptions,
            correctAnswers: answers,
            results: TelegramMediaPollResults(voters: nil, totalVoters: nil, recentVoters: [], solution: solution, hasUnseenVotes: nil, canViewStats: false),
            isClosed: false,
            deadlineTimeout: timeout,
            deadlineDate: deadline.map { Int32($0.timeIntervalSince1970) },
            pollHash: 0,
            openAnswers: flag("allowAddingOptions") && !isAnonymous,
            revotingDisabled: !flag("allowRevoting"),
            shuffleAnswers: flag("shuffleOptions"),
            hideResultsUntilClose: limitDuration && flag("hideResults"),
            attachedMedia: self.descriptionMedia?.media,
            restrictToSubscribers: flag("restrictToSubscribers"),
            countries: fields["countries"]?.asList?.compactMap(\.asString) ?? []
        )
    }
}
