import Foundation

struct ChatUpdateOptions {
    enum Suite: String {
        case standard
        case sparse
        case parity
        case burst
        case dayBoundary = "day-boundary"
        case open
        case reopen
        case send
        case sendMedia = "send-media"
        case avatars
        case idle
        case position
        case blink
        case kinds
    }

    enum Fixture: String {
        case ordinary
        case alternating
        case serviceMedia = "service-media"
        case idleControl = "idle-control"
        case rich
    }

    let messages: Int
    let window: Int?
    let suite: Suite
    let opens: Int
    let fixture: Fixture
    let timingOnly: Bool
    let pauses: Set<Int>

    init?(_ arguments: [String], environment: [String: String]) {
        var index = 0
        var messages = 200
        if let first = arguments.first, !first.hasPrefix("--") {
            guard let count = Int(first), (20 ... 10_000).contains(count) else { return nil }
            messages = count
            index += 1
        }

        var window: Int?
        var suite = Suite.standard
        var opens = 24
        var fixture = Fixture.ordinary
        var timingOnly = false
        var seen: Set<String> = []
        while index < arguments.count {
            let option = arguments[index]
            guard seen.insert(option).inserted else { return nil }
            index += 1
            if option == "--timing-only" {
                timingOnly = true
                continue
            }
            guard index < arguments.count else { return nil }
            let value = arguments[index]
            index += 1
            switch option {
            case "--window":
                guard let count = Int(value), (2 ... 10_032).contains(count) else { return nil }
                window = count
            case "--suite":
                guard let selected = Suite(rawValue: value) else { return nil }
                suite = selected
            case "--opens":
                guard let count = Int(value), count > 0 else { return nil }
                opens = count
            case "--fixture":
                guard let selected = Fixture(rawValue: value) else { return nil }
                fixture = selected
            default:
                return nil
            }
        }

        guard fixture != .idleControl || suite == .reopen,
              !timingOnly || environment["CHATUPDATE_VERIFY"] == nil else { return nil }

        let pauses = environment["CHATUPDATE_PAUSE_CLOSED"]?.split(separator: ",", omittingEmptySubsequences: false) ?? []
        let cycles = pauses.compactMap { Int($0) }
        guard cycles.count == pauses.count, cycles.allSatisfy({ (1 ... opens).contains($0) }),
              cycles.isEmpty || suite == .reopen else { return nil }

        self.messages = messages
        self.window = window
        self.suite = suite
        self.opens = opens
        self.fixture = fixture
        self.timingOnly = timingOnly
        self.pauses = Set(cycles)
    }
}
