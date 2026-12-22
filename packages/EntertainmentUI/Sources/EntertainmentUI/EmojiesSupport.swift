import Foundation
import LoomCore
import TelegramCore
import TelegramTheme

enum EmojiSegment: Int64, Comparable {
    case Recent = 0
    case People = 1
    case AnimalsAndNature = 2
    case FoodAndDrink = 3
    case ActivityAndSport = 4
    case TravelAndPlaces = 5
    case Objects = 6
    case Symbols = 7
    case Flags = 8

    static let all: [EmojiSegment] = [.People, .AnimalsAndNature, .FoodAndDrink, .ActivityAndSport, .TravelAndPlaces, .Objects, .Symbols, .Flags]

    static func <(lhs: EmojiSegment, rhs: EmojiSegment) -> Bool {
        lhs.rawValue < rhs.rawValue
    }
}

let emojiesInstance: [EmojiSegment: [String]] = {
    assert(!Thread.isMainThread)
    return Dictionary(uniqueKeysWithValues: zip(EmojiSegment.all, EntertainmentUIHooks.shared.emojiPanelCategories()))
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
