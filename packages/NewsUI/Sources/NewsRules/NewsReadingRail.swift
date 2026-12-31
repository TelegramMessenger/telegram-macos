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
    package private(set) var jumpsUntil: TimeInterval = 0
    package var sent: NewsReading?

    package init() {}

    package func snaps(_ reading: NewsReading?) -> Bool { reading?.identity != sent?.identity || sent?.snaps != true }

    package mutating func take(_ reading: NewsReading, at now: TimeInterval) -> (sends: Bool, follow: Follow) {
        let sends = reading.jumps || reading.identity != sent?.identity || (now >= jumpsUntil && reading.fraction != sent?.fraction)
        if reading.jumps { jumpsUntil = now + Self.jumpDuration }
        return (sends, reading.jumps ? .jump : now >= jumpsUntil ? .glide : .none)
    }
}
