import Cocoa
import CoreMedia

public final class ImageDisplayScope {
    public let id: Int

    fileprivate init(id: Int) {
        self.id = id
    }

    deinit {
        ScopedImageCache.scopeClosed(id)
    }
}

final class PurgeableImageStore {
    private static let tag = Int32(VM_MEMORY_CGIMAGE) << 24

    private struct Slice {
        let offset: Int
        let length: Int
        let width: Int
        let height: Int
        let bytesPerRow: Int
        let colorSpace: CGColorSpace
        let bitmapInfo: CGBitmapInfo
        let shouldInterpolate: Bool
        let intent: CGColorRenderingIntent
    }

    private let slices: [Slice]
    private let address: vm_address_t
    private let size: vm_size_t
    static let heapRestoreLimit = 64 * 1024
    static let sharedRegionLimit = 256 * 1024
    private static let sliceAlignment = 64

    var regionSize: Int {
        return Int(size)
    }

    var isShared: Bool {
        return slices.count > 1
    }

    var restoresToHeap: Bool {
        guard let slice = slices.first, !isShared else {
            return true
        }
        return slice.length <= PurgeableImageStore.heapRestoreLimit && Int(size) - slice.length > slice.length / 8
    }
    private let lock = NSLock()
    private var pins: Int = 0
    private var purged: Bool = false
    private var deallocated: Bool = false

    static func canStore(_ image: CGImage) -> Bool {
        guard let colorSpace = image.colorSpace, colorSpace.model == .rgb, !CGColorSpaceUsesExtendedRange(colorSpace) else {
            return false
        }
        if #available(macOS 11.0, *), CGColorSpaceUsesITUR_2100TF(colorSpace) {
            return false
        }
        return image.bitsPerComponent == 8 && image.bitsPerPixel == 32 && image.decode == nil && !image.isMask && image.width > 0 && image.height > 0 && image.bytesPerRow >= image.width * 4
    }

    static func pixelData(_ image: CGImage) -> CFData? {
        guard canStore(image), let data = image.dataProvider?.data, CFDataGetLength(data) >= image.bytesPerRow * image.height else {
            return nil
        }
        return data
    }

    convenience init?(copying image: CGImage) {
        guard let data = PurgeableImageStore.pixelData(image) else {
            return nil
        }
        self.init(copying: [(image, data)])
    }

    init?(copying images: [(CGImage, CFData)]) {
        guard !images.isEmpty else {
            return nil
        }
        let alignment = PurgeableImageStore.sliceAlignment
        var slices: [Slice] = []
        var offset = 0
        for (image, _) in images {
            guard let colorSpace = image.colorSpace else {
                return nil
            }
            let length = image.bytesPerRow * image.height
            slices.append(Slice(offset: offset, length: length, width: image.width, height: image.height, bytesPerRow: image.bytesPerRow, colorSpace: colorSpace, bitmapInfo: image.bitmapInfo, shouldInterpolate: image.shouldInterpolate, intent: image.renderingIntent))
            offset += (length + alignment - 1) & ~(alignment - 1)
        }
        let pageMask = Int(vm_page_size) - 1
        let size = vm_size_t((offset + pageMask) & ~pageMask)
        var address: vm_address_t = 0
        guard vm_allocate(mach_task_self_, &address, size, VM_FLAGS_ANYWHERE | VM_FLAGS_PURGABLE | PurgeableImageStore.tag) == KERN_SUCCESS else {
            return nil
        }
        var copied = true
        for (index, (_, data)) in images.enumerated() {
            let slice = slices[index]
            guard CFDataGetLength(data) >= slice.length, let source = CFDataGetBytePtr(data), let destination = UnsafeMutableRawPointer(bitPattern: address + vm_address_t(slice.offset)) else {
                copied = false
                break
            }
            memcpy(destination, source, slice.length)
        }
        guard copied else {
            vm_deallocate(mach_task_self_, address, size)
            return nil
        }
        self.slices = slices
        self.address = address
        self.size = size
        var state = VM_PURGABLE_VOLATILE
        _ = vm_purgable_control(mach_task_self_, address, VM_PURGABLE_SET_STATE, &state)
    }

    deinit {
        if !deallocated {
            vm_deallocate(mach_task_self_, address, size)
        }
    }

    func deallocateRegion() {
        lock.lock()
        defer { lock.unlock() }
        guard pins == 0, !deallocated else {
            return
        }
        deallocated = true
        purged = true
        vm_deallocate(mach_task_self_, address, size)
    }

    func makeImage() -> CGImage? {
        guard !isShared, let slice = slices.first else {
            return nil
        }
        lock.lock()
        if pins == 0 {
            guard !purged else {
                lock.unlock()
                return nil
            }
            var state = VM_PURGABLE_NONVOLATILE
            if vm_purgable_control(mach_task_self_, address, VM_PURGABLE_SET_STATE, &state) != KERN_SUCCESS || state & VM_PURGABLE_STATE_MASK == VM_PURGABLE_EMPTY {
                purged = true
                lock.unlock()
                return nil
            }
        }
        pins += 1
        lock.unlock()

        guard let bytes = UnsafeRawPointer(bitPattern: address) else {
            unpin()
            return nil
        }
        let info = Unmanaged.passRetained(self).toOpaque()
        guard let provider = CGDataProvider(dataInfo: info, data: bytes, size: slice.length, releaseData: { info, _, _ in
            if let info = info {
                Unmanaged<PurgeableImageStore>.fromOpaque(info).takeRetainedValue().unpin()
            }
        }) else {
            Unmanaged<PurgeableImageStore>.fromOpaque(info).release()
            unpin()
            return nil
        }
        return CGImage(width: slice.width, height: slice.height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: slice.bytesPerRow, space: slice.colorSpace, bitmapInfo: slice.bitmapInfo, provider: provider, decode: nil, shouldInterpolate: slice.shouldInterpolate, intent: slice.intent)
    }

    func makeHeapImage(slice index: Int = 0) -> CGImage? {
        guard index >= 0, index < slices.count else {
            return nil
        }
        let slice = slices[index]
        lock.lock()
        defer { lock.unlock() }
        guard !purged else {
            return nil
        }
        if pins == 0 {
            var state = VM_PURGABLE_NONVOLATILE
            if vm_purgable_control(mach_task_self_, address, VM_PURGABLE_SET_STATE, &state) != KERN_SUCCESS || state & VM_PURGABLE_STATE_MASK == VM_PURGABLE_EMPTY {
                purged = true
                return nil
            }
        }
        let data = UnsafePointer<UInt8>(bitPattern: address + vm_address_t(slice.offset)).flatMap { CFDataCreate(nil, $0, slice.length) }
        if pins == 0 && (data == nil || isShared) {
            var state = VM_PURGABLE_VOLATILE
            _ = vm_purgable_control(mach_task_self_, address, VM_PURGABLE_SET_STATE, &state)
        }
        guard let data, let provider = CGDataProvider(data: data) else {
            return nil
        }
        return CGImage(width: slice.width, height: slice.height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: slice.bytesPerRow, space: slice.colorSpace, bitmapInfo: slice.bitmapInfo, provider: provider, decode: nil, shouldInterpolate: slice.shouldInterpolate, intent: slice.intent)
    }

    private func unpin() {
        lock.lock()
        pins -= 1
        if pins == 0 && !purged {
            var state = VM_PURGABLE_VOLATILE
            _ = vm_purgable_control(mach_task_self_, address, VM_PURGABLE_SET_STATE, &state)
        }
        lock.unlock()
    }

    var isPurged: Bool {
        lock.lock()
        defer { lock.unlock() }
        if !purged && pins == 0 {
            var state: Int32 = 0
            if vm_purgable_control(mach_task_self_, address, VM_PURGABLE_GET_STATE, &state) == KERN_SUCCESS, state & VM_PURGABLE_STATE_MASK == VM_PURGABLE_EMPTY {
                purged = true
            }
        }
        return purged
    }

    var isVolatile: Bool {
        lock.lock()
        defer { lock.unlock() }
        guard !deallocated else {
            return false
        }
        var state: Int32 = 0
        guard vm_purgable_control(mach_task_self_, address, VM_PURGABLE_GET_STATE, &state) == KERN_SUCCESS else {
            return false
        }
        return state & VM_PURGABLE_STATE_MASK == VM_PURGABLE_VOLATILE
    }

    func simulatePurge() {
        lock.lock()
        defer { lock.unlock() }
        guard pins == 0, !deallocated else {
            return
        }
        var state = VM_PURGABLE_EMPTY
        _ = vm_purgable_control(mach_task_self_, address, VM_PURGABLE_SET_STATE, &state)
    }
}

public final class ScopedImageCache {
    private struct Entry {
        var image: CGImage?
        var store: PurgeableImageStore?
        var storeSlice: Int = 0
        let sampleBuffer: CMSampleBuffer?
        let imageCost: Int
        var cost: Int
        let generation: Int
        var lastUsed: CFAbsoluteTime
        var scopes: Set<Int>
        var orphanedAt: CFAbsoluteTime?
        var volatileRejected: Bool = false
    }

    private struct VolatileCandidate {
        let key: Int
        let generation: Int
        let lastUsed: CFAbsoluteTime
        let image: CGImage
        let store: PurgeableImageStore?
    }

    private struct PreparedStore {
        let key: Int
        let generation: Int
        let lastUsed: CFAbsoluteTime
        let store: PurgeableImageStore
        let slice: Int
    }

    private final class WeakCache {
        weak var value: ScopedImageCache?
        init(_ value: ScopedImageCache) {
            self.value = value
        }
    }

    static let volatileMinimumCost = 8 * 1024

    public let countLimit: Int
    public let byteLimit: Int
    public let volatileByteLimit: Int
    public let idleTimeout: TimeInterval
    public let closedScopeGrace: TimeInterval
    public let volatileAfter: TimeInterval
    private let sweepInterval: TimeInterval
    private let clock: () -> CFAbsoluteTime

    private let lock = NSLock()
    private var entries: [Int: Entry] = [:]
    private var keysByImage: [ObjectIdentifier: [Int]] = [:]
    private var keysByScope: [Int: Set<Int>] = [:]
    private var totalCost: Int = 0
    private var volatileCost: Int = 0
    private var volatileEntryCount: Int = 0
    private var generation: Int = 0
    private var sweepTimer: DispatchSourceTimer?
    private var sweepScheduledAt: CFAbsoluteTime?
    private let sweepQueue = DispatchQueue(label: "org.telegram.scopedImageCache.sweep", qos: .utility)

    public init(countLimit: Int, byteLimit: Int, volatileByteLimit: Int? = nil, idleTimeout: TimeInterval, closedScopeGrace: TimeInterval, volatileAfter: TimeInterval = .infinity, sweepInterval: TimeInterval = 60, clock: @escaping () -> CFAbsoluteTime = CFAbsoluteTimeGetCurrent) {
        self.countLimit = countLimit
        self.byteLimit = byteLimit
        self.volatileByteLimit = volatileByteLimit ?? (byteLimit > Int.max / 4 ? Int.max : byteLimit * 4)
        self.idleTimeout = idleTimeout
        self.closedScopeGrace = closedScopeGrace
        self.volatileAfter = volatileAfter
        self.sweepInterval = sweepInterval
        self.clock = clock
        ScopedImageCache.register(self)
    }

    deinit {
        sweepTimer?.cancel()
    }

    public func setImage(_ image: CGImage, sampleBuffer: CMSampleBuffer?, forKey key: Int) {
        let cost = image.bytesPerRow * image.height
        var released: [Entry] = []

        lock.lock()
        if let previous = removeEntry(key) {
            released.append(previous)
        }
        generation += 1
        entries[key] = Entry(image: image, store: nil, sampleBuffer: sampleBuffer, imageCost: cost, cost: cost, generation: generation, lastUsed: clock(), scopes: [], orphanedAt: nil)
        keysByImage[ObjectIdentifier(image), default: []].append(key)
        totalCost += cost
        released.append(contentsOf: evictIfNeeded())
        ensureSweepTimer(forDelay: min(idleTimeout, volatileAfter))
        lock.unlock()

        released.removeAll()
    }

    public func image(forKey key: Int) -> (CGImage, CMSampleBuffer?)? {
        var released: Entry?
        lock.lock()
        guard let entry = entries[key] else {
            lock.unlock()
            return nil
        }
        if let image = entry.image {
            entries[key]?.lastUsed = clock()
            lock.unlock()
            return (image, entry.sampleBuffer)
        }
        if let store = entry.store {
            let toHeap = store.restoresToHeap
            if let image = toHeap ? store.makeHeapImage(slice: entry.storeSlice) : store.makeImage() {
                let cost = toHeap ? entry.imageCost : max(entry.imageCost, store.regionSize)
                entries[key]?.image = image
                if toHeap {
                    entries[key]?.store = nil
                    entries[key]?.storeSlice = 0
                }
                entries[key]?.cost = cost
                volatileCost -= entry.cost
                volatileEntryCount -= 1
                totalCost += cost
                entries[key]?.lastUsed = clock()
                keysByImage[ObjectIdentifier(image), default: []].append(key)
                let evicted = evictIfNeeded()
                ensureSweepTimer(forDelay: min(idleTimeout, volatileAfter))
                lock.unlock()
                if toHeap && !store.isShared {
                    sweepQueue.async {
                        store.deallocateRegion()
                    }
                }
                withExtendedLifetime(evicted) {}
                return (image, entry.sampleBuffer)
            }
        }
        released = removeEntry(key)
        if entries.isEmpty {
            stopSweepTimer()
        }
        lock.unlock()
        released = nil
        return nil
    }

    public func removeImage(forKey key: Int) {
        lock.lock()
        let removed = removeEntry(key)
        if entries.isEmpty {
            stopSweepTimer()
        }
        lock.unlock()
        _ = removed
    }

    public func removeAll() {
        lock.lock()
        let removed = entries
        entries.removeAll()
        keysByImage.removeAll()
        keysByScope.removeAll()
        totalCost = 0
        volatileCost = 0
        volatileEntryCount = 0
        stopSweepTimer()
        lock.unlock()
        _ = removed
    }

    @discardableResult
    public func removeUnused() -> Int {
        var released: [Entry] = []
        var candidates: [VolatileCandidate] = []
        var bytes = 0
        lock.lock()
        var unused: [Int] = []
        for key in entries.keys where isSolelyOwned(key) {
            guard let entry = entries[key], let image = entry.image else {
                continue
            }
            if volatileAfter.isFinite, entry.sampleBuffer == nil, !entry.volatileRejected, entry.imageCost >= ScopedImageCache.volatileMinimumCost, entry.store != nil || PurgeableImageStore.canStore(image) {
                candidates.append(VolatileCandidate(key: key, generation: entry.generation, lastUsed: entry.lastUsed, image: image, store: entry.store))
            } else {
                unused.append(key)
            }
        }
        for key in unused {
            if let entry = removeEntry(key) {
                bytes += entry.cost
                released.append(entry)
            }
        }
        if entries.isEmpty {
            stopSweepTimer()
        } else if candidates.isEmpty {
            rescheduleSweepTimer(now: clock())
        }
        lock.unlock()
        released.removeAll()
        if !candidates.isEmpty {
            makeVolatile(&candidates)
        }
        return bytes
    }

    var count: Int {
        lock.lock()
        defer { lock.unlock() }
        return entries.count
    }

    var cost: Int {
        lock.lock()
        defer { lock.unlock() }
        return totalCost + volatileCost
    }

    var residentCost: Int {
        lock.lock()
        defer { lock.unlock() }
        return totalCost
    }

    var residentCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return entries.count - volatileEntryCount
    }

    var isSweeping: Bool {
        lock.lock()
        defer { lock.unlock() }
        return sweepTimer != nil
    }

    var volatileCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return entries.values.filter { $0.image == nil }.count
    }

    var volatileRegionCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return Set(entries.values.compactMap { $0.image == nil ? $0.store.map(ObjectIdentifier.init) : nil }).count
    }

    func isVolatile(forKey key: Int) -> Bool {
        lock.lock()
        let store = entries[key]?.image == nil ? entries[key]?.store : nil
        lock.unlock()
        return store?.isVolatile ?? false
    }

    func simulatePurge(forKey key: Int) {
        lock.lock()
        let store = entries[key]?.store
        lock.unlock()
        store?.simulatePurge()
    }

    func sweep() {
        let now = clock()
        var released: [Entry] = []
        var candidates: [VolatileCandidate] = []

        lock.lock()
        if let scheduled = sweepScheduledAt, scheduled <= CFAbsoluteTimeGetCurrent() {
            sweepScheduledAt = nil
        }
        let expired = entries.compactMap { key, entry -> Int? in
            if now - entry.lastUsed >= idleTimeout {
                return key
            }
            if let orphanedAt = entry.orphanedAt, now - orphanedAt >= closedScopeGrace {
                return key
            }
            if entry.image == nil, entry.store?.isPurged != false {
                return key
            }
            return nil
        }
        for key in expired {
            if let entry = removeEntry(key) {
                released.append(entry)
            }
        }
        if volatileAfter.isFinite {
            for key in entries.keys where isSolelyOwned(key) {
                guard let entry = entries[key], let image = entry.image, entry.sampleBuffer == nil, !entry.volatileRejected, now - entry.lastUsed >= volatileAfter else {
                    continue
                }
                if entry.store == nil && !PurgeableImageStore.canStore(image) {
                    continue
                }
                candidates.append(VolatileCandidate(key: key, generation: entry.generation, lastUsed: entry.lastUsed, image: image, store: entry.store))
            }
        }
        if entries.isEmpty {
            stopSweepTimer()
        } else if candidates.isEmpty {
            rescheduleSweepTimer(now: now)
        }
        lock.unlock()

        released.removeAll()
        if !candidates.isEmpty {
            makeVolatile(&candidates)
        }
    }

    private func makeVolatile(_ candidates: inout [VolatileCandidate]) {
        var prepared: [PreparedStore] = []
        var rejected: [(key: Int, generation: Int)] = []
        var small: [(candidate: VolatileCandidate, data: CFData)] = []
        for candidate in candidates {
            if candidate.store == nil, candidate.image.bytesPerRow * candidate.image.height < ScopedImageCache.volatileMinimumCost {
                if let data = PurgeableImageStore.pixelData(candidate.image) {
                    small.append((candidate, data))
                } else {
                    rejected.append((candidate.key, candidate.generation))
                }
            } else if let store = candidate.store ?? PurgeableImageStore(copying: candidate.image) {
                prepared.append(PreparedStore(key: candidate.key, generation: candidate.generation, lastUsed: candidate.lastUsed, store: store, slice: 0))
            } else {
                rejected.append((candidate.key, candidate.generation))
            }
        }
        candidates.removeAll()
        var batch: [(candidate: VolatileCandidate, data: CFData)] = []
        var batchBytes = 0
        let flush = {
            if !batch.isEmpty {
                if let store = PurgeableImageStore(copying: batch.map { ($0.candidate.image, $0.data) }) {
                    for (index, item) in batch.enumerated() {
                        prepared.append(PreparedStore(key: item.candidate.key, generation: item.candidate.generation, lastUsed: item.candidate.lastUsed, store: store, slice: index))
                    }
                } else {
                    rejected.append(contentsOf: batch.map { ($0.candidate.key, $0.candidate.generation) })
                }
            }
            batch.removeAll()
            batchBytes = 0
        }
        for item in small {
            let length = item.candidate.image.bytesPerRow * item.candidate.image.height
            if batchBytes + length > PurgeableImageStore.sharedRegionLimit {
                flush()
            }
            batch.append(item)
            batchBytes += length
        }
        flush()
        small.removeAll()

        var dropped: [CGImage] = []
        lock.lock()
        for item in rejected where entries[item.key]?.generation == item.generation {
            entries[item.key]?.volatileRejected = true
        }
        for item in prepared {
            guard entries[item.key]?.generation == item.generation, entries[item.key]?.lastUsed == item.lastUsed, isSolelyOwned(item.key), let image = entries[item.key]?.image else {
                continue
            }
            entries[item.key]?.image = nil
            entries[item.key]?.store = item.store
            entries[item.key]?.storeSlice = item.slice
            if let entry = entries[item.key] {
                totalCost -= entry.cost
                volatileCost += entry.imageCost
                volatileEntryCount += 1
                entries[item.key]?.cost = entry.imageCost
            }
            forget(image, key: item.key)
            dropped.append(image)
        }
        let evicted = evictIfNeeded()
        rescheduleSweepTimer(now: clock())
        lock.unlock()

        withExtendedLifetime(evicted) {}
        dropped.removeAll()
        prepared.removeAll()
    }

    private func isSolelyOwned(_ key: Int) -> Bool {
        return ScopedImageCache.imageRetainCount(entries, key) <= ScopedImageCache.soleOwnerRetainCount
    }

    @inline(never)
    private static func imageRetainCount(_ entries: [Int: Entry], _ key: Int) -> Int {
        guard let image = entries[key]?.image else {
            return Int.max
        }
        return CFGetRetainCount(image)
    }

    private static let soleOwnerRetainCount: Int = {
        let entries = probeEntries()
        return entries.isEmpty ? 0 : imageRetainCount(entries, 0)
    }()

    @inline(never)
    private static func probeEntries() -> [Int: Entry] {
        guard let context = CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue), let image = context.makeImage() else {
            return [:]
        }
        return [0: Entry(image: image, store: nil, sampleBuffer: nil, imageCost: 0, cost: 0, generation: 0, lastUsed: 0, scopes: [], orphanedAt: nil)]
    }

    private func contains(_ image: CGImage) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return keysByImage[ObjectIdentifier(image)] != nil
    }

    private func attach(_ image: CGImage, to scope: Int) {
        lock.lock()
        if let keys = keysByImage[ObjectIdentifier(image)] {
            let now = clock()
            for key in keys where entries[key] != nil {
                entries[key]?.lastUsed = now
                entries[key]?.orphanedAt = nil
                if entries[key]?.scopes.insert(scope).inserted == true {
                    keysByScope[scope, default: []].insert(key)
                }
            }
        }
        lock.unlock()
    }

    private func closeScope(_ scope: Int) {
        var released: [Entry] = []
        var orphaned = false

        lock.lock()
        if let keys = keysByScope.removeValue(forKey: scope) {
            let now = clock()
            for key in keys {
                guard entries[key]?.scopes.remove(scope) != nil, entries[key]?.scopes.isEmpty == true else {
                    continue
                }
                if closedScopeGrace <= 0 {
                    if let entry = removeEntry(key) {
                        released.append(entry)
                    }
                } else {
                    entries[key]?.orphanedAt = now
                    orphaned = true
                }
            }
        }
        if entries.isEmpty {
            stopSweepTimer()
        }
        lock.unlock()

        if orphaned {
            sweepQueue.asyncAfter(deadline: .now() + closedScopeGrace) { [weak self] in
                self?.sweep()
            }
        }
        released.removeAll()
    }

    private func removeEntry(_ key: Int) -> Entry? {
        guard let entry = entries.removeValue(forKey: key) else {
            return nil
        }
        if entry.image == nil {
            volatileCost -= entry.cost
            volatileEntryCount -= 1
        } else {
            totalCost -= entry.cost
        }
        if let image = entry.image {
            forget(image, key: key)
        }
        for scope in entry.scopes {
            keysByScope[scope]?.remove(key)
            if keysByScope[scope]?.isEmpty == true {
                keysByScope.removeValue(forKey: scope)
            }
        }
        return entry
    }

    private func forget(_ image: CGImage, key: Int) {
        let imageId = ObjectIdentifier(image)
        if var keys = keysByImage[imageId] {
            keys.removeAll(where: { $0 == key })
            keysByImage[imageId] = keys.isEmpty ? nil : keys
        }
    }

    private var isOverLimit: Bool {
        return entries.count - volatileEntryCount > countLimit || totalCost > byteLimit || volatileCost > volatileByteLimit
    }

    private func isEvictable(_ entry: Entry) -> Bool {
        if entry.image == nil {
            return volatileCost > volatileByteLimit
        }
        return entries.count - volatileEntryCount > countLimit || totalCost > byteLimit
    }

    private func evictIfNeeded() -> [Entry] {
        guard isOverLimit else {
            return []
        }
        let evictsFirst: ((key: Int, value: Entry), (key: Int, value: Entry)) -> Bool = { lhs, rhs in
            let lhsOrphaned = lhs.value.orphanedAt != nil
            let rhsOrphaned = rhs.value.orphanedAt != nil
            if lhsOrphaned != rhsOrphaned {
                return lhsOrphaned
            }
            return lhs.value.lastUsed < rhs.value.lastUsed
        }
        var released: [Entry] = []
        var first: (key: Int, value: Entry)?
        for candidate in entries where isEvictable(candidate.value) {
            if let current = first, !evictsFirst(candidate, current) {
                continue
            }
            first = candidate
        }
        if let first, let entry = removeEntry(first.key) {
            released.append(entry)
        }
        guard isOverLimit else {
            return released
        }
        for (key, entry) in entries.sorted(by: evictsFirst) {
            if !isOverLimit {
                break
            }
            if isEvictable(entry), let removed = removeEntry(key) {
                released.append(removed)
            }
        }
        return released
    }

    private func nextSweepDelay(now: CFAbsoluteTime) -> TimeInterval? {
        guard !entries.isEmpty else {
            return nil
        }
        var earliest = TimeInterval.infinity
        for entry in entries.values {
            let idleRemaining = (entry.lastUsed + idleTimeout) - now
            if idleRemaining < earliest {
                earliest = idleRemaining
            }
            if let orphanedAt = entry.orphanedAt {
                let graceRemaining = (orphanedAt + closedScopeGrace) - now
                if graceRemaining < earliest {
                    earliest = graceRemaining
                }
            }
            if entry.image == nil, entry.store?.isPurged != false {
                earliest = 0
            } else if volatileAfter.isFinite, let image = entry.image, entry.sampleBuffer == nil, !entry.volatileRejected, entry.store != nil || PurgeableImageStore.canStore(image) {
                let volatileRemaining = (entry.lastUsed + volatileAfter) - now
                if volatileRemaining < earliest {
                    earliest = volatileRemaining
                }
            }
        }
        guard earliest.isFinite else {
            return nil
        }
        return max(sweepInterval, max(0, earliest))
    }

    private func ensureSweepTimer(forDelay candidateDelay: TimeInterval) {
        guard !entries.isEmpty else {
            stopSweepTimer()
            return
        }
        guard candidateDelay.isFinite else {
            return
        }
        let delay = max(sweepInterval, max(0, candidateDelay))
        let targetWall = CFAbsoluteTimeGetCurrent() + delay
        if sweepTimer != nil, let scheduled = sweepScheduledAt, scheduled <= targetWall + 0.05 {
            return
        }
        armSweepTimer(delay: delay, targetWall: targetWall)
    }

    private func rescheduleSweepTimer(now: CFAbsoluteTime) {
        guard let delay = nextSweepDelay(now: now) else {
            stopSweepTimer()
            return
        }
        armSweepTimer(delay: delay, targetWall: CFAbsoluteTimeGetCurrent() + delay)
    }

    private func armSweepTimer(delay: TimeInterval, targetWall: CFAbsoluteTime) {
        let timer: DispatchSourceTimer
        if let existing = sweepTimer {
            timer = existing
        } else {
            let created = DispatchSource.makeTimerSource(queue: sweepQueue)
            created.setEventHandler { [weak self] in
                self?.sweep()
            }
            created.resume()
            sweepTimer = created
            timer = created
        }
        let leewayMs = Int(min(delay, 60) * 100)
        timer.schedule(deadline: .now() + delay, leeway: .milliseconds(leewayMs))
        sweepScheduledAt = targetWall
    }

    private func stopSweepTimer() {
        sweepTimer?.cancel()
        sweepTimer = nil
        sweepScheduledAt = nil
    }
}

extension ScopedImageCache {
    private static let registryLock = NSLock()
    private static var registry: [WeakCache] = []
    private static var nextScopeId: Int = 0
    private static var scopeKey: UInt8 = 0

    private static func register(_ cache: ScopedImageCache) {
        registryLock.lock()
        registry.removeAll(where: { $0.value == nil })
        registry.append(WeakCache(cache))
        registryLock.unlock()
    }

    private static var liveCaches: [ScopedImageCache] {
        registryLock.lock()
        defer { registryLock.unlock() }
        return registry.compactMap { $0.value }
    }

    @discardableResult
    public static func removeUnusedFromAll() -> Int {
        return liveCaches.reduce(0) { $0 + $1.removeUnused() }
    }

    public static func noteDisplayed(_ image: CGImage, in view: NSView) {
        let holders = liveCaches.filter { $0.contains(image) }
        guard !holders.isEmpty, let scope = displayScope(for: view) else {
            return
        }
        for cache in holders {
            cache.attach(image, to: scope.id)
        }
    }

    static func displayScope(for view: NSView) -> ImageDisplayScope? {
        guard let window = view.window else {
            return nil
        }
        var anchor: AnyObject = window
        var current: NSView? = view
        while let candidate = current {
            if candidate is NSScrollView {
                anchor = candidate
            }
            current = candidate.superview
        }
        if let scope = objc_getAssociatedObject(anchor, &scopeKey) as? ImageDisplayScope {
            return scope
        }
        registryLock.lock()
        nextScopeId += 1
        let scope = ImageDisplayScope(id: nextScopeId)
        registryLock.unlock()
        objc_setAssociatedObject(anchor, &scopeKey, scope, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        return scope
    }

    fileprivate static func scopeClosed(_ scope: Int) {
        for cache in liveCaches {
            cache.closeScope(scope)
        }
    }
}
