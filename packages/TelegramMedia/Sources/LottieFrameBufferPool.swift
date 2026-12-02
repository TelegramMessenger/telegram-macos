import Foundation
import Darwin

final class LottieFrameBufferPool {
    static let shared = LottieFrameBufferPool(byteLimit: 4 * 1024 * 1024, idleTrim: 0.5)

    private var lock = os_unfair_lock()
    private var buffers: [Int: [UnsafeMutableRawPointer]] = [:]
    private var pooledBytes = 0
    private var lastReturn: CFAbsoluteTime = 0
    private var trimScheduled = false
    private let byteLimit: Int
    private let idleTrim: Double

    init(byteLimit: Int, idleTrim: Double) {
        self.byteLimit = byteLimit
        self.idleTrim = idleTrim
    }

    static func length(_ size: Int) -> Int {
        return max(size, 1)
    }

    var pooled: Int {
        os_unfair_lock_lock(&lock)
        defer { os_unfair_lock_unlock(&lock) }
        return pooledBytes
    }

    func take(_ size: Int) -> UnsafeMutableRawPointer? {
        let length = Self.length(size)
        os_unfair_lock_lock(&lock)
        if let buffer = buffers[length]?.popLast() {
            pooledBytes -= length
            os_unfair_lock_unlock(&lock)
            return buffer
        }
        os_unfair_lock_unlock(&lock)
        return malloc(length)
    }

    func give(_ buffer: UnsafeMutableRawPointer, size: Int) {
        let length = Self.length(size)
        os_unfair_lock_lock(&lock)
        guard pooledBytes + length <= byteLimit else {
            os_unfair_lock_unlock(&lock)
            free(buffer)
            return
        }
        buffers[length, default: []].append(buffer)
        pooledBytes += length
        lastReturn = CFAbsoluteTimeGetCurrent()
        let schedule = !trimScheduled
        trimScheduled = true
        os_unfair_lock_unlock(&lock)
        if schedule { scheduleTrim(after: idleTrim) }
    }

    func trim() {
        os_unfair_lock_lock(&lock)
        let released = buffers
        buffers = [:]
        pooledBytes = 0
        os_unfair_lock_unlock(&lock)
        for (_, list) in released {
            for buffer in list { free(buffer) }
        }
    }

    private func scheduleTrim(after delay: Double) {
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + delay) { [weak self] in
            self?.trimIfIdle()
        }
    }

    private func trimIfIdle() {
        os_unfair_lock_lock(&lock)
        let idle = CFAbsoluteTimeGetCurrent() - lastReturn
        guard idle >= idleTrim else {
            os_unfair_lock_unlock(&lock)
            scheduleTrim(after: idleTrim - idle)
            return
        }
        trimScheduled = false
        os_unfair_lock_unlock(&lock)
        trim()
    }

    func data(wrapping buffer: UnsafeMutableRawPointer, count: Int) -> Data {
        return Data(bytesNoCopy: buffer, count: count, deallocator: .custom { pointer, count in
            LottieFrameBufferPool.shared.give(pointer, size: count)
        })
    }
}
