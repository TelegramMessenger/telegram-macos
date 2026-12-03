import Foundation

struct GroupCallDredJoinGate: Equatable {
    struct Request: Equatable {
        var wantsJoin: Bool
        var usesStreamPlayer: Bool
        var hasEngine: Bool
        var waitsForWeights: Bool
    }

    enum Decision: Equatable {
        case none
        case join
        case hold(startSettling: Bool)
    }

    private(set) var isHolding = false
    private(set) var isSettling = false
    private(set) var isSettled = false
    private(set) var isCancelled = false

    static func usesStreamPlayer(callIsStream: Bool, isConference: Bool) -> Bool {
        return callIsStream && !isConference
    }

    mutating func decide(_ request: Request) -> Decision {
        if self.isCancelled {
            return .none
        }
        let resumes = self.isHolding && self.isSettled
        guard request.wantsJoin || resumes else {
            return .none
        }
        if request.usesStreamPlayer || request.hasEngine || !request.waitsForWeights || self.isSettled {
            self.isHolding = false
            return .join
        }
        self.isHolding = true
        if self.isSettling {
            return .hold(startSettling: false)
        }
        self.isSettling = true
        return .hold(startSettling: true)
    }

    mutating func settle() -> Bool {
        self.isSettling = false
        self.isSettled = true
        return self.isHolding && !self.isCancelled
    }

    mutating func cancel() {
        self.isCancelled = true
        self.isHolding = false
    }
}
