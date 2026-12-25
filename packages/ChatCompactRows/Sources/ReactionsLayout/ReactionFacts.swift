import Foundation

public enum ReactionsMode {
    case full
    case tag
}

public struct ReactionFacts<ID: Equatable> {
    public enum Kind {
        case builtin
        case custom
        case stars
    }

    public let id: ID
    public let kind: Kind
    public let isEmpty: Bool
    public let count: Int32
    public let chosenOrder: Int?

    public init(id: ID, kind: Kind, isEmpty: Bool, count: Int32, chosenOrder: Int?) {
        self.id = id
        self.kind = kind
        self.isEmpty = isEmpty
        self.count = count
        self.chosenOrder = chosenOrder
    }

    public var isSelected: Bool { chosenOrder != nil }

    public func artwork<Item>(in items: [Item], id value: (Item) -> ID) -> Item? {
        items.first { value($0) == id || isEmpty }
    }
}

public struct ReactionAudience<ID: Equatable, Peer> {
    private let mode: ReactionsMode
    private let isDirect: Bool
    private let own: Peer?
    private let partner: Peer?
    private let recent: [(reaction: ID, peer: Peer)]?

    public init(mode: ReactionsMode, isDirect: Bool, isChannel: Bool, own: @autoclosure () -> Peer?, partner: Peer?, counts: [Int32],
                recent: @autoclosure () -> [(reaction: ID, peer: Peer)]) {
        self.mode = mode
        self.isDirect = isDirect
        self.own = mode == .full && isDirect ? own() : nil
        self.partner = partner
        self.recent = mode == .full && !isDirect && !isChannel && counts.reduce(0, +) <= 3 ? recent() : nil
    }

    public func avatars(_ reaction: ReactionFacts<ID>) -> [Peer] {
        var result: [Peer] = []
        if mode == .full && isDirect {
            if reaction.isSelected, let own {
                result.append(own)
            }
            if (!reaction.isSelected || reaction.count > 1), let partner {
                result.append(partner)
            }
        } else if let recent {
            let peers = recent.compactMap { $0.reaction == reaction.id ? $0.peer : nil }
            if peers.count >= reaction.count { result = peers }
        }
        return result
    }
}
