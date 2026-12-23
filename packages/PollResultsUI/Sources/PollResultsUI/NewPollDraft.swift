import Foundation
import InputView
import LoomCore
import Postbox
import TelegramCore

func pollTextInputForSending(_ state: ChatTextInputState, isPremium: Bool) -> ChatTextInputState {
    if isPremium { return state }
    let attributes = state.attributes.filter { attribute in
        if case let .animated(_, _, fileId, file, _) = attribute {
            guard let file = file, file.fileId == MediaId(namespace: Namespaces.Media.CloudFile, id: fileId), file.isCustomEmoji else {
                return false
            }
        }
        return true
    }
    return ChatTextInputState(inputText: state.inputText, selectionRange: state.selectionRange, attributes: attributes).unique(isPremium: false)
}

extension NewPollState {
    init(draft: Value, media: [String: NewPollMedia], input: (String, Value?) -> ChatTextInputState) {
        let fields: LoomRecord
        if case let .record(record) = draft { fields = record } else { fields = [:] }
        func text(_ name: String) -> Updated_ChatTextInputState { input(fields[name]?.asString ?? "", fields[name + "Entities"]).textInputState() }
        func flag(_ name: String) -> Bool { fields[name]?.isTruthy ?? false }
        let anonymous = fields["isAnonymous"]?.isTruthy ?? true
        let mode: NewPollMode
        switch fields["mode"]?.asString {
        case "quiz": mode = .quiz(anonymous: anonymous)
        case "multiple": mode = .multiple(anonymous: anonymous)
        default: mode = .normal(anonymous: anonymous)
        }
        let options = (fields["options"]?.asList ?? []).compactMap { item -> NewPollOption? in
            guard case let .record(option) = item else { return nil }
            let id = option["id"]?.asString ?? ""
            return NewPollOption(identifier: id, textState: input(option["text"]?.asString ?? "", option["entities"]).textInputState(), selected: option["selected"]?.isTruthy ?? false, media: media[id])
        }
        self.init(
            options: options,
            mode: mode,
            quizExplanation: text("explanation"),
            textState: text("question"),
            descriptionState: text("description"),
            descriptionMedia: media["description"],
            solutionMedia: media["solution"],
            allowAddingOptions: flag("allowAddingOptions"),
            allowRevoting: flag("allowRevoting"),
            shuffleOptions: flag("shuffleOptions"),
            limitDuration: flag("limitDuration"),
            deadlineTimeout: fields["deadlineTimeout"]?.asInt.flatMap(Int32.init(exactly:)),
            deadlineDate: fields["deadlineDate"]?.asDouble.map { Date(timeIntervalSince1970: $0) },
            hideResults: flag("hideResults"),
            restrictToSubscribers: flag("restrictToSubscribers"),
            limitByCountry: flag("limitByCountry"),
            countries: fields["countries"]?.asList?.compactMap(\.asString) ?? []
        )
    }
}
