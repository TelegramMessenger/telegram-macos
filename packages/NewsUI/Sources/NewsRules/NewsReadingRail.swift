import Foundation

package struct NewsReading {
    package let identity: String
    package let fraction: Double
    package let page: Int?
    package let jumps: Bool
    package let snaps: Bool

    package init(identity: String, fraction: Double, page: Int?, jumps: Bool, snaps: Bool) {
        self.identity = identity
        self.fraction = fraction
        self.page = page
        self.jumps = jumps
        self.snaps = snaps
    }
}

package struct NewsReadingRuns {
    package struct Run {
        package let first: Int
        package let last: Int
        package let top: CGFloat
        package let key: String

        package init(first: Int, last: Int, top: CGFloat, key: String) {
            self.first = first
            self.last = last
            self.top = top
            self.key = key
        }
    }

    package struct Placement {
        package let top: CGFloat
        package let ordinal: Int
        package let follow: CGFloat
    }

    package let version: Int
    private let runs: [Run]
    private let ordinals: [String: Int]
    private let postCount: Int
    private let rowHeight: CGFloat

    package init?(version: Int, runs: [Run], identities: [String?], postCount: Int, rowHeight: CGFloat) {
        guard !runs.isEmpty, postCount > 0 else { return nil }
        self.version = version
        self.runs = runs
        self.postCount = postCount
        self.rowHeight = rowHeight
        var ordinals: [String: Int] = [:]
        ordinals.reserveCapacity(identities.count)
        for (index, identity) in identities.enumerated() {
            if let identity, ordinals[identity] == nil { ordinals[identity] = index }
        }
        self.ordinals = ordinals
    }

    private func run(of ordinal: Int) -> Int? {
        let index = newsPartitionIndex(count: runs.count) { runs[$0].first <= ordinal } - 1
        return index >= 0 && ordinal <= runs[index].last ? index : nil
    }

    package func run(identity: String) -> Run? { ordinals[identity].flatMap(run(of:)).map { runs[$0] } }

    package func placement(_ reading: NewsReading) -> Placement? {
        guard let ordinal = ordinals[reading.identity], let run = run(of: ordinal) else { return nil }
        let clamped = CGFloat(min(1, max(0, reading.fraction)))
        let position = CGFloat(ordinal) + clamped
        let first = CGFloat(runs[run].first)
        let next = run + 1 < runs.count ? CGFloat(runs[run + 1].first) : CGFloat(postCount)
        let t = next > first ? min(1, max(0, (position - first) / (next - first))) : 0
        let top = runs[run].top
        let nextTop = run + 1 < runs.count ? runs[run + 1].top : top + rowHeight
        return Placement(top: top, ordinal: ordinal, follow: top + t * (nextTop - top))
    }
}

package struct NewsReadingViewport {
    package static let pillInset: CGFloat = 4
    private static let pillHeight: CGFloat = 46
    private static let followAnchor: CGFloat = 0.4

    private let top: CGFloat
    private let bottom: CGFloat
    private let limit: CGFloat

    package init?(offset: CGFloat, height: CGFloat, topInset: CGFloat, bottomInset: CGFloat, contentHeight: CGFloat) {
        let shown = height - topInset - bottomInset
        guard shown > 0 else { return nil }
        top = offset
        bottom = offset + shown
        limit = max(0, contentHeight - height)
    }

    package func followOffset(_ placement: NewsReadingRuns.Placement) -> CGFloat {
        min(max(0, placement.follow + Self.pillHeight / 2 - (bottom - top) * Self.followAnchor), limit)
    }

    package func edge(_ placement: NewsReadingRuns.Placement) -> NewsReadingEdge? {
        let middle = placement.top + Self.pillHeight / 2
        return middle < top ? .above : middle > bottom ? .below : nil
    }
}

package enum NewsReadingEdge: String { case above, below }

package struct NewsReadingTabs {
    package private(set) var isPending = true
    private var pending: Int?
    private var shown: Int?
    private var offsets: [Int: CGFloat] = [:]
    private var usedSaved = false

    package init() {}

    package mutating func expect() { isPending = true }

    package mutating func forget() {
        isPending = true
        pending = nil
    }

    package mutating func willSwitch(to tab: Int, offset: CGFloat?) {
        if !isPending, let shown, shown != tab, let offset { offsets[shown] = offset }
        if pending != tab { usedSaved = false }
        pending = tab
        isPending = true
    }

    package func waits(on tab: Int) -> Bool { pending.map { $0 != tab } ?? false }

    package mutating func savedOffset(on tab: Int) -> CGFloat? {
        guard pending != nil, !usedSaved else { return nil }
        usedSaved = true
        return offsets[tab] ?? 0
    }

    package mutating func placed(on tab: Int) {
        isPending = false
        usedSaved = false
        pending = nil
        shown = tab
    }
}

package struct NewsReadingRelay {
    package enum Follow { case none, jump, glide }
    package static let jumpDuration: Double = 0.25
    private var jumpsUntil: TimeInterval = 0
    package var sent: NewsReading?

    package init() {}

    package func snaps(_ reading: NewsReading?) -> Bool { reading?.identity != sent?.identity || sent?.snaps != true }

    package mutating func take(_ reading: NewsReading, at now: TimeInterval) -> (sends: Bool, follow: Follow) {
        let sends = reading.jumps || reading.identity != sent?.identity || (now >= jumpsUntil && reading.fraction != sent?.fraction)
        if reading.jumps { jumpsUntil = now + Self.jumpDuration }
        return (sends, reading.jumps ? .jump : now >= jumpsUntil ? .glide : .none)
    }
}
