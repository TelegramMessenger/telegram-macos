import Foundation
import TelegramRust

public final class MediaDecodeStreamBudget {
    private let lock = NSLock()
    private let maximum: Int
    private let reservedForAudio: Int
    private var count = 0
    private var audioCount = 0

    public init(maximum: Int, reservedForAudio: Int = 0) {
        (self.maximum, self.reservedForAudio) = (maximum, reservedForAudio)
    }

    public func reserve(audio: Bool = false) -> Bool {
        lock.withLock {
            guard MediaDecodeLimits.admits(audio: audio, streams: count, audioStreams: audioCount, maximum: maximum, reservedForAudio: reservedForAudio) else { return false }
            count += 1
            if audio { audioCount += 1 }
            return true
        }
    }

    public func release(audio: Bool = false) {
        lock.withLock { count -= 1; if audio { audioCount -= 1 } }
    }
}

public final class MediaDecodeSurfaceBudget {
    public let maximumBytes: Int
    private let residentBytes: () -> Int
    private let lock = NSCondition()
    private let id: UInt64
    private var decoders: [UUID: (Bool?) -> Bool] = [:]

    public func share(owner: UUID, pause: @escaping (_ forExport: Bool?) -> Bool) {
        lock.withLock { decoders[owner] = pause }
    }

    @discardableResult
    public func requestRoom(forExport: Bool?) -> Bool {
        let candidates = lock.withLock { decoders.values }
        return candidates.contains { pause in pause(forExport) }
    }

    public var reservedBytes: Int {
        lock.withLock {
            var op: UInt64 = 0
            var result: Int64 = 0
            _ = telegram_media_surface_budget_op(id, &op, 8, &result, 8)
            return Int(result)
        }
    }

    public init(maximumBytes: Int, maximumSurfaceBytes: Int, maximumSurfacesPerOwner: Int = 64, maximumResidentBytes: Int = Int.max, residentBytes: @escaping () -> Int = { 0 }) {
        self.maximumBytes = max(0, maximumBytes)
        self.residentBytes = residentBytes
        var args = SIMD8<Int64>(Int64(maximumBytes), Int64(maximumSurfaceBytes), Int64(maximumSurfacesPerOwner), Int64(maximumResidentBytes), Int64(residentBytes()), 0, 0, 0)
        self.id = telegram_media_surface_budget_open(0, &args, 40).object ?? 0
    }

    deinit { _ = loom_bridge_free(id) }

    private static func ownerBits(_ owner: UUID) -> (Int64, Int64) {
        let u = owner.uuid
        let lo = UInt64(u.0) | UInt64(u.1) << 8 | UInt64(u.2) << 16 | UInt64(u.3) << 24
            | UInt64(u.4) << 32 | UInt64(u.5) << 40 | UInt64(u.6) << 48 | UInt64(u.7) << 56
        let hi = UInt64(u.8) | UInt64(u.9) << 8 | UInt64(u.10) << 16 | UInt64(u.11) << 24
            | UInt64(u.12) << 32 | UInt64(u.13) << 40 | UInt64(u.14) << 48 | UInt64(u.15) << 56
        return (Int64(bitPattern: lo), Int64(bitPattern: hi))
    }

    private func run(_ args: SIMD8<Int64>, count: Int) -> Bool {
        var input = args
        var result: UInt64 = 0
        guard telegram_media_surface_budget_op(id, &input, count, &result, 8) == TELEGRAM_RUST_DONE else { return false }
        if result & 2 != 0 { lock.broadcast() }
        return result & 1 != 0
    }

    private func tell(_ operation: Int64, _ owner: UUID, surface: Int64 = 0, count: Int = 24) {
        lock.withLock {
            let (lo, hi) = Self.ownerBits(owner)
            _ = run(SIMD8(operation, lo, hi, surface, 0, 0, 0, 0), count: count)
        }
    }

    private func reserve(_ operation: Int64, for owner: UUID, _ first: Int64, _ second: Int64? = nil) -> Bool {
        lock.withLock {
            let (lo, hi) = Self.ownerBits(owner)
            let resident = Int64(residentBytes())
            if let second { return run(SIMD8(operation, lo, hi, first, second, resident, 0, 0), count: 56) }
            return run(SIMD8(operation, lo, hi, first, resident, 0, 0, 0), count: 48)
        }
    }

    public func reserveWorking(owner: UUID, bytes: Int, outputHeadroom: Int = 0) -> Bool {
        reserve(1, for: owner, Int64(bytes), Int64(outputHeadroom))
    }

    public func resizeWorking(owner: UUID, bytes: Int, outputHeadroom: Int? = nil) -> Bool {
        lock.withLock {
            let (lo, hi) = Self.ownerBits(owner)
            return run(SIMD8(2, lo, hi, Int64(bytes), outputHeadroom == nil ? 0 : 1, Int64(outputHeadroom ?? 0), Int64(residentBytes()), 0), count: 64)
        }
    }

    public func waitForWorking(owner: UUID, bytes: Int, cancelled: () -> Bool) -> Bool {
        lock.withLock {
            guard bytes > 0, bytes <= maximumBytes else { return false }
            let (lo, hi) = Self.ownerBits(owner)
            let deadline = Date(timeIntervalSinceNow: 0.05)
            while !cancelled() {
                if run(SIMD8(3, lo, hi, Int64(bytes), Int64(residentBytes()), 0, 0, 0), count: 48) { return true }
                guard Date() < deadline else { return false }
                _ = lock.wait(until: min(deadline, Date(timeIntervalSinceNow: 0.005)))
            }
            return false
        }
    }

    public func materializeWorking(owner: UUID) {
        tell(4, owner)
    }

    public func releaseWorking(owner: UUID) {
        tell(5, owner)
    }

    public func reserveAllocation(owner: UUID, bytes: Int) -> Bool {
        reserve(6, for: owner, Int64(bytes))
    }

    public func releaseAllocation(owner: UUID) {
        tell(7, owner)
    }

    public func reserve(owner: UUID, surface: UInt32, bytes: Int) -> Bool {
        reserve(8, for: owner, Int64(surface), Int64(bytes))
    }

    public func release(owner: UUID, surface: UInt32) {
        tell(9, owner, surface: Int64(surface), count: 32)
    }

    public func release(owner: UUID) {
        lock.withLock { decoders[owner] = nil }
        tell(10, owner)
    }
}

public enum MediaDecodeAudioFormat {
    public static func accepts(sampleRate: Int32, channels: Int32, expectedRate: Int32, expectedChannels: Int32) -> Bool {
        (8000 ... 192000).contains(sampleRate) && (1 ... 2).contains(channels) && sampleRate == expectedRate && channels == expectedChannels
    }
}
