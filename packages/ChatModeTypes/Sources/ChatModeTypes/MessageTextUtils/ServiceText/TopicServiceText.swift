import Foundation
import TelegramCore
import TelegramUtils

func forumTopicServiceText(
    _ action: TelegramMediaActionType, authorName: String, authoredByAccount: Bool
) -> (text: String, entities: [MessageTextEntity]) {
    let text: String
    var iconFileId: Int64?
    switch action {
    case let .topicCreated(title, _, fileId):
        iconFileId = fileId
        if let fileId {
            text = L.chat.serviceGroupTopicCreatedIcon("~~\(fileId)~~", title)
        } else {
            text = L.chat.serviceGroupTopicCreated(title)
        }
    case let .topicEdited(components):
        switch components.first {
        case let .title(title)?:
            text = authoredByAccount ? L.chat.serviceGroupTopicEditedYouTitle(title) : L.chat.serviceGroupTopicEditedTitle(authorName, title)
        case let .iconFileId(fileId)?:
            iconFileId = fileId
            if let fileId {
                let marker = "~~\(fileId)~~"
                text = authoredByAccount ? L.chat.serviceGroupTopicEditedYouIcon(marker) : L.chat.serviceGroupTopicEditedIcon(authorName, marker)
            } else {
                text = authoredByAccount ? L.chat.serviceGroupTopicEditedYouIconRemoved : L.chat.serviceGroupTopicEditedIconRemoved(authorName)
            }
        case let .isClosed(closed)?:
            if authoredByAccount {
                text = closed ? L.chat.serviceGroupTopicEditedYouPaused : L.chat.serviceGroupTopicEditedYouResumed
            } else {
                text = closed ? L.chat.serviceGroupTopicEditedPaused(authorName) : L.chat.serviceGroupTopicEditedResumed(authorName)
            }
        case let .isHidden(hidden)?:
            if authoredByAccount {
                text = hidden ? L.chat.serviceGroupTopicEditedYouHided : L.chat.serviceGroupTopicEditedYouUnhided
            } else {
                text = hidden ? L.chat.serviceGroupTopicEditedHided(authorName) : L.chat.serviceGroupTopicEditedUnhided(authorName)
            }
        case nil:
            text = authoredByAccount ? L.chat.serviceGroupTopicEditedYouTitle("") : L.chat.serviceGroupTopicEditedTitle(authorName, "")
        }
    default:
        return ("", [])
    }

    guard let iconFileId else { return (text, []) }
    let range = text.nsstring.range(of: "~~\(iconFileId)~~")
    guard range.location != NSNotFound else { return (text, []) }
    return (text, [.init(range: range.lowerBound..<range.upperBound, type: .CustomEmoji(stickerPack: nil, fileId: iconFileId))])
}
