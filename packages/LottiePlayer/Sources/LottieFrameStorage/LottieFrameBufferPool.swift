import Dispatch
import Foundation

package final class LottieFrameBufferPool {
    package static let shared = LottieFrameBufferPool(byteLimit: 4 * 1024 * 1024, idleTrim: 0.5)

    private let lock = NSLock()
    private var buffers: [Int: [[UInt8]]] = [:]
    private var pooledBytes = 0
    private var trimDeadline: DispatchTime?
    private let byteLimit: Int
    private let idleTrim: Double
    private let now: () -> DispatchTime
    private let schedule: (DispatchTime, DispatchWorkItem) -> Void

    init(byteLimit: Int, idleTrim: Double, now: @escaping () -> DispatchTime = { .now() },
         schedule: @escaping (DispatchTime, DispatchWorkItem) -> Void = { DispatchQueue.global(qos: .utility).asyncAfter(deadline: $0, execute: $1) }) {
        self.byteLimit = byteLimit
        self.idleTrim = idleTrim
        self.now = now
        self.schedule = schedule
    }

    var pooled: Int {
        lock.lock()
        defer { lock.unlock() }
        return pooledBytes
    }

    package func take(_ size: Int) -> [UInt8]? {
        let length = max(size, 1)
        lock.lock()
        if let buffer = buffers[length]?.popLast() {
            pooledBytes -= length
            lock.unlock()
            return buffer
        }
        lock.unlock()
        return [UInt8](repeating: 0, count: length)
    }

    package func give(_ buffer: [UInt8], size: Int) {
        let length = max(size, 1)
        guard buffer.count == length else { return }
        lock.lock()
        guard length <= byteLimit - pooledBytes else {
            lock.unlock()
            return
        }
        buffers[length, default: []].append(buffer)
        pooledBytes += length
        let needsTimer = trimDeadline == nil
        let deadline = now() + idleTrim
        trimDeadline = deadline
        lock.unlock()
        if needsTimer { scheduleTrim(at: deadline) }
    }

    private func scheduleTrim(at deadline: DispatchTime) {
        schedule(deadline, DispatchWorkItem { [weak self] in self?.trimIfIdle() })
    }

    private func trimIfIdle() {
        lock.lock()
        if let deadline = trimDeadline, now() < deadline {
            lock.unlock()
            scheduleTrim(at: deadline)
            return
        }
        let released = buffers
        buffers = [:]
        pooledBytes = 0
        trimDeadline = nil
        lock.unlock()
        withExtendedLifetime(released) {}
    }
}
