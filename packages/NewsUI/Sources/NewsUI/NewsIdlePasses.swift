import Cocoa

public final class NewsIdlePasses {
    public static let quietInput: CFTimeInterval = 1.5
    public static let launchQuiet: CFTimeInterval = 3
    public static let launchSettle: CFTimeInterval = 8
    public static let newsSettle: CFTimeInterval = 1
    public static let newsQuietInput: CFTimeInterval = 0.75
    static let preparedWaitLimit = 8
    private static let pollInterval: Double = 0.25
    private static let lateWindow = 4
    #if DEBUG
    private static let lateTolerance: CFTimeInterval = 0.020
    #else
    private static let lateTolerance: CFTimeInterval = 0.008
    #endif
    private static let deadline: CFTimeInterval = 20
    private static let waitLogInterval: CFTimeInterval = 5
    private static let inputs: [CGEventType] = [.scrollWheel, .leftMouseDown, .leftMouseDragged, .rightMouseDown, .otherMouseDragged, .keyDown]
    private static var lastStepAt: CFTimeInterval = 0
    private static let stepSpacing: CFTimeInterval = 0.25

    private let name: String
    private var steps: [() -> Bool]
    private let quiet: CFTimeInterval
    private let notBefore: CFTimeInterval
    private var scheduledAt: CFTimeInterval = 0
    private var lateness: [CFTimeInterval] = []
    private var waitingSince: CFTimeInterval = 0
    private var lastWaitLog: CFTimeInterval = 0

    private init(_ name: String, _ steps: [() -> Bool], quiet: CFTimeInterval, notBefore: CFTimeInterval) {
        self.name = name
        self.steps = steps
        self.quiet = quiet
        self.notBefore = notBefore
    }

    public static func run(_ name: String = "chain", _ steps: [() -> Void], quiet: CFTimeInterval = NewsIdlePasses.quietInput, settle: CFTimeInterval = 0) {
        runGated(name, steps.map { step in { step(); return true } }, quiet: quiet, settle: settle)
    }

    public static func runGated(_ name: String, _ steps: [() -> Bool], quiet: CFTimeInterval = NewsIdlePasses.quietInput, settle: CFTimeInterval = 0) {
        NewsIdlePasses(name, steps, quiet: quiet, notBefore: CACurrentMediaTime() + settle).schedule()
    }

    private static var secondsSinceInput: CFTimeInterval {
        inputs.map { CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: $0) }.min() ?? .greatestFiniteMagnitude
    }

    private var medianLateness: CFTimeInterval? {
        guard lateness.count >= NewsIdlePasses.lateWindow else { return nil }
        return lateness.sorted()[lateness.count / 2]
    }

    private func schedule() {
        guard !steps.isEmpty else { return }
        scheduledAt = CACurrentMediaTime() + NewsIdlePasses.pollInterval
        DispatchQueue.main.asyncAfter(deadline: .now() + NewsIdlePasses.pollInterval) {
            self.runNext()
        }
    }

    private func runNext() {
        guard !steps.isEmpty else { return }
        let now = CACurrentMediaTime()
        lateness.append(max(0, now - scheduledAt))
        if lateness.count > NewsIdlePasses.lateWindow {
            lateness.removeFirst(lateness.count - NewsIdlePasses.lateWindow)
        }
        let input = NewsIdlePasses.secondsSinceInput
        let calm = (medianLateness ?? .greatestFiniteMagnitude) <= NewsIdlePasses.lateTolerance
        let spaced = now - NewsIdlePasses.lastStepAt >= NewsIdlePasses.stepSpacing
        if now >= notBefore, waitingSince == 0 {
            waitingSince = now
        }
        let overdue = waitingSince > 0 && now - waitingSince >= NewsIdlePasses.deadline
        let ready = now >= notBefore && spaced && (overdue || (calm && input >= quiet))
        guard ready else {
            if now >= notBefore, now - lastWaitLog >= NewsIdlePasses.waitLogInterval {
                lastWaitLog = now
                NewsFeedTrace.log(String(format: "idle chain %@ waiting: input %.1fs ago, late p50 %.1f ms, steps %d", name, input, (medianLateness ?? 0) * 1000, steps.count))
            }
            schedule()
            return
        }
        if overdue && !(calm && input >= quiet) {
            NewsFeedTrace.log(String(format: "idle chain %@ deadline step after %.1fs, input %.1fs ago, late p50 %.1f ms", name, now - waitingSince, input, (medianLateness ?? 0) * 1000))
        }
        lateness.removeAll(keepingCapacity: true)
        if steps[0]() {
            steps.removeFirst()
            waitingSince = 0
        }
        NewsIdlePasses.lastStepAt = CACurrentMediaTime()
        schedule()
    }
}
