import Foundation
import LottieRenderCore
import PlatformServices

public typealias LottieRenderOptions = LottieRenderCore.LottieRenderOptions

public final class LottieRenderPool {
    private static let installLock = NSLock()
    private static var installed: LottieRenderPool?
    public let client: LottieIsolatedClient
    public let frameSource: LottieFrameSource
    public static var shared: LottieRenderPool? { installLock.withLock { installed } }

    package init(client: LottieIsolatedClient) {
        self.client = client
        self.frameSource = LottieFrameSource(client: client)
    }

    @discardableResult
    public static func install(log: ((String) -> Void)? = nil) -> LottieRenderPool {
        installLock.withLock {
            let pool = installed ?? LottieRenderPool(client: LottieIsolatedClient())
            if let log { pool.client.log = log }
            installed = pool
            if FrameSource.shared == nil { FrameSource.install(pool.frameSource) }
            return pool
        }
    }

    public func prewarm() {
        client.warmUp { [client] result in
            if case let .failure(error) = result { client.log?("the lottie service did not start: \(error)") }
            #if DEBUG
            client.bootstrapStatus { result in
                if case let .success(status) = result {
                    client.log?("the lottie service reports bootstrap status \(String(decoding: status, as: UTF8.self))")
                }
            }
            #endif
        }
    }
}

private final class SyncHub: FrameSourceSink {
    private enum Reply {
        case opened(FrameSourceInfo?)
        case frames(Result<FrameSourcePixels, FrameSourceFailure>)
    }

    private static let ids = NSLock()
    private static var nextID = UInt64(1) << 63
    private let ready = DispatchSemaphore(value: 0)
    private let lock = NSLock()
    private var reply: Reply?
    private let key: String?
    private static let frameSink = SyncHub()
    private static var pending: [UInt64: SyncHub] = [:]

    private init(key: String? = nil) { self.key = key }

    private func finish(_ value: Reply) {
        lock.withLock {
            guard reply == nil else { return }
            reply = value
            ready.signal()
        }
    }

    private func wait(_ timeout: TimeInterval) -> Reply? {
        _ = ready.wait(timeout: .now() + max(0, timeout))
        return lock.withLock { reply }
    }

    static func open(_ source: FrameSourceProviding, descriptor: FrameSourceDescriptor, loaded: FrameSourceLoaded,
                     maximumOutputSize: Int, timeout: TimeInterval) -> (FrameSourceRegistration, FrameSourceInfo)? {
        let load: FrameSourceLoader = { done in done(loaded); return nil }
        let direct = source as? LottieFrameSource
        let registration = direct.map { $0.register(descriptor, maximumOutputSize: maximumOutputSize, load: load) }
            ?? source.register(descriptor, load: load)
        guard let reg = registration else { return nil }
        let waiter = SyncHub(key: reg.key)
        defer { source.detach(waiter) }
        if let direct { direct.open(reg.key, notifying: waiter) }
        else {
            source.attach(waiter)
            source.open(reg.key)
        }
        guard case let .opened(info?)? = waiter.wait(timeout) else {
            source.close(reg.key)
            return nil
        }
        return (reg, info)
    }

    static func frames(_ source: FrameSourceProviding, key: String, first: Int, count: Int, step: Int,
                       width: Int32, height: Int32, cache: Bool, timeout: TimeInterval) -> Result<FrameSourcePixels, FrameSourceFailure> {
        let waiter = SyncHub()
        let id = ids.withLock {
            nextID += 1
            pending[nextID] = waiter
            return nextID
        }
        source.attach(frameSink)
        defer { _ = ids.withLock { pending.removeValue(forKey: id) } }
        if let direct = source as? LottieFrameSource {
            direct.frames(id, key: key, first: first, count: count, step: step, width: width, height: height, cache: cache, lookup: false)
        } else {
            source.frames(id, key: key, first: first, count: count, step: step, width: width, height: height, cache: cache)
        }
        guard case let .frames(result)? = waiter.wait(timeout) else { return .failure(.helperLost) }
        if case let .success(pixels) = result {
            guard let row = Int32(exactly: pixels.rowBytes), LottieRenderLimits.isValidFrame(width: width, height: height, bytesPerRow: row),
                  pixels.bytes.count == pixels.rowBytes * Int(height) * count else { return .failure(.invalidReply) }
        }
        return result
    }

    func opened(_ key: String, info: FrameSourceInfo) { if key == self.key { finish(.opened(info)) } }
    func openFailed(_ key: String, reason: FrameSourceFailure) { if key == self.key { finish(.opened(nil)) } }
    func frames(_ id: UInt64, pixels: FrameSourcePixels) { Self.ids.withLock { Self.pending[id] }?.finish(.frames(.success(pixels))) }
    func framesFailed(_ id: UInt64, reason: FrameSourceFailure) { Self.ids.withLock { Self.pending[id] }?.finish(.frames(.failure(reason))) }
}

public enum FrameSourceWebmOutcome {
    case frame(isLast: Bool, total: Int?)
    case end(total: Int?)
    case failed
}

public final class LottieFrameSourceSession {
    private struct Batch {
        let first: Int32
        let count: Int32
        let step: Int32
        let width: Int32
        let height: Int32
        let pixels: FrameSourcePixels
    }

    private let source: FrameSourceProviding
    private let cache: Bool
    private let allowMainThread: Bool
    private let reg: FrameSourceRegistration
    private let lock = NSLock()
    private var batch: Batch?
    private var lastFrame: Int32?
    private var strideStep: Int32 = 0
    private var discoveredFrames: Int?
    private var failed = false
    public let info: FrameSourceInfo

    public init?(
        source: FrameSourceProviding,
        descriptor: FrameSourceDescriptor,
        data: Data,
        path: String? = nil,
        cache: Bool = false,
        maximumOutputSize: Int = 8 * 1024 * 1024,
        timeout: TimeInterval = 5,
        allowMainThread: Bool = false
    ) {
        guard allowMainThread || !Thread.isMainThread,
              maximumOutputSize > 0,
              maximumOutputSize <= LottieRenderLimits.maximumJSONSize else { return nil }
        let payload = !data.isEmpty ? data : (path.flatMap {
            Platform.current.regularFiles.readFile(URL(fileURLWithPath: $0), maximumBytes: LottieRenderLimits.maximumJSONSize).map { Data($0.bytes) }
        } ?? Data())
        guard !payload.isEmpty else { return nil }
        let scoped = Self.scopedDescriptor(descriptor, maximumOutputSize: maximumOutputSize)
        let loaded = FrameSourceLoaded(data: payload, kind: scoped.kind, path: path)
        guard let (reg, info) = SyncHub.open(source, descriptor: scoped, loaded: loaded,
                                             maximumOutputSize: maximumOutputSize, timeout: timeout) else { return nil }
        self.source = source
        self.cache = cache
        self.allowMainThread = allowMainThread
        self.reg = reg
        self.info = info
        self.discoveredFrames = info.frames
    }

    deinit { source.close(reg.key) }

    public var hasTerminalFailure: Bool {
        lock.withLock { failed } || (source as? LottieFrameSource)?.hasTerminalFailure(key: reg.key) == true
    }

    private var isPoisoned: Bool {
        lock.withLock { failed } || (source as? LottieFrameSource)?.isPoisoned(key: reg.key) == true
    }

    public func startFrame() -> Int32 { 0 }
    public func endFrame() -> Int32 { Int32(lock.withLock { discoveredFrames } ?? info.frames ?? 0) }
    public func fps() -> Int32 { info.rate }
    public func park() {
        lock.withLock { batch = nil }
        source.park(reg.key)
    }

    public func renderWaiting(frame index: Int32, pixels: inout [UInt8], width: Int32, height: Int32, bytesPerRow: Int32, timeout: TimeInterval) -> Bool {
        guard isValid(frame: index, pixels: pixels, width: width, height: height, bytesPerRow: bytesPerRow) else { return false }
        if !allowMainThread && Thread.isMainThread {
            return render(frame: index, pixels: &pixels, width: width, height: height, bytesPerRow: bytesPerRow, timeout: 0)
        }
        let deadline = ProcessInfo.processInfo.systemUptime + max(0, timeout)
        while true {
            let remaining = deadline - ProcessInfo.processInfo.systemUptime
            if remaining <= 0 || isPoisoned { return false }
            if render(frame: index, pixels: &pixels, width: width, height: height, bytesPerRow: bytesPerRow, timeout: remaining) {
                return true
            }
            if isPoisoned { return false }
            let nap = min(0.01, max(0, deadline - ProcessInfo.processInfo.systemUptime))
            if nap <= 0 { return false }
            Thread.sleep(forTimeInterval: nap)
        }
    }

    public func render(frame index: Int32, pixels: inout [UInt8], width: Int32, height: Int32, bytesPerRow: Int32, timeout: TimeInterval = 5) -> Bool {
        guard isValid(frame: index, pixels: pixels, width: width, height: height, bytesPerRow: bytesPerRow) else { return false }
        let (cached, offset, step) = lock.withLock { () -> (FrameSourcePixels?, Int, Int32) in
            if let last = lastFrame, index > last, index - last <= 2 { strideStep = index - last }
            lastFrame = index
            if let b = batch, b.width == width, b.height == height, index >= b.first, (index - b.first) % b.step == 0 {
                let slot = Int((index - b.first) / b.step)
                if slot < Int(b.count) {
                    if slot == Int(b.count) - 1 { batch = nil }
                    return (b.pixels, slot, strideStep)
                }
            }
            return (nil, 0, strideStep)
        }
        if let cached {
            return Self.copy(from: cached, offset: offset, width: Int(width), height: Int(height), into: &pixels, bytesPerRow: Int(bytesPerRow))
        }
        let effectiveTimeout = (!allowMainThread && Thread.isMainThread) ? 0 : timeout
        let key = reg.key
        if readCached(key: key, frame: index, width: width, height: height, bytesPerRow: bytesPerRow, into: &pixels) { return true }
        guard effectiveTimeout > 0 else { return false }
        let isSequential = step > 0
        let effStep = isSequential ? step : 1
        let frameBytes = LottieRenderLimits.byteCount(height: height, bytesPerRow: width * 4)
        let capacity = isSequential ? LottieRenderLimits.batchCapacity(frameBytes: frameBytes) : 1
        let count = isSequential && index < endFrame()
            ? max(1, min(capacity, Int(endFrame() - 1 - index) / Int(effStep) + 1))
            : 1
        switch SyncHub.frames(source, key: key, first: Int(index), count: count, step: Int(effStep),
                                     width: width, height: height, cache: cache, timeout: effectiveTimeout) {
        case let .success(fetched):
            if count > 1 {
                lock.withLock {
                    batch = Batch(first: index, count: Int32(count), step: effStep, width: width, height: height, pixels: fetched)
                }
            }
            return Self.copy(from: fetched, offset: 0, width: Int(width), height: Int(height), into: &pixels, bytesPerRow: Int(bytesPerRow))
        case let .failure(reason):
            recordFailure(reason)
            return false
        }
    }

    public func renderWebm(frame index: Int32, pixels: inout [UInt8], width: Int32, height: Int32, bytesPerRow: Int32, timeout: TimeInterval = 5) -> FrameSourceWebmOutcome {
        let effectiveTimeout = (!allowMainThread && Thread.isMainThread) ? 0 : timeout
        guard index >= 0, LottieRenderLimits.isValidFrame(width: width, height: height, bytesPerRow: bytesPerRow), pixels.count >= Int(height) * Int(bytesPerRow) else { return .failed }
        let key = reg.key
        if readCached(key: key, frame: index, width: width, height: height, bytesPerRow: bytesPerRow, into: &pixels) {
            let total = lock.withLock { discoveredFrames }
            return .frame(isLast: total.map { Int(index) + 1 >= $0 } ?? false, total: total)
        }
        switch SyncHub.frames(source, key: key, first: Int(index), count: 1, step: 1,
                                     width: width, height: height, cache: cache, timeout: effectiveTimeout) {
        case let .success(fetched):
            let total = lock.withLock { () -> Int? in
                if fetched.isLast && discoveredFrames == nil { discoveredFrames = Int(index) + 1 }
                return discoveredFrames
            }
            guard Self.copy(from: fetched, offset: 0, width: Int(width), height: Int(height), into: &pixels, bytesPerRow: Int(bytesPerRow)) else { return .failed }
            return .frame(isLast: fetched.isLast, total: total)
        case let .failure(reason):
            if reason == .invalidRequest, index > 0 {
                let total = lock.withLock { () -> Int in
                    discoveredFrames = min(discoveredFrames ?? Int(index), Int(index))
                    return discoveredFrames ?? Int(index)
                }
                return .end(total: total)
            }
            recordFailure(reason)
            return .failed
        }
    }

    private func readCached(key: String, frame index: Int32, width: Int32, height: Int32, bytesPerRow: Int32, into pixels: inout [UInt8]) -> Bool {
        guard cache, let direct = source as? LottieFrameSource else { return false }
        if bytesPerRow == width * 4, direct.readCachedFrame(key: key, frame: Int(index), width: width, height: height, into: &pixels) { return true }
        guard bytesPerRow > width * 4 else { return false }
        var tight = [UInt8](repeating: 0, count: Int(width) * 4 * Int(height))
        guard direct.readCachedFrame(key: key, frame: Int(index), width: width, height: height, into: &tight) else { return false }
        let tightPixels = FrameSourcePixels(rowBytes: Int(width) * 4, bytes: Data(tight), isLast: false)
        return Self.copy(from: tightPixels, offset: 0, width: Int(width), height: Int(height), into: &pixels, bytesPerRow: Int(bytesPerRow))
    }

    private func isValid(frame index: Int32, pixels: [UInt8], width: Int32, height: Int32, bytesPerRow: Int32) -> Bool {
        index >= 0
            && index <= endFrame()
            && LottieRenderLimits.isValidFrame(width: width, height: height, bytesPerRow: bytesPerRow)
            && LottieRenderLimits.byteCount(height: height, bytesPerRow: bytesPerRow) <= pixels.count
    }

    private static func scopedDescriptor(_ descriptor: FrameSourceDescriptor, maximumOutputSize: Int) -> FrameSourceDescriptor {
        guard maximumOutputSize != 8 * 1024 * 1024 else { return descriptor }
        return FrameSourceDescriptor(
            kind: descriptor.kind,
            contentId: "max=\(maximumOutputSize)/\(descriptor.contentId)",
            tintable: descriptor.tintable,
            fitzModifier: descriptor.fitzModifier,
            baseColor: descriptor.baseColor,
            keyPathColors: descriptor.keyPathColors,
            mirror: descriptor.mirror
        )
    }

    private func recordFailure(_ reason: FrameSourceFailure) {
        let terminal = (source as? LottieFrameSource)?.hasTerminalFailure(key: reg.key) ?? (reason == .loadFailed)
        if reason == .unsupportedVideo || terminal { lock.withLock { failed = true } }
    }

    private static func copy(from pixels: FrameSourcePixels, offset: Int, width: Int, height: Int, into dst: inout [UInt8], bytesPerRow: Int) -> Bool {
        let srcRow = pixels.rowBytes
        let frameBytes = srcRow * height
        let base = pixels.bytes.startIndex + offset * frameBytes
        guard srcRow >= width * 4, base + frameBytes <= pixels.bytes.endIndex else { return false }
        if srcRow == bytesPerRow {
            dst.replaceSubrange(0 ..< frameBytes, with: pixels.bytes[base ..< base + frameBytes])
            return true
        }
        let copyBytes = width * 4
        for row in 0 ..< height {
            let s = base + row * srcRow
            let d = row * bytesPerRow
            dst.replaceSubrange(d ..< d + copyBytes, with: pixels.bytes[s ..< s + copyBytes])
            if copyBytes < bytesPerRow {
                for i in (d + copyBytes) ..< (d + bytesPerRow) { dst[i] = 0 }
            }
        }
        return true
    }
}
