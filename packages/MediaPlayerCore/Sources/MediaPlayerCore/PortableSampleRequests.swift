#if !canImport(AppKit)
import Foundation

final class PortableSampleRequests {
    private let lock = NSLock()
    private var request: (queue: DispatchQueue, block: () -> Void)?
    private var turn = 0
    private var isScheduled = false

    func request(on queue: DispatchQueue, using block: @escaping () -> Void) {
        lock.withLock {
            request = (queue, block)
            turn += 1
            isScheduled = false
        }
    }

    func stop() {
        let dropped = lock.withLock {
            turn += 1
            isScheduled = false
            defer { request = nil }
            return request
        }
        withExtendedLifetime(dropped) {}
    }

    func ask(while isReady: () -> Bool) {
        guard isReady() else { return }
        let due: (queue: DispatchQueue, turn: Int)? = lock.withLock {
            guard let request, !isScheduled else { return nil }
            isScheduled = true
            return (request.queue, turn)
        }
        guard let due else { return }
        due.queue.async { [weak self] in
            guard let self else { return }
            let block: (() -> Void)? = self.lock.withLock {
                guard self.turn == due.turn else { return nil }
                self.isScheduled = false
                return self.request?.block
            }
            block?()
        }
    }
}
#endif
