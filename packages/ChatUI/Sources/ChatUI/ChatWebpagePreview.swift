import Cocoa
import Postbox
import TelegramCore
import TelegramMediaUtils

struct ChatWebpagePreview {
    let content: TelegramMediaWebpageLoadedContent
    let forceArticle: Bool
    let uniqueGift: StarGift.UniqueGift?
    let hasStory: Bool

    init(_ loaded: TelegramMediaWebpageLoadedContent, message: Message) {
        let lockdownRestricted = LockdownContentPolicy.restricts(message)
        var content = lockdownRestricted ? loaded.withoutMedia : loaded
        var forceArticle = lockdownRestricted
        if !lockdownRestricted, let instantPage = content.instantPage?._parse(), instantPage.blocks.count == 3 {
            switch instantPage.blocks[2] {
            case .collage, .slideshow:
                forceArticle = true
            default:
                break
            }
        }
        if content.type == "telegram_background" {
            forceArticle = true
        }
        if let story = content.story, let media = message.associatedStories[story.storyId]?.get(Stories.StoredItem.self), case let .item(item) = media {
            if let image = item.media as? TelegramMediaImage {
                content = content.withUpdatedImage(image)
            } else if let file = item.media as? TelegramMediaFile {
                content = content.withUpdatedFile(file)
            }
        }
        var uniqueGift: StarGift.UniqueGift?
        for attribute in content.attributes {
            if case let .starGift(gift) = attribute, case let .unique(unique) = gift.gift {
                uniqueGift = unique
            }
        }
        self.content = content
        self.forceArticle = forceArticle
        self.uniqueGift = uniqueGift
        self.hasStory = content.story != nil
    }

    enum Kind {
        case article
        case media
    }

    var kind: Kind? {
        if (content.file == nil || forceArticle), !hasStory, uniqueGift == nil {
            return .article
        }
        if content.file != nil || content.image != nil || uniqueGift != nil {
            return .media
        }
        return nil
    }
}
