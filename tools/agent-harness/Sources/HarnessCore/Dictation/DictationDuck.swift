import CoreGraphics
import Foundation

public struct DictationDuckReport: Equatable, Sendable {
    public var pid: Int32
    public var shown: Bool
    public var open: Bool
    public var mouth: CGPoint
    public var screen: CGRect
    public var at: TimeInterval
    public var tint: DictationRGB?

    public init(pid: Int32, shown: Bool, open: Bool, mouth: CGPoint, screen: CGRect, at: TimeInterval, tint: DictationRGB? = nil) {
        self.pid = pid
        self.shown = shown
        self.open = open
        self.mouth = mouth
        self.screen = screen
        self.at = at
        self.tint = tint
    }

    static func parse(_ object: [String: Any], now: TimeInterval) -> DictationDuckReport? {
        guard let pid = (object["pid"] as? NSNumber)?.int32Value, pid > 0, let shown = object["shown"] as? Bool else {
            return nil
        }
        let open = object["open"] as? Bool ?? false
        guard shown else {
            return DictationDuckReport(pid: pid, shown: false, open: open, mouth: .zero, screen: .zero, at: now)
        }
        guard let mouth = object["mouth"] as? [Double], mouth.count == 2, let screen = object["screen"] as? [Double], screen.count == 4, screen[2] > 0, screen[3] > 0, (mouth + screen).allSatisfy(\.isFinite) else {
            return nil
        }
        var tint: DictationRGB?
        if let values = object["tint"] as? [Double], values.count == 3, values.allSatisfy({ $0.isFinite && $0 >= 0 && $0 <= 1 }) {
            tint = DictationRGB(CGFloat(values[0]), CGFloat(values[1]), CGFloat(values[2]))
        }
        return DictationDuckReport(pid: pid, shown: true, open: open, mouth: CGPoint(x: mouth[0], y: mouth[1]), screen: CGRect(x: screen[0], y: screen[1], width: screen[2], height: screen[3]), at: now, tint: tint)
    }
}

public final class DictationDuckBoard: @unchecked Sendable {
    public static let shared = DictationDuckBoard()
    public static let lifetime: TimeInterval = 15

    private let lock = NSLock()
    private var reports: [Int32: DictationDuckReport] = [:]

    public init() {
    }

    public func record(_ report: DictationDuckReport) {
        lock.withLock {
            reports[report.pid] = report
        }
    }

    public func mouth(toward caret: CGRect, now: TimeInterval = ProcessInfo.processInfo.systemUptime, alive: (Int32) -> Bool = DictationDuckBoard.isAlive) -> CGPoint? {
        return source(toward: caret, now: now, alive: alive)?.mouth
    }

    public func source(toward caret: CGRect, now: TimeInterval = ProcessInfo.processInfo.systemUptime, alive: (Int32) -> Bool = DictationDuckBoard.isAlive) -> DictationDuckReport? {
        let current = lock.withLock { () -> [DictationDuckReport] in
            reports = reports.filter { now - $0.value.at < DictationDuckBoard.lifetime }
            return Array(reports.values)
        }
        guard let duck = current.filter({ $0.shown && alive($0.pid) }).max(by: { $0.at < $1.at }), !duck.open else {
            return nil
        }
        let target = CGPoint(x: caret.midX, y: caret.midY)
        guard duck.screen.contains(target), duck.screen.contains(duck.mouth) else {
            return nil
        }
        return duck
    }

    private let cueCondition = NSCondition()
    private var cueList: [DictationDuckCue] = []
    private var cueSequence = 0
    public static let cueLifetime: TimeInterval = 2
    public static let longestWait: TimeInterval = 25

    public func cue(_ kind: DictationDuckCue.Kind, count: Int = 0, every: TimeInterval = 0, at: TimeInterval) {
        cueCondition.lock()
        cueSequence += 1
        cueList.append(DictationDuckCue(sequence: cueSequence, kind: kind, count: count, every: every, at: at))
        if cueList.count > 32 {
            cueList.removeFirst(cueList.count - 32)
        }
        cueCondition.broadcast()
        cueCondition.unlock()
    }

    public func cues(after: Int, wait: TimeInterval, now: () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }) -> (sequence: Int, cues: [DictationDuckCue]) {
        cueCondition.lock()
        defer { cueCondition.unlock() }
        guard after >= 0, after <= cueSequence else {
            return (cueSequence, [])
        }
        let deadline = Date().addingTimeInterval(min(max(wait, 0), DictationDuckBoard.longestWait))
        while cueSequence == after {
            if !cueCondition.wait(until: deadline) {
                break
            }
        }
        let current = now()
        return (cueSequence, cueList.filter { $0.sequence > after && current - $0.at < DictationDuckBoard.cueLifetime })
    }

    public static func isAlive(_ pid: Int32) -> Bool {
        return kill(pid, 0) == 0 || errno == EPERM
    }
}

public struct DictationDuckCue: Equatable, Sendable {
    public enum Kind: String, Sendable {
        case words
        case smile
    }

    public var sequence: Int
    public var kind: Kind
    public var count: Int
    public var every: TimeInterval
    public var at: TimeInterval

    public var json: [String: Any] {
        return ["kind": kind.rawValue, "count": count, "every": every, "at": at]
    }
}
