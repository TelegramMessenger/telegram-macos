final class Atomic<T> {
    private let lock = NSLock()
    private var value: T
    init(value: T) { self.value = value }
    func with<R>(_ body: (T) -> R) -> R { lock.lock(); defer { lock.unlock() }; return body(value) }
    func swap(_ value: T) -> T { lock.lock(); defer { lock.unlock() }; let old = self.value; self.value = value; return old }
    func modify(_ body: (T) -> T) -> T { lock.lock(); defer { lock.unlock() }; value = body(value); return value }
}
final class WeakReference<T: AnyObject> { weak var value: T?; init(value: T) { self.value = value } }
final class Queue {
    let queue: DispatchQueue
    private let key = DispatchSpecificKey<Bool>()
    init(name: String = "cache", qos: DispatchQoS = .default, main: Bool = false) { queue = main ? DispatchQueue.main : DispatchQueue(label: name, qos: qos); queue.setSpecific(key: key, value: true) }
    func isCurrent() -> Bool { DispatchQueue.getSpecific(key: key) == true }
    func sync(_ body: () -> Void) { if isCurrent() { body() } else { queue.sync(execute: body) } }
    func async(_ body: @escaping () -> Void) { queue.async(execute: body) }
    func justDispatch(_ body: @escaping () -> Void) { queue.async(execute: body) }
}
struct LottieAnimationEntryKey: Hashable { let id: String }
struct LottieAnimation {
    enum Kind { case webm }
    enum Cache { case temporaryLZ4, none }
    let type = Kind.webm
    let compressed = Data("fixture.webm".utf8)
    var cache = Cache.temporaryLZ4
    let bufferSize = 64
    let liveTime = 3600
    let key: LottieAnimationEntryKey
    var cacheKey: String { key.id }
    let runOnQueue: Queue
}
enum ApiEnvironment { static let containerURL: URL? = FileManager.default.temporaryDirectory }
final class MediaBoxFileReader {
    let data: Data
    init(_ data: Data) { self.data = data }
    func read(_ output: UnsafeMutableRawPointer, count: Int, at offset: Int64) -> Int {
        guard offset >= 0, Int(offset) + count <= data.count else { return 0 }
        data.withUnsafeBytes { memcpy(output, $0.baseAddress!.advanced(by: Int(offset)), count) }
        return count
    }
}
final class MediaBoxAppendWriter {
    let path: String
    init(path: String) { self.path = path }
    static func open(path: String) -> MediaBoxAppendWriter? { MediaBoxAppendWriter(path: path) }
    func append(_ bytes: Data) -> Int64? {
        var data = (try? Data(contentsOf: URL(fileURLWithPath: path))) ?? Data()
        let offset = data.count
        data.append(bytes)
        try? data.write(to: URL(fileURLWithPath: path))
        return Int64(offset)
    }
}
enum MediaBoxContent {
    static var gate: DispatchSemaphore?
    static let timedOut = Atomic(value: false)
    static func read(path: String) -> Data? {
        if let gate, gate.wait(timeout: .now() + 0.2) != .success { _ = timedOut.swap(true) }
        return try? Data(contentsOf: URL(fileURLWithPath: path))
    }
    static func write(_ data: Data, to path: String) { try? data.write(to: URL(fileURLWithPath: path)) }
    static func reader(path: String) -> MediaBoxFileReader? { (try? Data(contentsOf: URL(fileURLWithPath: path))).map(MediaBoxFileReader.init) }
}
final class IsolatedVideoSource {
    let framerate = 30
    static func open(path: String, isCancelled: @escaping () -> Bool = { false }, completion: @escaping (IsolatedVideoSource?) -> Void) { completion(IsolatedVideoSource()) }
}
final class WebmRenderer {
PRODUCTION_RENDERER
    var startFrame: Int32 { 0 }
    var endFrame: Int32 { detectedEndFrame.with { $0 } ?? 180 }
    var mainFps: Int { 1 }
}
let lottieInitializationQueue: OperationQueue = {
    let queue = OperationQueue()
    queue.maxConcurrentOperationCount = 3
    return queue
}()
final class PlayerRenderer {
    let animation: LottieAnimation
    var isInitializing = false
    let done: DispatchSemaphore
    init(animation: LottieAnimation, done: DispatchSemaphore) { self.animation = animation; self.done = done }
    var onDispose: (() -> Void)?
    var renderToken: Token?
    var finished = false
    let maximum_rendered_frames = 4
    let maxRefreshRate = 60
    final class Token { func deinstall() {} }
    func completeInitialization(_ renderer: WebmRenderer?) {
        guard let renderer else { fatalError("Missing renderer") }
        let shared = LottieFileSupplyment(animation, bufferSize: animation.bufferSize, queue: Queue())
        if animation.cache != .none {
            precondition(shared.readFrame(previous: nil, frame: 0) == Data(repeating: 42, count: 64))
        }
        let entered = DispatchSemaphore(value: 0)
        let release = DispatchSemaphore(value: 0)
        shared.queue.async { entered.signal(); _ = release.wait(timeout: .now() + 1) }
        precondition(entered.wait(timeout: .now() + 1) == .success)
        let started = ProcessInfo.processInfo.systemUptime
        play(renderer)
        let elapsed = ProcessInfo.processInfo.systemUptime - started
        release.signal()
        precondition(elapsed < 0.05, "play() blocked on the shared cache FPS")
        done.signal()
    }
    func play(_ player: WebmRenderer) {
PRODUCTION_PLAY
        precondition(fps == (animation.cache == .none ? 30 : 7))
        _ = (runOnQueue, maximum_renderer_frames, frameStep, currentFrame, startFrame, endFrame)
    }
    func startInitialization() { PRODUCTION_INITIALIZATION }
}
let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
LottieData.directoryOverride = directory.path + "/"
defer { try? FileManager.default.removeItem(at: directory) }
for main in [true, false] {
    let queue = Queue(name: "animation", main: main)
    let animation = LottieAnimation(key: .init(id: UUID().uuidString), runOnQueue: queue)
    autoreleasepool {
        let cache = LottieFileSupplyment(animation, bufferSize: 64, queue: Queue())
        cache.initialize(fps: 7, startFrame: 0, endFrame: 2)
        cache.addFrame(nil, (Data(repeating: 42, count: 64), 0))
        cache.markFinished()
        precondition(cache.endFrame == 2)
    }
    let gate = DispatchSemaphore(value: 0)
    MediaBoxContent.gate = gate
    let done = DispatchSemaphore(value: 0)
    let player = PlayerRenderer(animation: animation, done: done)
    if main { player.startInitialization(); gate.signal() }
    else { queue.async { player.startInitialization(); gate.signal() } }
    if main {
        let deadline = Date(timeIntervalSinceNow: 3)
        var completed = false
        while Date() < deadline {
            if done.wait(timeout: .now()) == .success { completed = true; break }
            RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.001))
        }
        precondition(completed)
    } else {
        precondition(done.wait(timeout: .now() + 3) == .success)
    }
    precondition(!MediaBoxContent.timedOut.with { $0 }, "Cache initialization blocked the animation caller")
    withExtendedLifetime(player) {}
    MediaBoxContent.gate = nil
}
let uncachedQueue = Queue(name: "uncached")
var uncachedAnimation = LottieAnimation(key: .init(id: UUID().uuidString), runOnQueue: uncachedQueue)
uncachedAnimation.cache = .none
let uncachedDone = DispatchSemaphore(value: 0)
let uncached = PlayerRenderer(animation: uncachedAnimation, done: uncachedDone)
uncached.startInitialization()
precondition(uncachedDone.wait(timeout: .now() + 3) == .success)
let partialAnimation = LottieAnimation(key: .init(id: UUID().uuidString), runOnQueue: uncachedQueue)
let partialCache = LottieFileSupplyment(partialAnimation, bufferSize: 64, queue: Queue())
partialCache.initialize(fps: 7, startFrame: 0, endFrame: 2)
let partialRenderer = WebmRenderer(animation: partialAnimation, path: "fixture.webm", fileSupplyment: partialCache)
precondition(partialRenderer.fps == 30)
partialRenderer.markFinished()
precondition(partialRenderer.fps == 30, "Releasing the decoder must retain its prepared FPS")
lottieInitializationQueue.isSuspended = true
var cancelled: PlayerRenderer? = PlayerRenderer(animation: uncachedAnimation, done: DispatchSemaphore(value: 0))
weak var released = cancelled
cancelled?.startInitialization()
cancelled = nil
precondition(released == nil, "Queued initialization retained its player")
lottieInitializationQueue.isSuspended = false
lottieInitializationQueue.waitUntilAllOperationsAreFinished()
print("Cached initialization: main and scheduler stayed responsive, FPS and decoded pixels preserved")
