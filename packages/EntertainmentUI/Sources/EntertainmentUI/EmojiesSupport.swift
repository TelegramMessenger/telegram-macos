import Foundation
import LoomCore
import TelegramCore
import TelegramHelpers
import TelegramTheme

let emojiesInstance: [Int: [String]] = {
    assert(!Thread.isMainThread)
    return Dictionary(uniqueKeysWithValues: zip(1...8, EmojiPanelStore.shared.panel().categories))
}()

public enum EmojiesControllerMode: String {
    case emoji
    case status
    case reactions
    case quickReaction
    case selectAvatar
    case forumTopic
    case backgroundIcon
    case stories
    case channelReactions
    case defaultTags
    case messageEffects
}

extension EmojiSearchCategories.Group {
    private static let categoryArtwork: [String: KeyPath<TelegramPresentationTheme, LoomPixelImage>] = [
        "love": \.icons[.msg_emoji_heart],
        "approval": \.icons[.msg_emoji_like],
        "disapproval": \.icons[.msg_emoji_dislike],
        "cheers": \.icons[.msg_emoji_party],
        "laughter": \.icons[.msg_emoji_haha],
        "astonishment": \.icons[.msg_emoji_omg],
        "sadness": \.icons[.msg_emoji_sad],
        "anger": \.icons[.msg_emoji_angry],
        "neutral": \.icons[.msg_emoji_neutral],
        "doubt": \.icons[.msg_emoji_what],
        "silly": \.icons[.msg_emoji_tongue],
        "hi": \.icons[.msg_emoji_hi2],
        "dnd": \.icons[.msg_emoji_busy],
        "work / on call": \.icons[.msg_emoji_work],
        "eat": \.icons[.msg_emoji_food],
        "away / bath": \.icons[.msg_emoji_bath],
        "sleep": \.icons[.msg_emoji_sleep],
        "travel & vacation": \.icons[.msg_emoji_vacation],
        "activities": \.icons[.msg_emoji_activities],
        "home": \.icons[.msg_emoji_home],
        "premium": \.icons[.msg_emoji_premium],
    ]

    func categoryIcon(theme presentation: TelegramPresentationTheme = theme) -> LoomPixelImage? {
        Self.categoryArtwork[title.lowercased()].map { presentation[keyPath: $0] }
    }
}
