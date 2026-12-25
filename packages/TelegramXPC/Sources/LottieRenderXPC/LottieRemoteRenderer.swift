import Foundation
import LottieRenderCore
import PlatformServices

public typealias LottieRenderOptions = LottieRenderCore.LottieRenderOptions

final class LottieRenderPending<T> {
    private let lock = NSLock()
    private let semaphore = DispatchSemaphore(value: 0)
    private var value: T?
    private var late: ((T) -> Void)?

    func finish(_ value: T) {
        let late = lock.withLock { () -> ((T) -> Void)? in
            if self.late == nil { self.value = value }
            return self.late
        }
        late?(value)
        semaphore.signal()
    }

    func wait(timeout: TimeInterval, otherwise late: @escaping (T) -> Void) -> T? {
        _ = semaphore.wait(timeout: .now() + max(0, timeout))
        return lock.withLock {
            if value == nil { self.late = late }
            return value
        }
    }
}

public final class LottieRenderPool {
    private static let installLock = NSLock()
    private static var installed: LottieRenderPool?
    static let openAttempts = 2

    let client: LottieIsolatedClient
    var isMainThread: () -> Bool = { Thread.isMainThread }
    var timeout: TimeInterval = 5
    var policy: LottieRenderPolicy { client.policy }

    init(client: LottieIsolatedClient) { self.client = client }

    public static var shared: LottieRenderPool? { installLock.withLock { installed } }

    @discardableResult
    public static func install(log: ((String) -> Void)? = nil) -> LottieRenderPool {
        installLock.withLock {
            let pool = installed ?? LottieRenderPool(client: LottieIsolatedClient())
            pool.policy.log = log
            installed = pool
            return pool
        }
    }

    public func prewarm() {
        client.warmUp { [client] result in
            if case let .failure(error) = result { client.policy.log?("the lottie service did not start: \(error)") }
            #if DEBUG
            client.bootstrapStatus { status in
                if case let .success(status) = status { client.policy.log?("the lottie service reports bootstrap status \(String(decoding: status, as: UTF8.self))") }
            }
            #endif
        }
    }

    public func makeRenderer(data: Data, options: LottieRenderOptions = LottieRenderOptions()) -> LottieRemoteRenderer? {
        LottieRemoteRenderer(data: data, options: options, pool: self)
    }

    fileprivate func open(_ data: Data, options: LottieRenderOptions, timeout: TimeInterval = .infinity,
                          whenLate: @escaping () -> Void = {}) -> Result<LottieIsolatedAnimation, IsolatedServiceError>? {
        let pending = LottieRenderPending<Result<LottieIsolatedAnimation, IsolatedServiceError>>()
        client.open(data, options: options) { pending.finish($0) }
        return pending.wait(timeout: min(self.timeout, timeout)) { [client] late in
            if case let .success(animation) = late { client.close(animation) }
            whenLate()
        }
    }
}

public final class LottieRemoteRenderer {
    private enum Frames {
        case surface(IsolatedFrameSurface)
        case bytes([Data])

        func copy(offset: Int, count: Int, into pixels: inout [UInt8]) -> Bool {
            switch self {
            case let .surface(surface):
                return surface.copy(offset: offset, count: count, into: &pixels)
            case let .bytes(frames):
                let index = offset / count
                guard frames.indices.contains(index), frames[index].count == count, count <= pixels.count else { return false }
                pixels.replaceSubrange(0 ..< count, with: frames[index])
                return true
            }
        }
    }

    private typealias Reply = Result<(TimeInterval, Frames), IsolatedServiceError>

    private struct Request {
        let animation: LottieIsolatedAnimation
        let batch: LottieFrameBatch
        let colorsVersion: Int
        let isFreshlyOpened: Bool
    }

    private enum Step {
        case done(Bool)
        case open
        case draw
    }

    private let pool: LottieRenderPool
    private let data: Data
    private let options: LottieRenderOptions
    let key: Int
    private let stateLock = NSLock()
    private let renderLock = NSLock()
    private(set) var animation: LottieIsolatedAnimation?
    private var colors: [LottieColorValue] = []
    private(set) var colorsVersion = 0
    private let surfaceType: IsolatedFrameSurface.Type?
    private var surface: IsolatedFrameSurface?
    private var isSurfaceAttached = false
    private(set) var surfaceAttachCount = 0
    private var lastIndex: Int32?
    private var stride = 0
    private var batch: (range: LottieFrameBatch, frames: Frames)?
    private var isWaiting = false
    private var cleanSince: TimeInterval
    private var cleanCovered: Int32?
    private var isCleanPassFinished = false
    private let start: Int32
    private let end: Int32
    private let rate: Int32

    private var policy: LottieRenderPolicy { pool.policy }
    var hasCachedBatch: Bool { stateLock.withLock { batch != nil } }

    public var hasTerminalFailure: Bool { policy.hasTerminalFailure(key) }

    public var terminalFailureCheck: () -> Bool { { [policy, key] in policy.hasTerminalFailure(key) } }

    fileprivate init?(data: Data, options: LottieRenderOptions, pool: LottieRenderPool) {
        let key = LottieRenderPolicy.key(for: data)
        guard !pool.isMainThread() else {
            pool.policy.log?("refused to open animation \(key) on the main thread")
            return nil
        }
        var opened: LottieIsolatedAnimation?
        for _ in 0 ..< LottieRenderPool.openAttempts where opened == nil {
            switch pool.open(data, options: options) {
            case let .success(animation)?:
                opened = animation
            case .failure(.rejected(.resourceLimit))?:
                pool.policy.log?("the lottie service is at its instance limit")
                return nil
            case .failure(.rejected)?, .failure(.invalidRequest)?:
                return nil
            case .failure?, nil:
                continue
            }
        }
        guard let opened else { return nil }
        self.pool = pool
        surfaceType = pool.client.frameSurface
        self.data = data
        self.options = options
        self.key = key
        animation = opened
        start = opened.start
        end = opened.end
        rate = opened.fps
        cleanSince = pool.policy.clock()
    }

    deinit { closeAnimation() }

    public func startFrame() -> Int32 { start }
    public func endFrame() -> Int32 { end }
    public func fps() -> Int32 { rate }

    public func setColor(keyPath: String, red: Double, green: Double, blue: Double) {
        guard let color = LottieColorValue(keyPath: keyPath, red: red, green: green, blue: blue) else { return }
        stateLock.withLock {
            guard colors.last != color else { return }
            let others = colors.filter { $0.keyPath != keyPath }
            guard others.count < LottieRenderLimits.maximumColors else { return }
            colors = others + [color]
            colorsVersion += 1
            batch = nil
        }
    }

    public func renderFrameWaiting(with index: Int32, pixels: inout [UInt8], width: Int32, height: Int32, bytesPerRow: Int32, timeout: TimeInterval) -> Bool {
        guard isValid(index, pixels, width, height, bytesPerRow) else { return false }
        guard !pool.isMainThread() else { return render(index, &pixels, width, height, bytesPerRow) }
        let deadline = ProcessInfo.processInfo.systemUptime + max(0, timeout)
        while true {
            let remaining = deadline - ProcessInfo.processInfo.systemUptime
            if remaining <= 0 || policy.isPoisoned(key) { return false }
            if render(index, &pixels, width, height, bytesPerRow, deadline: deadline) { return true }
            Thread.sleep(forTimeInterval: min(0.01, max(0, deadline - ProcessInfo.processInfo.systemUptime)))
        }
    }

    public func renderFrameIfPossible(with index: Int32, pixels: inout [UInt8], width: Int32, height: Int32, bytesPerRow: Int32) -> Bool {
        isValid(index, pixels, width, height, bytesPerRow) && render(index, &pixels, width, height, bytesPerRow)
    }

    private func isValid(_ index: Int32, _ pixels: [UInt8], _ width: Int32, _ height: Int32, _ bytesPerRow: Int32) -> Bool {
        guard (start ... end).contains(index), LottieRenderLimits.isValidFrame(width: width, height: height, bytesPerRow: bytesPerRow) else { return false }
        let count = LottieRenderLimits.byteCount(height: height, bytesPerRow: bytesPerRow)
        return pixels.count >= count && (surfaceType != nil || count <= LottieRenderReply.maximumFrameBytes)
    }

    private func render(_ index: Int32, _ pixels: inout [UInt8], _ width: Int32, _ height: Int32, _ bytesPerRow: Int32, deadline: TimeInterval = .infinity) -> Bool {
        let isMain = pool.isMainThread()
        if isMain {
            guard renderLock.try() else { return false }
        } else {
            renderLock.lock()
        }
        defer { renderLock.unlock() }
        let step = stateLock.withLock { prepare(index, &pixels, width, height, bytesPerRow) }
        var isFreshlyOpened = false
        switch step {
        case let .done(isRendered):
            return isRendered
        case .open where isMain:
            stateLock.withLock { isWaiting = true }
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                guard let self else { return }
                renderLock.withLock { _ = self.reopen(deadline: .infinity) }
            }
            return false
        case .open:
            guard reopen(deadline: deadline) else { return false }
            isFreshlyOpened = true
        case .draw:
            break
        }
        let pending = LottieRenderPending<Reply>()
        guard let request = stateLock.withLock({ makeRequest(index, width, height, bytesPerRow, isFreshlyOpened, pending) }) else { return false }
        let settle: (Reply) -> Frames? = { [weak self] result in
            guard let self else { return nil }
            return stateLock.withLock { self.settle(result, request) }
        }
        let timeout = isMain ? 0 : min(pool.timeout, deadline - ProcessInfo.processInfo.systemUptime)
        guard let result = pending.wait(timeout: timeout, otherwise: { _ = settle($0) }) else {
            stateLock.withLock { restartCleanLoop() }
            return false
        }
        return settle(result)?.copy(offset: 0, count: request.batch.frameByteCount, into: &pixels) == true
    }

    private func prepare(_ index: Int32, _ pixels: inout [UInt8], _ width: Int32, _ height: Int32, _ bytesPerRow: Int32) -> Step {
        if policy.hasTerminalFailure(key) {
            drop()
            return .done(false)
        }
        stride = lastIndex.map { Int(index) - Int($0) } ?? 0
        lastIndex = index
        if let batch, let offset = batch.range.offset(of: index, width: width, height: height, bytesPerRow: bytesPerRow) {
            return .done(batch.frames.copy(offset: offset, count: batch.range.frameByteCount, into: &pixels))
        }
        batch = nil
        if policy.isPoisoned(key) {
            drop()
            return .done(false)
        }
        if isWaiting { return .done(false) }
        return animation.map(pool.client.isLive) == true ? .draw : .open
    }

    private func makeRequest(_ index: Int32, _ width: Int32, _ height: Int32, _ bytesPerRow: Int32, _ isFreshlyOpened: Bool,
                             _ pending: LottieRenderPending<Reply>) -> Request? {
        guard let animation else { return nil }
        let frameBytes = LottieRenderLimits.byteCount(height: height, bytesPerRow: bytesPerRow)
        let capacity = LottieRenderLimits.batchCapacity(frameBytes: frameBytes)
        let isSequential = stride >= 1 && stride <= Int(LottieRenderLimits.maximumBatchStep)
        let step = isSequential ? stride : 1
        let count = isSequential && index < end ? max(1, min(capacity, (Int(end) - 1 - Int(index)) / step + 1)) : 1
        guard let batch = LottieFrameBatch(frame: index, count: Int32(count), step: Int32(step), width: width, height: height, bytesPerRow: bytesPerRow) else { return nil }
        if let surfaceType {
            let surfaceFrames = surface == nil ? max(count, min(capacity, Int(end) - Int(start))) : count
            if (surface?.allocationSize ?? 0) < frameBytes * surfaceFrames {
                surface = surfaceType.init(byteCount: frameBytes * surfaceFrames, rowBytes: Int(bytesPerRow))
                isSurfaceAttached = false
            }
            guard let surface else { return nil }
            pool.client.draw(animation, batch, colors: colors, onto: isSurfaceAttached ? nil : surface.attachment) { result in
                pending.finish(result.map { ($0, .surface(surface)) })
            }
            if !isSurfaceAttached { surfaceAttachCount += 1 }
            isSurfaceAttached = true
        } else {
            pool.client.render(animation, batch, colors: colors) { result in
                pending.finish(result.map { ($0.duration, .bytes($0.frames)) })
            }
        }
        isWaiting = true
        return Request(animation: animation, batch: batch, colorsVersion: colorsVersion, isFreshlyOpened: isFreshlyOpened)
    }

    private func settle(_ result: Reply, _ request: Request) -> Frames? {
        isWaiting = false
        guard !policy.hasTerminalFailure(key) else {
            drop()
            return nil
        }
        guard request.animation == animation else {
            restartCleanLoop()
            return nil
        }
        switch result {
        case let .failure(error):
            restartCleanLoop()
            isSurfaceAttached = false
            guard case let .rejected(code) = error, code != .resourceLimit, pool.client.isLive(request.animation) else { return nil }
            if request.isFreshlyOpened { policy.recordFailure(key, "render refused after open") }
            closeAnimation()
            return nil
        case let .success((duration, frames)):
            guard request.colorsVersion == colorsVersion else { return nil }
            if case let .surface(target) = frames, surface !== target { return nil }
            if policy.recordSlowRender(key, duration: duration, frames: request.batch.count) {
                restartCleanLoop()
            } else {
                noteCleanFrames(request.batch)
            }
            batch = (request.batch, frames)
            return frames
        }
    }

    private func restartCleanLoop() {
        cleanCovered = nil
        isCleanPassFinished = false
    }

    private func noteCleanFrames(_ batch: LottieFrameBatch) {
        let isContiguous = batch.count == 1 || batch.step == 1
        if isCleanPassFinished, batch.frame <= start {
            policy.recordCleanLoop(key, since: cleanSince)
            restartCleanLoop()
        }
        if isContiguous, batch.frame == start {
            cleanSince = policy.clock()
            cleanCovered = batch.lastFrame
            isCleanPassFinished = false
        } else if let covered = cleanCovered, isContiguous, batch.frame >= start, batch.frame <= covered + 1 {
            cleanCovered = max(covered, batch.lastFrame)
        } else {
            restartCleanLoop()
        }
        if let covered = cleanCovered, covered >= end - 1 { isCleanPassFinished = true }
    }

    private func drop() {
        closeAnimation()
        surface = nil
    }

    private func closeAnimation() {
        if let animation { pool.client.close(animation) }
        animation = nil
        isSurfaceAttached = false
        batch = nil
    }

    private func reopen(deadline: TimeInterval) -> Bool {
        let remaining = deadline - ProcessInfo.processInfo.systemUptime
        stateLock.withLock {
            isWaiting = remaining > 0
            closeAnimation()
        }
        guard remaining > 0 else { return false }
        let result = pool.open(data, options: options, timeout: remaining) { [weak self] in
            self?.stateLock.withLock { self?.isWaiting = false }
        }
        return stateLock.withLock {
            guard let result else { return false }
            isWaiting = false
            switch result {
            case let .success(opened) where (opened.start, opened.end, opened.fps) == (start, end, rate):
                animation = opened
                restartCleanLoop()
                return true
            case let .success(opened):
                pool.client.close(opened)
                policy.recordFailure(key, "reopened with other timing")
            case .failure(.rejected(.resourceLimit)):
                policy.log?("the lottie service is at its instance limit")
            case .failure(.rejected):
                policy.recordFailure(key, "reopen refused")
            case .failure:
                break
            }
            return false
        }
    }
}
