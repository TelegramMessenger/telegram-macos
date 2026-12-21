import Foundation

@available(macOS 10.15, *)
final class VoiceTranscriptionPrefix: @unchecked Sendable {
    let length: Int
    private let lock = NSLock()
    private var offered = false
    private var resolved: [Float]??
    private var waiter: CheckedContinuation<[Float]?, Never>?

    init(length: Int) {
        self.length = length
    }

    func offer(_ samples: [Float], complete: Bool) {
        guard !offered, complete || samples.count >= length else { return }
        offered = true
        resolve(Array(samples.prefix(length)))
    }

    func resolve(_ samples: [Float]?) {
        lock.lock()
        guard resolved == nil else {
            lock.unlock()
            return
        }
        resolved = .some(samples)
        let waiter = self.waiter
        self.waiter = nil
        lock.unlock()
        waiter?.resume(returning: samples)
    }

    func samples() async -> [Float]? {
        await withCheckedContinuation { continuation in
            lock.lock()
            if let resolved {
                lock.unlock()
                continuation.resume(returning: resolved)
            } else {
                waiter = continuation
                lock.unlock()
            }
        }
    }
}
