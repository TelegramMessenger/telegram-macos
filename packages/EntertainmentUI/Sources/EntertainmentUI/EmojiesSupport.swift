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

extension EmojiSearchCategories {
    func pickerRows(_ media: (Int64) -> String? = { _ in nil }) -> Value {
        .list(groups.map { group in
            ["id": .string(String(group.id)), "media": media(group.id).map(Value.string) ?? .null, "title": .string(group.title), "identifiers": .list(group.identifiers.map(Value.string)),
             "greeting": .bool(group.kind == .greeting), "premium": .bool(group.kind == .premium)]
        })
    }
}
