import Foundation

final class RouteGate {
    private let lock = NSLock()
    private var decided = false
    private var agentRunning = false
    private var agentFinished = false
    private var held: [[String: Any]] = []
    private var direct: (reply: TelegramFastReply, model: String)?
    private var forward: (([String: Any]) -> Void)?
    private let settled = DispatchSemaphore(value: 0)

    func attach(_ emit: @escaping ([String: Any]) -> Void) {
        lock.lock()
        forward = emit
        lock.unlock()
    }

    var isFinished: Bool {
        lock.lock()
        defer { lock.unlock() }
        return agentFinished
    }

    func begins() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if decided, direct != nil {
            return false
        }
        agentRunning = true
        return true
    }

    func send(_ line: [String: Any]) {
        lock.lock()
        defer { lock.unlock() }
        if decided {
            if direct == nil {
                forward?(line)
            }
            return
        }
        held.append(line)
    }

    func decide(_ answer: (reply: TelegramFastReply, model: String)?) -> (accepted: Bool, stopAgent: Bool) {
        lock.lock()
        defer { lock.unlock() }
        guard !decided, !agentFinished else {
            return (false, false)
        }
        decided = true
        direct = answer
        if answer == nil {
            held.forEach { forward?($0) }
        }
        held = []
        settled.signal()
        return (answer != nil, answer != nil && agentRunning)
    }

    func waitForDecision(timeout: TimeInterval) {
        lock.lock()
        let open = !decided && !agentFinished
        lock.unlock()
        if open {
            _ = settled.wait(timeout: .now() + timeout)
        }
    }

    func agentDone() -> (reply: TelegramFastReply, model: String)? {
        lock.lock()
        defer { lock.unlock() }
        agentFinished = true
        if !decided {
            decided = true
            held.forEach { forward?($0) }
            held = []
            return nil
        }
        return direct
    }
}
