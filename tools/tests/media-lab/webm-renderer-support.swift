final class Atomic<Value> {
    private let lock = NSLock()
    private var value: Value
    init(value: Value) { self.value = value }
    func with<Result>(_ body: (Value) -> Result) -> Result { lock.lock(); defer { lock.unlock() }; return body(value) }
    func swap(_ value: Value) -> Value { lock.lock(); defer { lock.unlock() }; let old = self.value; self.value = value; return old }
    func modify(_ body: (Value) -> Value) -> Value { lock.lock(); defer { lock.unlock() }; value = body(value); return value }
}

public protocol RenderedFrame {
    var frame: Int32 { get }
    var data: Data? { get }
    var image: CGImage? { get }
    var duration: TimeInterval { get }
    func releaseData()
}

private typealias RenderedLottieFrame = RenderedWebmFrame
final class WeakReference<T: AnyObject> { weak var value: T?; init(value: T) { self.value = value } }
final class Queue {
    let queue: DispatchQueue
    private let key = DispatchSpecificKey<Bool>()
    init(name: String = "media.lab.cache", qos: DispatchQoS = .default) { queue = DispatchQueue(label: name, qos: qos); queue.setSpecific(key: key, value: true) }
    func isCurrent() -> Bool { DispatchQueue.getSpecific(key: key) == true }
    func sync(_ body: () -> Void) { if isCurrent() { body() } else { queue.sync(execute: body) } }
    func async(_ body: @escaping () -> Void) { queue.async(execute: body) }
    func justDispatch(_ body: @escaping () -> Void) { queue.async(execute: body) }
}
struct LottieAnimationEntryKey: Hashable { let id: String; let mirror = false }
struct LottieAnimation {
    enum Kind { case webm }
    enum Cache { case temporaryLZ4, none }
    let type = Kind.webm
    let cache = Cache.temporaryLZ4
    let size: CGSize
    let backingScale = 2
    let key: LottieAnimationEntryKey
    let compressed: Data
    let runOnQueue: Queue
    let liveTime = 3600
    var cacheKey: String { key.id }
    var bufferSize: Int { DeviceGraphicsContextSettings.shared.bytesPerRow(forWidth: Int(size.width) * backingScale) * Int(size.height) * backingScale }
}
enum ApiEnvironment { static let containerURL: URL? = FileManager.default.temporaryDirectory }
private final class MediaLabWebMPreparation {
    let animation: LottieAnimation
    var isInitializing = false
    let ready = MediaLabReply<RenderContainer?>()
    init(animation: LottieAnimation) { self.animation = animation }
    func completeInitialization(_ container: RenderContainer?) { ready.finish(container) }
    func startInitialization() { PRODUCTION_INITIALIZATION }
}
private final class DeviceGraphicsContextSettings {
    static let shared = DeviceGraphicsContextSettings()
    let bitsPerComponent = 8
    let bitsPerPixel = 32
    let colorSpace = CGColorSpaceCreateDeviceRGB()
    let opaqueBitmapInfo = CGBitmapInfo(rawValue: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue)
    func bytesPerRow(forWidth width: Int) -> Int { (width * 4 + 31) & ~0x1F }
}
private func convertPixelsToDisplayColorSpace(source: UnsafeRawPointer, destination: UnsafeMutableRawPointer, width: Int, height: Int, bytesPerRow: Int) -> CGColorSpace? { nil }
private func generateImagePixel(_ size: CGSize, scale: CGFloat, pixelGenerator: (CGSize, UnsafeMutableRawPointer, Int) -> Void) -> CGImage? { nil }
private enum MediaLabWebMRuntime { static var cacheID = ""; static let finishedCaches = Atomic(value: 0); static var client: MediaDecodeClient?; static let animationQueue = Queue(name: "media.lab.animations") }
private func openIsolatedMedia(path: String, audio: Bool, hardware: Bool = true, prefetchVideo: Bool, completion: @escaping (Result<MediaDecodeStream, MediaDecodeError>) -> Void) {
    guard let client = MediaLabWebMRuntime.client else { completion(.failure(.unavailable)); return }
    mediaLabOpenIsolatedMedia(client: client, path: path, audio: audio, hardware: hardware, prefetchVideo: prefetchVideo, completion: completion)
}

private final class MediaLabWebMRenderer {
    let container: RenderContainer
    let stateValue: Atomic<RendererState?>?
    let cancelled = Atomic(value: false)
    var ended = false
    var renderSteps: [Double] = []
    let openedAt = mediaLabNow()
    var firstFrame = 0.0
    private let queue = DispatchQueue(label: "media.lab.webm.render", qos: .userInteractive, autoreleaseFrequency: .workItem)

    init(path: String, isolated: Bool, emoji: Bool, track: Int) throws {
        let animation = LottieAnimation(size: CGSize(width: emoji ? 36 : 96, height: emoji ? 36 : 96), key: .init(id: "\(MediaLabWebMRuntime.cacheID)-track-\(track)"), compressed: Data(path.utf8), runOnQueue: MediaLabWebMRuntime.animationQueue)
        if isolated {
            let preparation = MediaLabWebMPreparation(animation: animation)
            animation.runOnQueue.justDispatch { preparation.startInitialization() }
            guard let prepared = try preparation.ready.wait() else { throw MediaLabFailure.message("Production WebM renderer open") }
            container = prepared
        } else {
            let ready = MediaLabReply<RenderContainer?>()
            animation.runOnQueue.justDispatch {
                lottieInitializationQueue.addOperation {
                    let supplyment = LottieFileSupplyment(animation, bufferSize: animation.bufferSize, queue: Queue())
                    let decoder = SoftwareVideoSource(path: path, hintVP9: true, unpremultiplyAlpha: false, useHardwareAcceleration: false)
                    let container = WebmExportRenderer(animation: animation, decoder: decoder, fileSupplyment: supplyment)
                    animation.runOnQueue.justDispatch { ready.finish(container) }
                }
            }
            guard let prepared = try ready.wait() else { throw MediaLabFailure.message("Beta WebM renderer open") }
            container = prepared
        }
        stateValue = Atomic(value: RendererState(cancelled: false, animation: animation, container: container, frames: [], cachedFrames: [:], currentFrame: 0, startFrame: 0, endFrame: container.endFrame))
    }

    private func refill() {
        let state = self
        let maximum_renderer_frames = 4
        let maximum = Int.max
        let fps = container.fps
        let mainFps = container.mainFps
        var starved = false
        var waitingForFrame = false
        var producedFrame = false
        var terminalFailure = false
        var wrappedWithoutFrame = false
        var failedContainer: RenderContainer?
        PRODUCTION_REFILL
        _ = (starved, waitingForFrame, producedFrame, failedContainer)
    }

    func read(_ completion: @escaping (Result<CMSampleBuffer?, MediaDecodeError>) -> Void) {
        queue.async { [self] in attempt(completion) }
    }

    private func attempt(_ completion: @escaping (Result<CMSampleBuffer?, MediaDecodeError>) -> Void) {
        guard !cancelled.with({ $0 }) else { completion(.failure(.closed)); return }
        if !ended {
            refill()
        }
        let frame = stateValue?.with { state -> RenderedFrame? in
            guard let state, !state.cancelled, !state.frames.isEmpty else { return nil }
            return state.takeFirst()
        }
        if let frame, let image = frame.image {
            if firstFrame == 0 { firstFrame = mediaLabNow() - openedAt }
            do { completion(.success(try mediaLabWebMImageSample(image, pts: CMTime(seconds: Double(frame.frame) * frame.duration, preferredTimescale: 1_000_000), duration: CMTime(seconds: frame.duration, preferredTimescale: 1_000_000)))) }
            catch { completion(.failure(.invalidReply)) }
        } else if stateValue?.with({ $0?.cancelled }) == true {
            completion(.failure(.rejected))
        } else if ended {
            completion(.success(nil))
        } else {
            queue.asyncAfter(deadline: .now() + .milliseconds(1)) { [weak self] in
                guard let self else { completion(.failure(.closed)); return }
                self.attempt(completion)
            }
        }
    }

    func close() { _ = cancelled.swap(true) }
}

private func mediaLabWebMPlaybackPass(client: MediaDecodeClient?, path: String, videoCount: Int, emoji: Bool, cached: Bool) -> [String: Any] {
    _ = MediaLabWebMRuntime.finishedCaches.swap(0)
    MediaLabWebMRuntime.client = client
    defer { MediaLabWebMRuntime.client = nil }
    do {
        let sink = try MediaLabPlayback(videoCount: videoCount, hasAudio: false, emoji: emoji)
        let group = DispatchGroup()
        let lock = NSLock()
        var errors: [String] = []
        var steps: [Double] = []
        var firstFrame = 0.0
        for track in 0 ..< videoCount {
            group.enter()
            Thread.detachNewThread {
                Thread.current.qualityOfService = .userInteractive
                defer { group.leave() }
                do {
                    let renderer = try MediaLabWebMRenderer(path: path, isolated: client != nil, emoji: emoji, track: track)
                    defer { renderer.close() }
                    let frames = MediaLabScheduledSource<CMSampleBuffer>(capacity: 1, read: renderer.read)
                    defer { frames.close() }
                    while try autoreleasepool(invoking: { () throws -> Bool in
                        guard let sample = try frames.next() else { return false }
                        try sink.enqueue(sample, track: track, audio: false)
                        return true
                    }) {}
                    lock.lock()
                    steps.append(contentsOf: renderer.renderSteps)
                    firstFrame = max(firstFrame, renderer.firstFrame)
                    lock.unlock()
                } catch {
                    lock.lock(); errors.append(String(describing: error)); lock.unlock()
                }
            }
        }
        guard group.wait(timeout: .now() + 60) == .success else { throw MediaLabFailure.message("Production WebM playback deadline") }
        if MediaLabWebMRuntime.finishedCaches.with({ $0 }) != (cached ? videoCount : 0) { errors.append("Unexpected production cache state") }
        var result = sink.finish()
        result["cache_state"] = cached ? "finished" : "empty"
        result["render_path"] = "production-WebmRenderer-RendererState"
        result["first_frame_ms"] = firstFrame
        result["p50_render_ms"] = mediaLabPercentile(steps, fraction: 0.50)
        result["p95_render_ms"] = mediaLabPercentile(steps, fraction: 0.95)
        if !errors.isEmpty { result["error"] = errors.joined(separator: "; ") }
        return result
    } catch { return ["scheduled": false, "error": String(describing: error)] }
}

func mediaLabWebMPlayback(client: MediaDecodeClient?, path: String, videoCount: Int, emoji: Bool) -> [String: Any] {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    MediaLabWebMRuntime.cacheID = directory.lastPathComponent
    LottieData.directoryOverride = directory.path + "/"
    defer { LottieData.directoryOverride = nil; try? FileManager.default.removeItem(at: directory) }
    var result = mediaLabWebMPlaybackPass(client: client, path: path, videoCount: videoCount, emoji: emoji, cached: false)
    result["cached_playback"] = mediaLabWebMPlaybackPass(client: client, path: path, videoCount: videoCount, emoji: emoji, cached: true)
    return result
}
