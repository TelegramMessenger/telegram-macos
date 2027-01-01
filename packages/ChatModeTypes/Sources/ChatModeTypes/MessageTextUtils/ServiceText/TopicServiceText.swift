import Foundation
import Localization
import TelegramCore

func forumTopicServiceText(
    _ action: TelegramMediaActionType, authorName: String, authoredByAccount: Bool
) -> (text: String, entities: [MessageTextEntity]) {
    func withIcon(_ id: Int64, beside name: String, _ format: (String) -> String) -> (String, [MessageTextEntity]) {
        let marker = "~~\(id)~~"
        let token = name == marker ? "\u{fffc}" : marker
        let recorder = LocalizedTextRecorder(value: token, dropsMarks: true)
        let text = LocalizedArguments.record(recorder) { format(token) }
        guard let range = recorder.range(in: text) else { return (text, []) }
        let result = token == marker ? text : format(marker)
        let entity = MessageTextEntity(range: range.location..<(range.location + marker.utf16.count), type: .CustomEmoji(stickerPack: nil, fileId: id))
        return (result, [entity])
    }

    let text: String
    switch action {
    case let .topicCreated(title, _, fileId):
        if let fileId { return withIcon(fileId, beside: title) { L.chat.serviceGroupTopicCreatedIcon($0, title) } }
        text = L.chat.serviceGroupTopicCreated(title)
    case let .topicEdited(components):
        switch components.first ?? .title("") {
        case let .title(title):
            text = authoredByAccount ? L.chat.serviceGroupTopicEditedYouTitle(title) : L.chat.serviceGroupTopicEditedTitle(authorName, title)
        case let .iconFileId(fileId):
            if let fileId {
                return withIcon(fileId, beside: authorName) { authoredByAccount ? L.chat.serviceGroupTopicEditedYouIcon($0) : L.chat.serviceGroupTopicEditedIcon(authorName, $0) }
            }
            text = authoredByAccount ? L.chat.serviceGroupTopicEditedYouIconRemoved : L.chat.serviceGroupTopicEditedIconRemoved(authorName)
        case let .isClosed(closed):
            text = authoredByAccount ? (closed ? L.chat.serviceGroupTopicEditedYouPaused : L.chat.serviceGroupTopicEditedYouResumed)
                : (closed ? L.chat.serviceGroupTopicEditedPaused(authorName) : L.chat.serviceGroupTopicEditedResumed(authorName))
        case let .isHidden(hidden):
            text = authoredByAccount ? (hidden ? L.chat.serviceGroupTopicEditedYouHided : L.chat.serviceGroupTopicEditedYouUnhided)
                : (hidden ? L.chat.serviceGroupTopicEditedHided(authorName) : L.chat.serviceGroupTopicEditedUnhided(authorName))
        }
    default:
        return ("", [])
    }
    return (text, [])
}
