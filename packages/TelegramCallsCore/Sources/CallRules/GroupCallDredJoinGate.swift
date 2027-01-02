package struct GroupCallDredJoinGate: Equatable {
    package enum Decision: Equatable {
        case none
        case join
        case hold(startSettling: Bool)
    }

    private var state: UInt8 = 0

    package init() {}

    package mutating func decide(wantsJoin: Bool, hasStreamPlayer: Bool, isStream: Bool, isConference: Bool, hasEngine: Bool, waitsForWeights: Bool) -> Decision {
        let asked = [wantsJoin, hasStreamPlayer, isStream, isConference, hasEngine, waitsForWeights]
        switch self.send(0, asked.reversed().reduce(0) { $0 << 1 | ($1 ? 1 : 0) }) {
        case 0: return .none
        case 1: return .join
        case let answer: return .hold(startSettling: answer == 3)
        }
    }

    package mutating func settle() -> Bool {
        return self.send(1) == 1
    }

    package mutating func cancel() {
        _ = self.send(2)
    }

    private mutating func send(_ event: UInt8, _ asked: UInt8 = 0) -> UInt8 {
        let answer = callRule(82, [self.state, event, asked])
        self.state = answer[0]
        return answer[1]
    }
}
