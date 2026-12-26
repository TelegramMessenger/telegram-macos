import Foundation

package final class PlatformPromptQueue {
    private let lock = NSLock()
    private var isBusy = false
    private var waiting: [(PlatformObservation) -> Void] = []

    package init() {}

    package func add(_ start: @escaping (_ turn: PlatformObservation) -> Void) {
        let starts: Bool = lock.withLock {
            if isBusy { waiting.append(start) }
            defer { isBusy = true }
            return !isBusy
        }
        if starts { begin(start) }
    }

    private func begin(_ start: (PlatformObservation) -> Void) {
        start(PlatformBlockObservation { [self] in startNext() })
    }

    private func startNext() {
        let next: ((PlatformObservation) -> Void)? = lock.withLock {
            isBusy = !waiting.isEmpty
            return isBusy ? waiting.removeFirst() : nil
        }
        if let next { begin(next) }
    }
}

package final class PlatformPromptTurn<Answer> {
    private let lock = NSLock()
    private let deliver: (@escaping () -> Void) -> Void
    private var completion: ((Answer) -> Void)?
    private var turn: PlatformObservation?
    private var observations: [PlatformObservation] = []
    private var isFinished = false

    package init(deliver: @escaping (@escaping () -> Void) -> Void, completion: @escaping (Answer) -> Void) {
        (self.deliver, self.completion) = (deliver, completion)
    }

    package var isOpen: Bool { lock.withLock { !isFinished } }
    package func close() { lock.withLock { turn }?.cancel() }
    package func cancel(afterCancel: ((Bool) -> Void)? = nil, afterDeliver: ((Bool) -> Void)? = nil) {
        withExtendedLifetime(takeCompletion()) { finish(nil, afterCancel: afterCancel, afterDeliver: afterDeliver) }
    }

    package func begin(_ turn: PlatformObservation) -> Bool {
        let starts = lock.withLock { self.turn = turn; return !isFinished }
        if !starts { close() }
        return starts
    }

    @discardableResult
    package func keep(_ observation: PlatformObservation) -> Bool {
        let kept = lock.withLock { if !isFinished { observations.append(observation) }; return !isFinished }
        if !kept { observation.cancel() }
        return kept
    }

    package func finish(_ result: Answer?, afterCancel: ((Bool) -> Void)? = nil, afterDeliver: ((Bool) -> Void)? = nil) {
        guard let ended = lock.withLock({ () -> [PlatformObservation]? in
            guard !isFinished else { return nil }
            isFinished = true
            defer { observations = [] }
            return observations
        }) else { return }
        ended.forEach { $0.cancel() }
        afterCancel?(!ended.isEmpty)
        if let result { deliver { [self] in takeCompletion()?(result) } }
        afterDeliver?(!ended.isEmpty)
    }

    private func takeCompletion() -> ((Answer) -> Void)? { lock.withLock { defer { completion = nil }; return completion } }
}
