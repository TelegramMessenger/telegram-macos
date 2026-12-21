import Foundation
import CoreGraphics

enum EntertainmentWindowedPanels {
    static let defaultsKey = "EntertainmentWindowedPanels"
    static let releaseGrace: Double = 8
    static let isEnabled: Bool = {
        let defaults = UserDefaults.standard
        return defaults.object(forKey: defaultsKey) != nil && defaults.bool(forKey: defaultsKey)
    }()
}

struct PanelSkeletonLayout: Equatable {
    private(set) var minY: [CGFloat] = []
    private(set) var maxY: [CGFloat] = []

    init() {
    }

    init(groups: [(minY: CGFloat, maxY: CGFloat)]) {
        self.minY = groups.map(\.minY)
        self.maxY = groups.map(\.maxY)
    }

    var count: Int {
        return self.minY.count
    }
}

final class PanelLockedUpdate {
    private let lock = NSRecursiveLock()

    func perform<T>(_ f: () -> T) -> T {
        self.lock.lock()
        defer {
            self.lock.unlock()
        }
        return f()
    }
}

struct PanelWindowFetchGate {
    private(set) var isInFlight: Bool = false

    mutating func begin() -> Bool {
        guard !isInFlight else { return false }
        isInFlight = true
        return true
    }

    mutating func reset() {
        isInFlight = false
    }
}

struct PanelWindowSliceState: Equatable {
    var token: Int
    var limit: Int?

    func satisfies(token: Int, want: Int?) -> Bool {
        guard self.token == token else {
            return false
        }
        guard let limit = self.limit else {
            return true
        }
        guard let want else {
            return false
        }
        return limit >= want
    }
}

enum PanelWindowContent {
    static func accepts(incoming: (token: Int, version: Int), current: (token: Int, version: Int)?, packToken: Int?) -> Bool {
        guard let packToken, packToken == incoming.token else { return false }
        if let current, current.token == incoming.token, current.version > incoming.version { return false }
        return true
    }

    static func appliesInitial(token: Int, applied: Int) -> Bool {
        token != 0 && token != applied
    }
}
