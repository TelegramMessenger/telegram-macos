import Foundation
import Dispatch
import LocalAgent

final class AIDuckDictationReporter {
    struct State: Equatable {
        var shown: Bool
        var open: Bool
        var mouth: CGPoint
        var screen: CGRect
        var tint: [Double] = []

        static let hidden = State(shown: false, open: false, mouth: CGPoint(), screen: CGRect())

        private var screenBounds: (CGFloat, CGFloat, CGFloat, CGFloat) {
            let width = screen.size.width
            let height = screen.size.height
            return (screen.origin.x + min(0, width), screen.origin.y + min(0, height), abs(width), abs(height))
        }

        static func == (lhs: State, rhs: State) -> Bool {
            lhs.shown == rhs.shown && lhs.open == rhs.open && lhs.tint == rhs.tint
                && lhs.mouth.x == rhs.mouth.x && lhs.mouth.y == rhs.mouth.y && lhs.screenBounds == rhs.screenBounds
        }

        func isClose(to other: State) -> Bool {
            return shown == other.shown && open == other.open && screenBounds == other.screenBounds && tint == other.tint && hypot(mouth.x - other.mouth.x, mouth.y - other.mouth.y) < 0.5
        }
    }

    struct Cue {
        let kind: String
        let count: Int
        let every: Double
        let delay: Double
    }

    static let shared = AIDuckDictationReporter(send: { state in
        LocalAgentClient().reportDictationDuck(shown: state.shown, open: state.open, mouth: state.mouth, screen: state.screen, tint: state.tint.isEmpty ? nil : state.tint)
    }, listen: { after, wait in
        switch LocalAgentClient().dictationDuckCues(after: after, wait: wait) {
        case let .success(result):
            return (result.sequence, result.cues.compactMap { object in
                guard let kind = object["kind"] as? String, let at = (object["at"] as? NSNumber)?.doubleValue else {
                    return nil
                }
                return Cue(kind: kind, count: (object["count"] as? NSNumber)?.intValue ?? 0, every: (object["every"] as? NSNumber)?.doubleValue ?? 0, delay: at - ProcessInfo.processInfo.systemUptime)
            })
        case .failure:
            return nil
        }
    })
    static let longestPause: Double = 60
    var onCue: ((Cue) -> Void)?
    static let interval: TimeInterval = 0.1
    static let heartbeat: TimeInterval = 5
    static let longestRetry: TimeInterval = 30

    private var states: [ObjectIdentifier: State] = [:]
    private var order: [ObjectIdentifier] = []
    private(set) var sent: State?
    private var sentAt: TimeInterval = 0
    private var retryAt: TimeInterval = 0
    private var failures = 0
    private var retry: DispatchWorkItem?
    private let send: (State) -> Bool
    private let deliver: (@escaping () -> Void) -> Void
    private let listen: (Int, Int) -> (sequence: Int, cues: [Cue])?
    private let listenQueue = DispatchQueue(label: "ai-duck-dictation-cues", qos: .userInitiated)
    private var listening = 0
    private let queue = DispatchQueue(label: "ai-duck-dictation", qos: .utility)
    private let lock = NSLock()
    private var queued: State?
    private var draining = false

    init(send: @escaping (State) -> Bool, deliver: @escaping (@escaping () -> Void) -> Void = { DispatchQueue.main.async(execute: $0) }, listen: @escaping (Int, Int) -> (sequence: Int, cues: [Cue])? = { _, _ in nil }) {
        self.send = send
        self.deliver = deliver
        self.listen = listen
    }

    private func setListening(_ on: Bool) {
        lock.lock()
        let active = listening % 2 == 1
        guard on != active else {
            lock.unlock()
            return
        }
        listening += 1
        let generation = listening
        lock.unlock()
        guard on else {
            return
        }
        listenQueue.async { [weak self] in
            var after = -1
            var failures = 0
            while let self, self.isListening(generation) {
                guard let result = self.listen(after, after < 0 ? 0 : 20) else {
                    failures += 1
                    after = -1
                    let pause = min(pow(2, Double(failures)), AIDuckDictationReporter.longestPause)
                    var slept = 0.0
                    while slept < pause, self.isListening(generation) {
                        Thread.sleep(forTimeInterval: 0.25)
                        slept += 0.25
                    }
                    continue
                }
                failures = 0
                if after >= 0, !result.cues.isEmpty {
                    let cues = result.cues
                    self.deliver { [weak self] in
                        cues.forEach { self?.onCue?($0) }
                    }
                }
                after = result.sequence
            }
        }
    }

    private func isListening(_ generation: Int) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return listening == generation
    }

    var current: State {
        let shown = order.compactMap { states[$0] }.filter(\.shown)
        return shown.first { !$0.open } ?? shown.first ?? .hidden
    }

    func update(_ owner: AnyObject, _ state: State?, now: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        let id = ObjectIdentifier(owner)
        if let state {
            if states[id] == nil {
                order.append(id)
            }
            states[id] = state
        } else {
            states[id] = nil
            order.removeAll { $0 == id }
        }
        let state = current
        setListening(state.shown)
        if let sent {
            let flipped = sent.shown != state.shown || sent.open != state.open
            let wait = sent.isClose(to: state) ? AIDuckDictationReporter.heartbeat : AIDuckDictationReporter.interval
            guard flipped || now - sentAt >= wait else {
                return
            }
            if !state.shown, !flipped {
                return
            }
        } else if now < retryAt {
            return
        }
        sent = state
        sentAt = now
        post(state)
    }

    func flush(now: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        guard sent == nil else {
            return
        }
        let state = current
        sent = state
        sentAt = now
        post(state)
    }

    func finished(_ state: State, delivered: Bool, now: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        guard !delivered else {
            failures = 0
            return
        }
        guard sent == state else {
            return
        }
        failures += 1
        let delay = min(pow(2, Double(failures - 1)), AIDuckDictationReporter.longestRetry)
        sent = nil
        retryAt = now + delay
        retry?.cancel()
        let item = DispatchWorkItem { [weak self] in
            self?.flush()
        }
        retry = item
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: item)
    }

    private func post(_ state: State) {
        lock.lock()
        queued = state
        guard !draining else {
            lock.unlock()
            return
        }
        draining = true
        lock.unlock()
        queue.async { [weak self] in
            self?.drain()
        }
    }

    private func drain() {
        while true {
            lock.lock()
            guard let state = queued else {
                draining = false
                lock.unlock()
                return
            }
            queued = nil
            lock.unlock()
            let delivered = send(state)
            deliver { [weak self] in
                self?.finished(state, delivered: delivered)
            }
        }
    }
}
