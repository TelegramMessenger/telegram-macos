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
