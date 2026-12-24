import LoomCore
import Postbox
import TelegramCore

public enum ReactionRules {
    public typealias Reaction = MessageReaction.Reaction

    public static let usual = ["👍", "👎", "❤", "🔥", "🥰", "👏", "😁"]
    private static let custom = "custom:", stars = "stars"

    public static func id(_ reaction: Reaction) -> String {
        switch reaction {
        case let .builtin(emoji): return emoji
        case let .custom(file): return custom + String(file)
        case .stars: return stars
        }
    }

    public static func glyph(_ reaction: Reaction) -> String {
        switch reaction {
        case let .builtin(emoji): return emoji == "❤" ? "❤\u{fe0f}" : emoji
        case .custom: return ""
        case .stars: return "⭐"
        }
    }

    public static func reaction(_ id: String) -> Reaction? {
        if id == stars { return .stars }
        guard id.hasPrefix(custom) else { return id.isEmpty ? nil : .builtin(id) }
        return Int64(id.dropFirst(custom.count)).map { .custom($0) }
    }

    public static func ordered(_ reactions: [MessageReaction]) -> [MessageReaction] {
        func weight(_ reaction: MessageReaction) -> Int32 { reaction.count - (reaction.isSelected ? 1 : 0) }
        return reactions.enumerated().sorted { first, second in
            let a = first.element, b = second.element
            if (a.value == .stars) != (b.value == .stars) { return a.value == .stars }
            if weight(a) != weight(b) { return weight(a) > weight(b) }
            if a.isSelected != b.isSelected { return !a.isSelected }
            if let one = a.chosenOrder, let two = b.chosenOrder, one != two { return one < two }
            return first.offset < second.offset
        }.map(\.element)
    }

    public static func toggled(_ reaction: Reaction, in reactions: [MessageReaction], limit: Int) -> [Reaction] {
        let chosen = reactions.filter { $0.isSelected && $0.value != .stars }.sorted { ($0.chosenOrder ?? 0) < ($1.chosenOrder ?? 0) }.map(\.value)
        if chosen.contains(reaction) { return chosen.filter { $0 != reaction } }
        return (chosen + [reaction]).suffix(max(1, limit))
    }

    public static func offered(_ known: AvailableReactions?, settings: PeerReactionSettings?, present: [MessageReaction], isPremium: Bool) -> [Reaction] {
        let common = known.map { $0.reactions.filter { $0.isEnabled && (isPremium || !$0.isPremium) }.map(\.value) } ?? usual.map { .builtin($0) }
        var result: [Reaction]
        switch settings?.allowedReactions {
        case .empty: return []
        case let .limited(allowed): result = allowed
        case .all, nil: result = common
        }
        result.removeAll { $0 == .stars }
        let kinds = present.map(\.value).filter { $0 != .stars }
        if let most = settings?.maxReactionCount, kinds.count >= Int(most) { result = result.filter(kinds.contains) }
        return result
    }

    public static func update(_ reaction: Reaction) -> UpdateMessageReaction {
        switch reaction {
        case let .builtin(emoji): return .builtin(emoji)
        case let .custom(file): return .custom(fileId: file, file: nil)
        case .stars: return .stars
        }
    }

    public static func item(_ reaction: Reaction, isSelected: Bool = false) -> Value {
        ["key": .string(id(reaction)), "emoji": .string(glyph(reaction)), "alt": "", "stars": false, "selected": .bool(isSelected)]
    }
}

public extension MessageReaction.Reaction {
    init(_ content: RecentReactionItem.Content) {
        switch content {
        case let .builtin(emoji): self = .builtin(emoji)
        case let .custom(file): self = .custom(file.fileId.id)
        case .stars: self = .stars
        }
    }
}
