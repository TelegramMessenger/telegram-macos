import Foundation
import Cocoa
import TGUIKit
import TelegramCore
import Localization
import TelegramTheme
import EmojiData

public enum EmojiSegment: Int64, Comparable {
    case RecentAnimated = 100
    case Recent = 0
    case People = 1
    case AnimalsAndNature = 2
    case FoodAndDrink = 3
    case ActivityAndSport = 4
    case TravelAndPlaces = 5
    case Objects = 6
    case Symbols = 7
    case Flags = 8

    public var localizedString: String {
        switch self {
        case .RecentAnimated: return L.emoji.recent
        case .Recent: return L.emoji.recentNew
        case .People: return L.emoji.smilesAndPeople
        case .AnimalsAndNature: return L.emoji.animalsAndNature
        case .FoodAndDrink: return L.emoji.foodAndDrink
        case .ActivityAndSport: return L.emoji.activityAndSport
        case .TravelAndPlaces: return L.emoji.travelAndPlaces
        case .Objects: return L.emoji.objects
        case .Symbols: return L.emoji.symbols
        case .Flags: return L.emoji.flags
        }
    }

    public static var all: [EmojiSegment] {
        return [.People, .AnimalsAndNature, .FoodAndDrink, .ActivityAndSport, .TravelAndPlaces, .Objects, .Symbols, .Flags]
    }

    public var hashValue: Int {
        return Int(self.rawValue)
    }
}

public func ==(lhs: EmojiSegment, rhs: EmojiSegment) -> Bool {
    return lhs.rawValue == rhs.rawValue
}

public func <(lhs: EmojiSegment, rhs: EmojiSegment) -> Bool {
    return lhs.rawValue < rhs.rawValue
}

public let emojiesInstance: [EmojiSegment: [String]] = {
    assertNotOnMainThread()
    var local: [EmojiSegment: [String]] = [:]
    for (segment, content) in zip(EmojiSegment.all, EmojiPanelStore.shared.panel().categories) {
        local[segment] = content
    }
    return local
}()

public enum EmojiesControllerMode {
    case emoji
    case status
    case reactions
    case quickReaction
    case selectAvatar
    case forumTopic
    case backgroundIcon
    case stories
    case channelReactions
    case channelStatus
    case defaultTags
    case messageEffects

    public var isTransparent: Bool {
        switch self {
        case .reactions, .defaultTags, .status, .messageEffects:
            return true
        default:
            return false
        }
    }

    public var isFocusSearch: Bool {
        switch self {
        case .reactions, .messageEffects, .defaultTags:
            return true
        default:
            return false
        }
    }
}

public extension MessageReaction.Reaction {
    var emojiString: String {
        switch self {
        case let .builtin(value):
            return value
        default:
            return ""
        }
    }
}

extension EmojiSearchCategories.Group: @retroactive Identifiable, @retroactive Comparable {
    public static func < (lhs: EmojiSearchCategories.Group, rhs: EmojiSearchCategories.Group) -> Bool {
        return false
    }

    public var stableId: AnyHashable {
        return self.id
    }
}

extension EmojiSearchCategories.Group {
    func categoryIcon(theme presentation: TelegramPresentationTheme = theme) -> CGImage? {
        switch self.title.lowercased() {
        case "love":
            return presentation.icons.msg_emoji_heart
        case "approval":
            return presentation.icons.msg_emoji_like
        case "disapproval":
            return presentation.icons.msg_emoji_dislike
        case "cheers":
            return presentation.icons.msg_emoji_party
        case "laughter":
            return presentation.icons.msg_emoji_haha
        case "astonishment":
            return presentation.icons.msg_emoji_omg
        case "sadness":
            return presentation.icons.msg_emoji_sad
        case "anger":
            return presentation.icons.msg_emoji_angry
        case "neutral":
            return presentation.icons.msg_emoji_neutral
        case "doubt":
            return presentation.icons.msg_emoji_what
        case "silly":
            return presentation.icons.msg_emoji_tongue
        case "hi":
            return presentation.icons.msg_emoji_hi2
        case "dnd":
            return presentation.icons.msg_emoji_busy
        case "work / on call":
            return presentation.icons.msg_emoji_work
        case "eat":
            return presentation.icons.msg_emoji_food
        case "away / bath":
            return presentation.icons.msg_emoji_bath
        case "sleep":
            return presentation.icons.msg_emoji_sleep
        case "travel & vacation":
            return presentation.icons.msg_emoji_vacation
        case "activities":
            return presentation.icons.msg_emoji_activities
        case "home":
            return presentation.icons.msg_emoji_home
        case "premium":
            return presentation.icons.msg_emoji_premium
        default:
            return nil
        }
    }
}

func pickerChromeColor(_ enabled: Bool, theme: PresentationTheme) -> NSColor? {
    return enabled && !theme.colors.isDark ? theme.colors.text : nil
}
