import Foundation
import LoomApp

public struct ReactionMetrics {
    public let reactionSize: CGSize
    public let avatarSize: CGSize
    public let leading, trailing, padding: CGFloat
    public let counterGap, gap: CGFloat
    public let avatarStep: CGFloat?

    public static let standard = ReactionMetrics { _ in nil }

    public init(_ value: (String) -> CGFloat?) {
        let icon = value("reactionIcon") ?? 16
        reactionSize = CGSize(width: icon, height: icon)
        avatarSize = CGSize(width: 20, height: 20)
        leading = value("reactionLeading") ?? 10
        trailing = value("reactionTrailing") ?? leading
        padding = value("reactionPadding") ?? 5
        counterGap = value("reactionCounterGap") ?? 5
        gap = value("reactionGap") ?? 5
        avatarStep = value("reactionAvatarStep")
    }

    public func contentGap(avatars: Bool) -> CGFloat { avatars && avatarStep != nil ? 1 : counterGap }
}

public struct ReactionChip {
    let facts: Value

    public init<ID>(_ reaction: ReactionFacts<ID>, textWidth: CGFloat?, avatars: Int, mode: ReactionsMode) {
        facts = ["text": textWidth.map { .double($0) } ?? .null, "avatars": .int(avatars),
                 "builtin": .bool(reaction.kind == .builtin), "tag": .bool(mode == .tag), "empty": .bool(reaction.isEmpty)]
    }
}

public struct ReactionRows {
    public let frames: [CGRect]
    public let size: CGSize
    public let oneLine: Bool

    public static let unmeasured = ReactionRows(frames: [], size: .zero, oneLine: false)

    public var lastLineSize: CGSize {
        guard let last = frames.last else { return .zero }
        return CGSize(width: last.maxX, height: last.height)
    }
}

public struct ReactionRules {
    private let decide: (String, [Value]) -> Value?

    public init(_ decide: @escaping (String, [Value]) -> Value?) { self.decide = decide }

    public func order<ID>(_ reactions: [ReactionFacts<ID>]) -> [Int] {
        guard reactions.count > 1 else { return Array(reactions.indices) }
        let facts: [Value] = reactions.enumerated().map { index, reaction in
            ["index": .int(index), "stars": .bool(reaction.kind == .stars), "count": .int(Int(reaction.count)),
             "order": reaction.chosenOrder.map { .int($0) } ?? .null]
        }
        guard let indices = decide("order", [.list(facts)])?.asList?.compactMap(\.asInt),
              indices.count == reactions.count, Set(indices) == Set(reactions.indices) else { return Array(reactions.indices) }
        return indices
    }

    public func rows(_ chips: [ReactionChip], metrics: ReactionMetrics, width: CGFloat) -> ReactionRows? {
        let facts: Value = ["width": .double(width), "gap": .double(metrics.gap), "edge": .double(metrics.leading), "trailing": .double(metrics.trailing),
                            "counter": .double(metrics.counterGap), "avatar": metrics.avatarStep.map { .double($0) } ?? .null,
                            "icon": .double(metrics.reactionSize.width), "height": .double(metrics.reactionSize.height + 2 * metrics.padding)]
        guard case let .record(plan)? = decide("measure", [.list(chips.map(\.facts)), facts]),
              case let .list(frames)? = plan["frames"], frames.count == chips.count else { return nil }
        return ReactionRows(frames: frames.map { Self.rect($0) ?? .zero },
                            size: CGSize(width: plan["w"]?.asFiniteDouble ?? 0, height: plan["h"]?.asFiniteDouble ?? 0),
                            oneLine: plan["oneLine"]?.isTruthy == true)
    }

    private static func rect(_ value: Value) -> CGRect? {
        guard case let .record(frame) = value, let x = frame["x"]?.asFiniteDouble, let y = frame["y"]?.asFiniteDouble,
              let w = frame["w"]?.asFiniteDouble, let h = frame["h"]?.asFiniteDouble else { return nil }
        return CGRect(x: x, y: y, width: w, height: h)
    }
}
