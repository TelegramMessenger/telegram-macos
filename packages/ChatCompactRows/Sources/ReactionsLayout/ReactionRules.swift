import Foundation
import LoomCore
import LoomUI

public struct ReactionMetrics {
    public let reactionSize: CGSize
    public let avatarSize: CGSize
    public let insetOuter: CGFloat
    public let insetInner: CGFloat

    public static let standard = ReactionMetrics(reactionSize: CGSize(width: 16, height: 16), avatarSize: CGSize(width: 20, height: 20), insetOuter: 10, insetInner: 5)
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
        let facts: Value = ["width": .double(width), "gap": .double(metrics.insetInner), "edge": .double(metrics.insetOuter),
                            "icon": .double(metrics.reactionSize.width), "height": .double(metrics.reactionSize.height + 2 * metrics.insetInner)]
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
