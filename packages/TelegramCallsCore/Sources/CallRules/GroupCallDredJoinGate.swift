
package struct GroupCallDredJoinGate: Equatable {
    package struct Request: Equatable {
        package var wantsJoin: Bool
        package var usesStreamPlayer: Bool
        package var hasEngine: Bool
        package var waitsForWeights: Bool

        package init(wantsJoin: Bool, usesStreamPlayer: Bool, hasEngine: Bool, waitsForWeights: Bool) {
            self.wantsJoin = wantsJoin
            self.usesStreamPlayer = usesStreamPlayer
            self.hasEngine = hasEngine
            self.waitsForWeights = waitsForWeights
        }
    }

    package enum Decision: Equatable {
        case none
        case join
        case hold(startSettling: Bool)
    }

    private(set) var isHolding = false
    private(set) var isSettling = false
    private(set) var isSettled = false
    private(set) var isCancelled = false

    package init() {}

    package static func usesStreamPlayer(callIsStream: Bool, isConference: Bool) -> Bool {
        return callIsStream && !isConference
    }

    package mutating func decide(_ request: Request) -> Decision {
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

    package mutating func settle() -> Bool {
        self.isSettling = false
        self.isSettled = true
        return self.isHolding && !self.isCancelled
    }

    package mutating func cancel() {
        self.isCancelled = true
        self.isHolding = false
    }
}
