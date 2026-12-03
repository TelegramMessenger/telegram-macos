import Foundation

public final class AIAssistantCallTranscription {
    public enum Outcome {
        case done
        case failed(String)
        case deferred
    }

    public struct Item {
        public let chunk: AIAssistantCallChunk
        public let speaker: String?
    }

    public static var retryPause: TimeInterval = 20
    public static let retryRounds = 4

    private let gate: LocalAgentPasscodeGate
    private let queue: DispatchQueue
    private let attempt: (Item) -> Outcome
    private let finished: (String?) -> Void
    private var retries: [Item] = []
    private var deferred: [Item] = []
    private var failures: [String] = []
    private var ended = false
    private var completed = false
    private var cancelled = false
    private var observer: NSObjectProtocol?

    public init(gate: LocalAgentPasscodeGate = .shared, queue: DispatchQueue, attempt: @escaping (Item) -> Outcome, finished: @escaping (String?) -> Void) {
        self.gate = gate
        self.queue = queue
        self.attempt = attempt
        self.finished = finished
        self.observer = NotificationCenter.default.addObserver(forName: LocalAgentPasscodeGate.didChange, object: gate, queue: nil) { [weak self] _ in
            guard let self, !self.gate.isLocked else { return }
            self.queue.async { self.resume() }
        }
    }

    deinit {
        if let observer {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    public var isLocked: Bool {
        return gate.isLocked
    }

    public func add(_ chunk: AIAssistantCallChunk, speaker: String?) {
        let item = Item(chunk: chunk, speaker: speaker)
        queue.async {
            guard !self.cancelled else { return }
            guard self.deferred.isEmpty else {
                self.deferred.append(item)
                return
            }
            self.run(item, failed: { self.retries.append($0) })
        }
    }

    public func finish() {
        queue.async {
            self.ended = true
            self.complete()
        }
    }

    public func cancel() {
        queue.async {
            self.cancelled = true
            self.deferred = []
            self.retries = []
        }
    }

    public func retryDelivery(after delay: TimeInterval = 1) {
        queue.asyncAfter(deadline: .now() + delay) {
            self.completed = false
            self.complete()
        }
    }

    private func run(_ item: Item, failed: (Item) -> Void) {
        guard !gate.isLocked else {
            deferred.append(item)
            return
        }
        switch attempt(item) {
        case .done:
            break
        case let .failed(message):
            failures.append(message)
            failed(item)
        case .deferred:
            deferred.append(item)
        }
    }

    private func resume() {
        guard !cancelled else { return }
        if ended {
            complete()
            return
        }
        let items = deferred
        deferred = []
        for item in items {
            run(item, failed: { self.retries.append($0) })
        }
    }

    private func complete() {
        guard ended, !completed, !cancelled, !gate.isLocked else { return }
        var pending = deferred + retries
        let hadPending = !pending.isEmpty
        deferred = []
        retries = []
        var round = 0
        while !pending.isEmpty, round < AIAssistantCallTranscription.retryRounds {
            if round > 0 {
                Thread.sleep(forTimeInterval: AIAssistantCallTranscription.retryPause)
            }
            var next: [Item] = []
            for item in pending {
                run(item, failed: { next.append($0) })
            }
            guard deferred.isEmpty else {
                retries = next
                return
            }
            pending = next
            round += 1
        }
        if hadPending, pending.isEmpty {
            failures = []
        }
        completed = true
        finished(failures.last)
    }
}
