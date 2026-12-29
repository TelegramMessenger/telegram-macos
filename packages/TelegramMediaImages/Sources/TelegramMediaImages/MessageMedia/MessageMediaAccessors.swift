import TelegramCore

public extension EngineRawMessage {
    var anyMedia: EngineRawMedia? {
        switch media.first {
        case let invoice as TelegramMediaInvoice:
            if case let .full(media)? = invoice.extendedMedia { return media }
        case let action as TelegramMediaAction:
            switch action.action {
            case let .suggestedProfilePhoto(image), let .photoUpdated(image): return image
            default: break
            }
        case let story as TelegramMediaStory:
            if case let .item(item)? = associatedStories[story.storyId]?.get(Stories.StoredItem.self) { return item.media }
        default: break
        }
        return media.first
    }
}
