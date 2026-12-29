import Foundation
import InputView
import LoomCore
import TelegramCore

func pollTextInputForSending(_ state: ChatTextInputState, isPremium: Bool) -> ChatTextInputState {
    if isPremium { return state }
    let attributes = state.attributes.filter { attribute in
        if case let .animated(_, _, fileId, file, _) = attribute {
            guard let file = file, file.fileId == EngineMedia.Id(namespace: Namespaces.Media.CloudFile, id: fileId), file.isCustomEmoji else {
                return false
            }
        }
        return true
    }
    return ChatTextInputState(inputText: state.inputText, selectionRange: state.selectionRange, attributes: attributes).unique(isPremium: false)
}

extension NewPollState {
    init(draft fields: LoomRecord, media: [String: NewPollMedia]) {
        func text(_ name: String) -> Updated_ChatTextInputState { ChatTextRecords.state(fields[name]?.asString ?? "", fields[name + "Entities"]).textInputState() }
        let options = (fields["options"]?.asList ?? []).compactMap { item -> NewPollOption? in
            guard case let .record(option) = item else { return nil }
            let id = option["id"]?.asString ?? ""
            return NewPollOption(identifier: id, textState: ChatTextRecords.state(option["text"]?.asString ?? "", option["entities"]).textInputState(), selected: option["selected"]?.isTruthy ?? false, media: media[id])
        }
        self.init(
            fields: fields,
            options: options,
            quizExplanation: text("explanation"),
            textState: text("question"),
            descriptionState: text("description"),
            descriptionMedia: media["description"],
            solutionMedia: media["solution"]
        )
    }
}
