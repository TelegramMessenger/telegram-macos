import AppKit

public struct ItemCollectionId: Codable, Equatable {}
public struct TelegramMediaFile: Codable, Equatable {
    public struct Id: Codable, Equatable { let id: Int64 }
    let fileId: Id
    init(_ id: Int64) { fileId = Id(id: id) }
    func _parse() -> Self { self }
}

enum MessageReaction {
    enum Reaction: Equatable {
        case builtin(String), custom(Int64), stars
        var string: String {
            if case let .builtin(text) = self { return text }
            return ""
        }
    }
}

enum PeerAllowedReactions: Equatable {
    case empty, all, limited([MessageReaction.Reaction])
}

struct AvailableReactions {
    struct Reaction {
        let value: MessageReaction.Reaction
        let activateAnimation: TelegramMediaFile

        init(_ value: MessageReaction.Reaction, _ id: Int64) {
            self.value = value
            activateAnimation = TelegramMediaFile(id)
        }
    }
    let reactions: [Reaction]
}

enum LocalAnimatedSticker {
    case premium_reaction_6
    var file: TelegramMediaFile { TelegramMediaFile(90) }
}

enum TextInputAttributes {
    static let customEmoji = NSAttributedString.Key("customEmoji")
}

extension NSAttributedString {
    var range: NSRange { NSRange(location: 0, length: length) }
}

enum ChatTextInputAttribute: Comparable {
    case animated(Range<Int>, String, Int64, TelegramMediaFile?, ItemCollectionId?)

    static func < (lhs: Self, rhs: Self) -> Bool {
        switch (lhs, rhs) {
        case let (.animated(left, _, _, _, _), .animated(right, _, _, _, _)):
            return left.lowerBound < right.lowerBound
        }
    }
}

func chatTextAttributes(from draft: NSAttributedString) -> [ChatTextInputAttribute] {
    var attributes: [ChatTextInputAttribute] = []
    draft.enumerateAttributes(in: draft.range) { fields, range, _ in
        if let emoji = fields[TextInputAttributes.customEmoji] as? TextInputTextCustomEmojiAttribute {
            attributes.append(.animated(range.location..<NSMaxRange(range), emoji.emoji, emoji.fileId, emoji.file, emoji.collectionId))
        }
    }
    return attributes
}
