import Foundation

enum MediaDecodeCleanupKey: Hashable {
    case frame(Int64, Int64)
    case invalidation
}

final class MediaDecodeWorkAdmission {
    private let queue: DispatchQueue
    private let maximumPending: Int
    private let lock = NSLock()
    private let didFinish: () -> Void
    private var admitted = 0
    private var active = 0
    private var pending: [() -> Void] = []
    private let maximumConcurrent: Int
    private var cleanupKeys: Set<MediaDecodeCleanupKey> = []

    init(queue: DispatchQueue, maximumPending: Int = 128, maximumConcurrent: Int? = nil, didFinish: @escaping () -> Void = {}) {
        self.queue = queue
        self.didFinish = didFinish
        self.maximumPending = max(1, maximumPending)
        self.maximumConcurrent = max(1, min(maximumConcurrent ?? maximumPending, maximumPending))
    }

    func perform(_ rejected: () -> Void, _ body: @escaping () -> Void) {
        lock.lock()
        guard admitted < maximumPending else { lock.unlock(); rejected(); return }
        admitted += 1
        guard active < maximumConcurrent else {
            pending.append(body)
            lock.unlock()
            return
        }
        active += 1
        lock.unlock()
        dispatch(body)
    }

    private func dispatch(_ body: @escaping () -> Void) {
        queue.async {
            autoreleasepool { body() }
            self.lock.lock()
            self.admitted -= 1
            if self.pending.isEmpty {
                self.active -= 1
                let drained = self.active == 0
                self.lock.unlock()
                if drained { self.didFinish() }
            } else {
                let next = self.pending.removeFirst()
                self.lock.unlock()
                self.dispatch(next)
            }
        }
    }

    func cleanup(key: MediaDecodeCleanupKey? = nil, _ body: @escaping () -> Void) {
        lock.lock()
        if let key, !cleanupKeys.insert(key).inserted { lock.unlock(); return }
        lock.unlock()
        queue.async {
            body()
            if let key {
                self.lock.lock(); self.cleanupKeys.remove(key); self.lock.unlock()
            }
        }
    }
}

final class MediaDecodeExecutionLane {
    private let admission = MediaDecodeWorkAdmission(queue: DispatchQueue(label: "org.telegram.MediaDecode.item", qos: .userInteractive, autoreleaseFrequency: .workItem), maximumPending: 8)

    func perform(_ rejected: () -> Void, _ body: @escaping () -> Void) {
        admission.perform(rejected, body)
    }

    func cleanup(key: MediaDecodeCleanupKey? = nil, _ body: @escaping () -> Void) {
        admission.cleanup(key: key, body)
    }
}

final class MediaDecodeStreamBudget {
    private let lock = NSLock()
    private let maximum: Int
    private let reservedForAudio: Int
    private var count = 0
    private var audioCount = 0

    init(maximum: Int, reservedForAudio: Int = 0) {
        self.maximum = maximum
        self.reservedForAudio = reservedForAudio
    }

    func reserve(audio: Bool = false) -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard count < maximum, audio || count - audioCount < maximum - reservedForAudio else { return false }
        count += 1
        if audio { audioCount += 1 }
        return true
    }

    func release(audio: Bool = false) {
        lock.lock(); defer { lock.unlock() }
        count -= 1
        if audio { audioCount -= 1 }
    }
}

final class MediaDecodeSurfaceBudget {
    private let maximumBytes: Int
    private let maximumResidentBytes: Int
    private let residentBytes: () -> Int
    private let maximumSurfaceBytes: Int
    private let maximumSurfacesPerOwner: Int
    private let lock = NSCondition()
    private var reservations: [UUID: [UInt32: (bytes: Int, leases: Int)]] = [:]
    private var working: [UUID: Int] = [:]
    private var headroom: [UUID: Int] = [:]
    private var output: [UUID: Int] = [:]
    private var pendingWorking: [UUID: Int] = [:]
    private var pendingSurfaces: [UUID: Int] = [:]
    private var pendingBytes = 0
    private var bytes = 0
    private var residentOverhead: Int
    var reservedBytes: Int { lock.lock(); defer { lock.unlock() }; return bytes }

    init(maximumBytes: Int, maximumSurfaceBytes: Int, maximumSurfacesPerOwner: Int = 64, maximumResidentBytes: Int = Int.max, residentBytes: @escaping () -> Int = { 0 }) {
        self.maximumBytes = max(0, maximumBytes)
        self.maximumResidentBytes = max(0, maximumResidentBytes)
        self.residentBytes = residentBytes
        self.residentOverhead = max(0, residentBytes())
        self.maximumSurfaceBytes = max(0, maximumSurfaceBytes)
        self.maximumSurfacesPerOwner = max(0, maximumSurfacesPerOwner)
    }

    private func fitsResidentMemory(_ additionalBytes: Int) -> Bool {
        let resident = max(0, residentBytes())
        residentOverhead = min(residentOverhead, resident)
        let available = max(0, maximumResidentBytes - residentOverhead)
        let residentAvailable = max(0, maximumResidentBytes - resident)
        return additionalBytes <= max(0, available - bytes) && additionalBytes <= max(0, residentAvailable - pendingBytes)
    }

    private func outputCharge(_ owner: UUID, output: Int? = nil, headroom: Int? = nil) -> (charged: Int, unused: Int) {
        let output = output ?? self.output[owner] ?? 0
        let headroom = headroom ?? self.headroom[owner] ?? 0
        return (max(output, headroom), max(0, headroom - output))
    }

    private func outputGrowth(_ owner: UUID, output: Int? = nil, headroom: Int? = nil) -> Int {
        outputCharge(owner, output: output, headroom: headroom).charged - outputCharge(owner).charged
    }

    private func updateOutput(_ owner: UUID, output: Int? = nil, headroom: Int? = nil) {
        let previous = outputCharge(owner)
        let next = outputCharge(owner, output: output, headroom: headroom)
        if let output { self.output[owner] = output > 0 ? output : nil }
        if let headroom { self.headroom[owner] = headroom > 0 ? headroom : nil }
        bytes += next.charged - previous.charged
        pendingBytes += next.unused - previous.unused
        if next.charged < previous.charged { lock.broadcast() }
    }

    func reserveWorking(owner: UUID, bytes: Int, outputHeadroom: Int = 0) -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard bytes > 0, outputHeadroom >= 0, working[owner] == nil else { return false }
        let growth = bytes + outputGrowth(owner, headroom: outputHeadroom)
        guard growth <= maximumBytes - self.bytes, fitsResidentMemory(growth) else { return false }
        pendingWorking[owner] = bytes
        pendingBytes += bytes
        working[owner] = bytes
        self.bytes += bytes
        updateOutput(owner, headroom: outputHeadroom)
        return true
    }

    func resizeWorking(owner: UUID, bytes: Int, outputHeadroom: Int? = nil) -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard bytes > 0, outputHeadroom.map({ $0 >= 0 }) ?? true, let previous = working[owner] else { return false }
        let growth = bytes - previous + outputGrowth(owner, headroom: outputHeadroom)
        guard growth <= maximumBytes - self.bytes, fitsResidentMemory(max(0, growth)) else { return false }
        updatePendingWorking(owner: owner, previous: previous, bytes: bytes)
        working[owner] = bytes
        self.bytes += bytes - previous
        if let outputHeadroom { updateOutput(owner, headroom: outputHeadroom) }
        if growth < 0 { lock.broadcast() }
        return true
    }

    func outputHeadroom(owner: UUID) -> Int {
        lock.lock(); defer { lock.unlock() }
        return headroom[owner] ?? 0
    }

    func waitForWorking(owner: UUID, bytes: Int, cancelled: () -> Bool) -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard bytes > 0, bytes <= maximumBytes else { return false }
        let deadline = Date(timeIntervalSinceNow: 0.05)
        while !cancelled() {
            let previous = working[owner] ?? 0
            let additional = bytes - previous
            if additional <= maximumBytes - self.bytes, fitsResidentMemory(max(0, additional)) {
                updatePendingWorking(owner: owner, previous: previous, bytes: bytes)
                working[owner] = bytes
                self.bytes += additional
                if additional < 0 { lock.broadcast() }
                return true
            }
            guard Date() < deadline else { return false }
            _ = lock.wait(until: min(deadline, Date(timeIntervalSinceNow: 0.005)))
        }
        return false
    }

    private func updatePendingWorking(owner: UUID, previous: Int, bytes: Int) {
        let pending = pendingWorking[owner] ?? 0
        let updated = min(bytes, pending + max(0, bytes - previous))
        pendingBytes += updated - pending
        pendingWorking[owner] = updated
    }

    func materializeWorking(owner: UUID) {
        lock.lock(); defer { lock.unlock() }
        pendingBytes -= pendingWorking.removeValue(forKey: owner) ?? 0
        lock.broadcast()
    }

    func releaseWorking(owner: UUID) {
        lock.lock(); defer { lock.unlock() }
        if headroom[owner] != nil { updateOutput(owner, headroom: 0) }
        guard let bytes = working.removeValue(forKey: owner) else { return }
        self.bytes -= bytes
        pendingBytes -= pendingWorking.removeValue(forKey: owner) ?? 0
        lock.broadcast()
    }

    func reserveAllocation(owner: UUID, bytes: Int) -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard bytes > 0, bytes <= maximumSurfaceBytes, pendingSurfaces[owner] == nil else { return false }
        let current = output[owner] ?? 0
        let growth = outputGrowth(owner, output: current + bytes)
        guard growth <= maximumBytes - self.bytes, fitsResidentMemory(growth) else { return false }
        pendingSurfaces[owner] = bytes
        pendingBytes += bytes
        updateOutput(owner, output: current + bytes)
        return true
    }

    private func removeAllocation(owner: UUID) -> Int? {
        guard let bytes = pendingSurfaces.removeValue(forKey: owner) else { return nil }
        pendingBytes -= bytes
        updateOutput(owner, output: (output[owner] ?? 0) - bytes)
        lock.broadcast()
        return bytes
    }

    func releaseAllocation(owner: UUID) {
        lock.lock(); defer { lock.unlock() }
        _ = removeAllocation(owner: owner)
    }

    func reserve(owner: UUID, surface: UInt32, bytes: Int) -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard surface != 0, bytes > 0, bytes <= maximumSurfaceBytes else { return false }
        let allocation = removeAllocation(owner: owner)
        if let allocation, bytes > allocation { return false }
        if let previous = reservations[owner]?[surface] {
            guard previous.bytes == bytes else { return false }
            reservations[owner]?[surface] = (bytes, previous.leases + 1)
            return true
        }
        let current = output[owner] ?? 0
        let growth = outputGrowth(owner, output: current + bytes)
        guard (reservations[owner]?.count ?? 0) < maximumSurfacesPerOwner,
              growth <= maximumBytes - self.bytes, allocation != nil || fitsResidentMemory(growth) else { return false }
        reservations[owner, default: [:]][surface] = (bytes, 1)
        updateOutput(owner, output: current + bytes)
        return true
    }

    func release(owner: UUID, surface: UInt32) {
        lock.lock(); defer { lock.unlock() }
        guard let previous = reservations[owner]?[surface] else { return }
        if previous.leases > 1 {
            reservations[owner]?[surface] = (previous.bytes, previous.leases - 1)
        } else {
            reservations[owner]?.removeValue(forKey: surface)
            if reservations[owner]?.isEmpty == true { reservations.removeValue(forKey: owner) }
            updateOutput(owner, output: (output[owner] ?? 0) - previous.bytes)
            lock.broadcast()
        }
    }

    func release(owner: UUID) {
        lock.lock(); defer { lock.unlock() }
        _ = removeAllocation(owner: owner)
        guard let surfaces = reservations.removeValue(forKey: owner) else { return }
        updateOutput(owner, output: (output[owner] ?? 0) - surfaces.values.reduce(0) { $0 + $1.bytes })
        lock.broadcast()
    }
}

enum MediaDecodeAudioFormat {
    static func accepts(sampleRate: Int32, channels: Int32, expectedRate: Int32, expectedChannels: Int32) -> Bool {
        return (8000 ... 192000).contains(sampleRate) && (1 ... 2).contains(channels) && sampleRate == expectedRate && channels == expectedChannels
    }
}
