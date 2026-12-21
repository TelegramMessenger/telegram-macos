import ColorPalette
import Strings
import ImageDecodeXPC
import Cocoa
import SwiftSignalKit
import Postbox
import LoomAppKit; import Colors; import ColorEquality; import FoundationUtils
import TelegramCore
import Accelerate
import TelegramMediaPlayer
import MediaDecodeXPC
import CoreMedia

public protocol LottieRendererBridge: NSObject {
    var hasTerminalFailure: Bool { get }
    var terminalFailureCheck: () -> Bool { get }
    func renderFrame(with index: Int32, into buffer: UnsafeMutablePointer<UInt8>, width: Int32, height: Int32, bytesPerRow: Int32)
    func renderFrameIfPossible(with index: Int32, into buffer: UnsafeMutablePointer<UInt8>, width: Int32, height: Int32, bytesPerRow: Int32) -> Bool
    func renderFrameWaiting(with index: Int32, into buffer: UnsafeMutablePointer<UInt8>, width: Int32, height: Int32, bytesPerRow: Int32, timeout: TimeInterval) -> Bool
    func startFrame() -> Int32
    func endFrame() -> Int32
    func fps() -> Int32
    func setColor(_ color: NSColor, forKeyPath keyPath: String)
}

public extension LottieRendererBridge {
    var hasTerminalFailure: Bool { return false }
    var terminalFailureCheck: () -> Bool { return { [weak self] in self?.hasTerminalFailure ?? false } }
    func renderFrameIfPossible(with index: Int32, into buffer: UnsafeMutablePointer<UInt8>, width: Int32, height: Int32, bytesPerRow: Int32) -> Bool {
        renderFrame(with: index, into: buffer, width: width, height: height, bytesPerRow: bytesPerRow)
        return true
    }

    func renderFrameWaiting(with index: Int32, into buffer: UnsafeMutablePointer<UInt8>, width: Int32, height: Int32, bytesPerRow: Int32, timeout: TimeInterval) -> Bool {
        return renderFrameIfPossible(with: index, into: buffer, width: width, height: height, bytesPerRow: bytesPerRow)
    }
}

public var makeLottieRenderer:((Data, NSColor?, Int32?)->LottieRendererBridge?)? = nil


final class RenderAtomic<T> {
    private var lock: pthread_mutex_t
    private var value: T
    
    init(value: T) {
        self.lock = pthread_mutex_t()
        self.value = value
        pthread_mutex_init(&self.lock, nil)
    }
    
    deinit {
        pthread_mutex_destroy(&self.lock)
    }
    
    func with<R>(_ f: (T) -> R) -> R {
        pthread_mutex_lock(&self.lock)
        let result = f(self.value)
        pthread_mutex_unlock(&self.lock)
        
        return result
    }
    
    func modify(_ f: (T) -> T) -> T {
        pthread_mutex_lock(&self.lock)
        let result = f(self.value)
        self.value = result
        pthread_mutex_unlock(&self.lock)
        
        return result
    }
    
    func swap(_ value: T) -> T {
        pthread_mutex_lock(&self.lock)
        let previous = self.value
        self.value = value
        pthread_mutex_unlock(&self.lock)
        
        return previous
    }
}


public let lottieThreadPool: ThreadPool = ThreadPool(threadCount: 4, threadPriority: 1.0)
private let webPThreadPool = ThreadPool(threadCount: 4, threadPriority: 1.0)
public let lottieStateQueue = Queue(name: "lottieStateQueue", qos: .default)
private let lottieInitializationQueue: OperationQueue = {
    let queue = OperationQueue()
    queue.name = "lottieInitializationQueue"
    queue.maxConcurrentOperationCount = 3
    queue.qualityOfService = .default
    return queue
}()



public enum LottiePlayerState : Equatable {
    case initializing
    case failed
    case playing
    case stoped
    case finished
}

public protocol RenderedFrame {
    var duration: TimeInterval { get }
    var pixels: [UInt8]? { get }
    func releaseData()
    var image: CGImage? { get }
    var frame: Int32 { get }
}

final class RenderedWebpFrame : RenderedFrame, ValueEquatable {
    
    let frame: Int32
    let key: LottieAnimationEntryKey
    private let webpData: RemoteWebPImageFrame
    let _image: CGImage?
    init(key: LottieAnimationEntryKey, frame: Int32, webpData: RemoteWebPImageFrame) {
        self.key = key
        self.frame = frame
        self.webpData = webpData
        let image = webpData.image?._cgImage
        let filter = ContentFilter.current
        _image = filter.isIdentity ? image : image.map(filter.apply(to:))
    }
    
    func releaseData() {
    }
    
    var image: CGImage? {
        return _image
    }
    var duration: TimeInterval {
        return webpData.duration
    }
    var pixels: [UInt8]? {
        return nil
    }
    func isValueEqual(to rhs: RenderedWebpFrame) -> Bool {
        let lhs = self
        return lhs.key == rhs.key
    }
}

private let loops = RenderFpsLoops()

private struct RenderFpsToken : Hashable {
    
    struct LoopToken : Hashable, ValueEquatable {
        let duration: Double
        let queue: Queue
        func isValueEqual(to rhs: LoopToken) -> Bool {
            let lhs = self
            return lhs.duration == rhs.duration && lhs.queue === rhs.queue
        }
        func hash(into hasher: inout Hasher) {
            hasher.combine(duration)
        }
    }
    
    func deinstall() {
        loops.remove(token: self)
    }
    func install(_ callback:@escaping()->Void) {
        loops.add(token: self, callback: callback)
    }
    
    private let index: Int
    let value: LoopToken
    
    
    init(duration: Double, queue: Queue, index: Int) {
        self.value = .init(duration: duration, queue: queue)
        self.index = index
    }
    

    
    func hash(into hasher: inout Hasher) {
        hasher.combine(self.value)
        hasher.combine(self.index)
    }
}

public func setLottieRenderingSuspended(_ suspended: Bool) {
    loops.setSuspended(suspended)
}

private final class LottieMainBatch {
    var actions: [() -> Void] = []
}

private let lottieMainBatchKey = "org.telegram.lottie.main-batch"

public func lottieDispatchMain(_ action: @escaping () -> Void) {
    if let batch = Thread.current.threadDictionary[lottieMainBatchKey] as? LottieMainBatch {
        batch.actions.append(action)
    } else {
        DispatchQueue.main.async(execute: action)
    }
}

private func canMakeDirectFrameImage(size: NSSize, backingScale: Int, width: Int, height: Int) -> Bool {
    let scale = CGFloat(backingScale)
    return width > 0 && height > 0 && Int(max(size.width, 1) * scale) == width && Int(max(size.height, 1) * scale) == height
}

private func frameLayoutFits(_ count: Int, width: Int, height: Int, bytesPerRow: Int) -> Bool {
    guard width > 0, height > 0, bytesPerRow / 4 >= width else {
        return false
    }
    let (length, overflow) = height.multipliedReportingOverflow(by: bytesPerRow)
    return !overflow && count >= length
}

private func filterFrameIfNeeded(_ pixels: inout [UInt8], width: Int, height: Int, bytesPerRow: Int) {
    let filter = ContentFilter.current
    guard !filter.isIdentity, frameLayoutFits(pixels.count, width: width, height: height, bytesPerRow: bytesPerRow) else { return }
    filter.apply(&pixels, width: width, height: height, bytesPerRow: bytesPerRow, bitsPerPixel: 32, bitsPerComponent: 8, bitmapInfo: CGBitmapInfo(rawValue: LoomBitmap.bgra))
}

func mirrorFrameRows(_ pixels: inout [UInt8], width: Int, height: Int, bytesPerRow: Int) {
    guard width > 1, frameLayoutFits(pixels.count, width: width, height: height, bytesPerRow: bytesPerRow) else {
        return
    }
    for row in 0 ..< height {
        var left = row * bytesPerRow
        var right = left + (width - 1) * 4
        while left < right {
            pixels.swapAt(left, right)
            pixels.swapAt(left + 1, right + 1)
            pixels.swapAt(left + 2, right + 2)
            pixels.swapAt(left + 3, right + 3)
            left += 4
            right -= 4
        }
    }
}

func makeDirectFrameImage(source: [UInt8], width: Int, height: Int, bytesPerRow: Int) -> CGImage? {
    guard frameLayoutFits(source.count, width: width, height: height, bytesPerRow: bytesPerRow) else {
        return nil
    }
    let bufferSize = height * bytesPerRow
    let pool = LottieFrameBufferPool.shared
    if var destination = pool.take(bufferSize), let displayColorSpace = convertPixelsToDisplayColorSpace(source: source, destination: &destination, width: width, height: height, bytesPerRow: bytesPerRow) {
        filterFrameIfNeeded(&destination, width: width, height: height, bytesPerRow: bytesPerRow)
        let image = LoomBitmap.image(destination, width: width, height: height, bytesPerRow: bytesPerRow, space: displayColorSpace)
        pool.give(destination, size: bufferSize)
        return image
    }
    var pixels = source
    filterFrameIfNeeded(&pixels, width: width, height: height, bytesPerRow: bytesPerRow)
    return LoomBitmap.image(pixels, width: width, height: height, bytesPerRow: bytesPerRow, space: deviceColorSpace)
}

private func makeContextFrameImage(_ pixels: [UInt8], size: NSSize, backingScale: Int, width: Int, height: Int, bufferSize: Int) -> CGImage? {
    let scale = CGFloat(backingScale)
    let contextWidth = Int(max(size.width, 1) * scale)
    let contextHeight = Int(max(size.height, 1) * scale)
    let contextBytesPerRow = LoomBitmap.rowBytes(contextWidth)
    guard contextWidth > 0, contextHeight > 0 else {
        return nil
    }
    let (length, overflow) = contextHeight.multipliedReportingOverflow(by: contextBytesPerRow)
    guard !overflow, bufferSize <= length, bufferSize <= pixels.count else {
        return nil
    }
    var canvas = [UInt8](repeating: 0, count: length)
    canvas.replaceSubrange(0 ..< bufferSize, with: pixels[0 ..< bufferSize])
    filterFrameIfNeeded(&canvas, width: width, height: height, bytesPerRow: contextBytesPerRow)
    return LoomBitmap.image(canvas, width: contextWidth, height: contextHeight, bytesPerRow: contextBytesPerRow, space: deviceColorSpace)
}

func makeFrameImage(_ pixels: [UInt8], size: NSSize, backingScale: Int, width: Int, height: Int, bytesPerRow: Int) -> CGImage? {
    if canMakeDirectFrameImage(size: size, backingScale: backingScale, width: width, height: height) {
        return makeDirectFrameImage(source: pixels, width: width, height: height, bytesPerRow: bytesPerRow)
    }
    return makeContextFrameImage(pixels, size: size, backingScale: backingScale, width: width, height: height, bufferSize: height * bytesPerRow)
}

private func returnFramePixels(_ pixels: [UInt8]?, bufferSize: Int) {
    if let pixels {
        LottieFrameBufferPool.shared.give(pixels, size: bufferSize)
    }
}

private final class RenderFpsLoops {
    private let loops:Atomic<[RenderFpsToken.LoopToken: RenderFpsLoop]> = Atomic(value: [:])
    private let suspended = Atomic<Bool>(value: false)
    private let index = Atomic<Int>(value: 0)
    func setSuspended(_ value: Bool) {
        self.loops.with { loops in
            if self.suspended.swap(value) == value {
                return
            }
            for loop in loops.values {
                loop.setSuspended(value)
            }
        }
    }
    
    func getIndex() -> Int {
        return self.index.modify { $0 + 1 }
    }
    
    func add(token: RenderFpsToken, callback:@escaping()->Void) {
        _ = self.loops.modify { value in
            var value = value
            let loop: RenderFpsLoop
            if let current = value[token.value] {
                loop = current
            } else {
                loop = RenderFpsLoop(duration: token.value.duration, queue: token.value.queue, suspended: self.suspended.with { $0 })
                value[token.value] = loop
            }
            loop.add(token, callback: callback)
            return value
        }
    }

    func remove(token: RenderFpsToken) {
        _ = self.loops.modify { loops in
            var loops = loops
            let loop = loops[token.value]
            if let loop = loop {
                let isEmpty = loop.remove(token)
                if isEmpty {
                    loops.removeValue(forKey: token.value)
                }
            }
            return loops
        }
    }
}


private final class RenderFpsLoop {
    
    private let duration: Double
    private var timer: SwiftSignalKit.Timer?
    private let values = Atomic<[RenderFpsToken: () -> Void]>(value: [:])
    private let queue: Queue
    init(duration: Double, queue: Queue, suspended: Bool) {
        
        
        self.duration = duration
        self.queue = queue
        
        if !suspended {
            self.startTimer()
        }
    }
    
    private func startTimer() {
        let timer = SwiftSignalKit.Timer(timeout: duration, repeat: true, completion: { [weak self] in
            self?.loop()
        }, queue: queue)
        self.timer = timer
        timer.start()
    }
    
    func setSuspended(_ suspended: Bool) {
        self.queue.async { [weak self] in
            guard let self else {
                return
            }
            if suspended {
                self.timer?.invalidate()
                self.timer = nil
            } else if self.timer == nil {
                self.startTimer()
            }
        }
    }
    
    private func loop() {
        let values = self.values.with { $0 }
        let batch = LottieMainBatch()
        let threadDictionary = Thread.current.threadDictionary
        let previous = threadDictionary[lottieMainBatchKey]
        threadDictionary[lottieMainBatchKey] = batch
        for callback in values.values {
            callback()
        }
        threadDictionary[lottieMainBatchKey] = previous
        if !batch.actions.isEmpty {
            let actions = batch.actions
            DispatchQueue.main.async {
                for action in actions {
                    action()
                }
            }
        }
    }
    
    func remove(_ token: RenderFpsToken) -> Bool {
        return self.values.modify { current in
            var current = current
            current.removeValue(forKey: token)
            return current
        }.isEmpty
    }
    
    func add(_ token: RenderFpsToken, callback: @escaping()->Void) {
        _ = self.values.modify { current in
            var current = current
            current[token] = callback
            return current
        }
    }
}


final class RenderedWebmFrame : RenderedFrame, ValueEquatable {
    
    let _image: CGImage?
    let frame: Int32
    let size: NSSize
    let backingScale: Int
    let key: LottieAnimationEntryKey
    private var _pixels: [UInt8]?
    private let fps: Int
    let fromCache: Bool
    init(key: LottieAnimationEntryKey, frame: Int32, fps: Int, size: NSSize, pixels: [UInt8], backingScale: Int, fromCache: Bool = false) {
        self.key = key
        self.backingScale = backingScale
        self.size = size
        self.frame = frame
        self.fps = fps
        self.fromCache = fromCache
        
        let s:(w: Int, h: Int) = (w: Int(size.width) * backingScale, h: Int(size.height) * backingScale)
        let bytesPerRow = LoomBitmap.rowBytes(s.w)
        let bufferSize = s.h * bytesPerRow
        guard s.w > 0, s.h > 0, bufferSize > 0, pixels.count >= bufferSize else {
            self._pixels = pixels
            _image = nil
            return
        }
        var framePixels = pixels
        if key.mirror && !fromCache {
            mirrorFrameRows(&framePixels, width: s.w, height: s.h, bytesPerRow: bytesPerRow)
        }
        self._pixels = framePixels
        _image = makeFrameImage(framePixels, size: size, backingScale: backingScale, width: s.w, height: s.h, bytesPerRow: bytesPerRow)
    }
    
    var image: CGImage? {
        return _image
    }
    var duration: TimeInterval {
        return 1.0 / Double(self.fps)
    }
    var bufferSize: Int {
        let s:(w: Int, h: Int) = (w: Int(size.width) * backingScale, h: Int(size.height) * backingScale)
        let bytesPerRow = LoomBitmap.rowBytes(s.w)

        return s.h * bytesPerRow
    }
    var pixels: [UInt8]? {
        return _pixels
    }
    
    func releaseData() {
        returnFramePixels(_pixels, bufferSize: bufferSize)
        _pixels = nil
    }
    func isValueEqual(to rhs: RenderedWebmFrame) -> Bool {
        let lhs = self
        return lhs.key == rhs.key
    }
    
    deinit {
        returnFramePixels(_pixels, bufferSize: bufferSize)
    }
}


final class RenderedLottieFrame : RenderedFrame, ValueEquatable {
    let frame: Int32
    private(set) var pixels: [UInt8]?
    let size: NSSize
    let backingScale: Int
    let key: LottieAnimationEntryKey
    let fps: Int
    let fromCache: Bool
    
    let _image: CGImage?
    init(key: LottieAnimationEntryKey, fps: Int, frame: Int32, size: NSSize, pixels: [UInt8], backingScale: Int, fromCache: Bool = false) {
        self.key = key
        self.frame = frame
        self.size = size
        self.backingScale = backingScale
        self.fps = fps
        self.fromCache = fromCache
        
        let s:(w: Int, h: Int) = (w: Int(size.width) * backingScale, h: Int(size.height) * backingScale)
        let bytesPerRow = LoomBitmap.rowBytes(s.w)
        let bufferSize = s.h * bytesPerRow
        guard s.w > 0, s.h > 0, bufferSize > 0, pixels.count >= bufferSize else {
            self.pixels = pixels
            _image = nil
            return
        }
        var framePixels = pixels
        if key.mirror && !fromCache {
            mirrorFrameRows(&framePixels, width: s.w, height: s.h, bytesPerRow: bytesPerRow)
        }
        self.pixels = framePixels
        _image = makeFrameImage(framePixels, size: size, backingScale: backingScale, width: s.w, height: s.h, bytesPerRow: bytesPerRow)
    }
    init(reusing previous: RenderedLottieFrame, frame: Int32) {
        self.key = previous.key
        self.frame = frame
        self.size = previous.size
        self.pixels = nil
        self.backingScale = previous.backingScale
        self.fps = previous.fps
        self.fromCache = true
        self._image = previous._image
    }
    func releaseData() {
        returnFramePixels(pixels, bufferSize: bufferSize)
        pixels = nil
    }
    func isValueEqual(to rhs: RenderedLottieFrame) -> Bool {
        let lhs = self
        return lhs.frame == rhs.frame
    }
    var bufferSize: Int {
        let s:(w: Int, h: Int) = (w: Int(size.width) * backingScale, h: Int(size.height) * backingScale)
        return s.h * bytesPerRow
    }
    
    var bytesPerRow: Int {
        let s:(w: Int, h: Int) = (w: Int(size.width) * backingScale, h: Int(size.height) * backingScale)
        let bytesPerRow = LoomBitmap.rowBytes(s.w)
        return bytesPerRow
    }
    var duration: TimeInterval {
        return 1.0 / Double(self.fps)
    }
    var image: CGImage? {
        return _image
    }
    
    
    deinit {
        returnFramePixels(pixels, bufferSize: bufferSize)
    }
}


private final class RendererState  {
    private(set) var frames: [RenderedFrame] = []
    private(set) var previousFrame:RenderedFrame?
    private(set) var currentFrame: Int32
    let startFrame: Int32
    private let fallbackEndFrame: Int32
    private(set) var cancelled = false
    private(set) weak var container: RenderContainer?
    private(set) var renderIndex: Int32?
    private(set) var drewFrameThisLoop: Bool = false

    init(container: RenderContainer, currentFrame: Int32, startFrame: Int32, endFrame: Int32) {
        self.container = container
        self.currentFrame = currentFrame
        self.startFrame = startFrame
        self.fallbackEndFrame = endFrame
    }
    
    var endFrame: Int32 {
        return container?.endFrame ?? fallbackEndFrame
    }
    
    func withUpdatedFrames(_ frames: [RenderedFrame]) {
        self.frames = frames
    }
    func addFrame(_ frame: RenderedFrame) {
        self.container?.cacheFrame(frame)
        frame.releaseData()
        self.frames = self.frames + [frame]
        self.drewFrameThisLoop = true
    }
    
    func wrapToStart() {
        self.currentFrame = self.startFrame
        self.drewFrameThisLoop = false
    }
    
    func loopComplete() {
        self.container?.markFinished()
    }
    
    func updateCurrentFrame(_ currentFrame: Int32) {
        self.currentFrame = currentFrame
    }

    func takeFirst() -> RenderedFrame {
        var frames = self.frames
        if frames.first?.frame == endFrame {
            self.previousFrame = nil
        } else {
            self.previousFrame = frames.last
        }
        let prev = frames.removeFirst()
        self.renderIndex = prev.frame
        self.frames = frames
        return prev
    }
    
    func renderInput() -> (frame: Int32, container: RenderContainer?, frames: [RenderedFrame], previousFrame: RenderedFrame?) {
        return (currentFrame, container, frames, previousFrame)
    }
    
    func fail() {
        cancelled = true
        frames.removeAll()
        previousFrame = nil
        container = nil
        drewFrameThisLoop = false
    }

    func cancel() -> RendererState {
        self.cancelled = true
        
        return self
    }
}

private let maximum_rendered_frames: Int = 4

func lottieRetryDelay(attempts: Int) -> Double {
    return min(8.0, 0.25 * pow(2.0, Double(min(max(attempts, 1), 6) - 1)))
}

private let lottieInitializationAttempts = 6
private final class PlayerRenderer {
    
    private(set) var finished: Bool = false
    private var animation: LottieAnimation
    private var layer: Atomic<RenderContainer?> = Atomic(value: nil)
    private let updateState:(LottiePlayerState)->Void
    private let displayFrame: (RenderedFrame, LottieRunLoop)->Void
    private var renderToken: RenderFpsToken?
    private let release:()->Void
    private var displayReleased = false
    private var maxRefreshRate: Int = 60
    init(animation: LottieAnimation, displayFrame: @escaping(RenderedFrame, LottieRunLoop)->Void, release:@escaping()->Void, updateState:@escaping(LottiePlayerState)->Void) {
        self.animation = animation
        self.displayFrame = displayFrame
        self.updateState = updateState
        self.release = release
    }
    
    private var onDispose: (()->Void)?
    private var isInitializing: Bool = false
    private var initializationAttempts: Int = 0
    private var webPInitialization: ImageDecodeTask?
    private var pendingColors: [LottieColor] = []
    deinit {
        self.webPInitialization?.cancel()
        self.renderToken?.deinstall()
        self.onDispose?()
        _ = self.layer.swap(nil)
        self.releaseDisplay()
        self.updateState(.stoped)
    }
    
    
    private func releaseDisplay() {
        guard !displayReleased else { return }
        displayReleased = true
        release()
    }

    private func failPlayback(_ container: RenderContainer) {
        guard self.layer.with({ $0 === container }) else { return }
        self.onDispose?()
        self.onDispose = nil
        self.renderToken?.deinstall()
        self.renderToken = nil
        self.finished = true
        _ = self.layer.swap(nil)
        self.updateState(.failed)
        self.releaseDisplay()
    }

    func initializeAndPlay(maxRefreshRate: Int) {
        self.maxRefreshRate = maxRefreshRate
        self.updateState(.initializing)
        assert(animation.runOnQueue.isCurrent())
        self.startInitialization()
    }

    private func startInitialization() {
        if self.animation.type == .webp {
            let animation = self.animation
            let runOnQueue = animation.runOnQueue
            self.isInitializing = true
            self.webPInitialization = RemoteWebPImageDecoder.prepare(data: animation.compressed, scale: CGFloat(animation.backingScale)) { [weak self] result in
                runOnQueue.async { [weak self] in
                    guard let self else { return }
                    self.webPInitialization = nil
                    switch result {
                    case let .ready(decoder):
                        self.isInitializing = false
                        self.completeInitialization(WebPRenderer(animation: animation, decoder: decoder))
                    case .busy, .unavailable:
                        self.initializationAttempts = min(self.initializationAttempts + 1, lottieInitializationAttempts)
                        runOnQueue.after(lottieRetryDelay(attempts: self.initializationAttempts)) { [weak self] in self?.startInitialization() }
                    case .terminalFailure:
                        self.isInitializing = false
                        self.completeInitialization(nil)
                    }
                }
            }
            return
        }
        if self.animation.type == .webm {
            self.isInitializing = true
            let animation = self.animation
            let runOnQueue = animation.runOnQueue
            guard let path = String(data: animation.compressed, encoding: .utf8) else {
                self.isInitializing = false
                self.completeInitialization(nil)
                return
            }
            lottieInitializationQueue.addOperation { [weak self] in
                guard self != nil else { return }
                let supplyment: LottieFileSupplyment?
                switch animation.cache {
                case .temporaryLZ4: supplyment = LottieFileSupplyment(animation, bufferSize: animation.bufferSize, queue: Queue(), comparesFrames: false)
                case .none: supplyment = nil
                }
                let initialized = DispatchGroup()
                initialized.enter()
                let holder = Atomic<WebmRenderer?>(value: nil)
                let container = WebmRenderer(animation: animation, path: path, fileSupplyment: supplyment, isCancelled: { [weak self] in self == nil }) { [weak self] accepted in
                    initialized.notify(queue: runOnQueue.queue) {
                        let resolved = holder.swap(nil)
                        guard let self else { return }
                        self.isInitializing = false
                        self.completeInitialization(accepted ? resolved : nil)
                    }
                }
                _ = holder.swap(container)
                initialized.leave()
            }
            return
        }
        if Thread.isMainThread, case let .ready(container) = self.animation.initialize(waitingForService: false) {
            self.isInitializing = false
            self.completeInitialization(container)
            return
        }
        let animation = self.animation
        let runOnQueue = animation.runOnQueue
        self.isInitializing = true
        lottieInitializationQueue.addOperation { [weak self] in
            if self == nil {
                return
            }
            let container = animation.initialize()
            runOnQueue.async {
                guard let self = self else {
                    return
                }
                self.isInitializing = false
                self.completeInitialization(container)
            }
        }
    }
    
    private func completeInitialization(_ container: RenderContainer?) {
        if container == nil, (self.animation.type == .lottie || self.animation.type == .webm), !self.animation.compressed.isEmpty, self.initializationAttempts < lottieInitializationAttempts {
            self.initializationAttempts += 1
            self.isInitializing = true
            self.animation.runOnQueue.after(lottieRetryDelay(attempts: self.initializationAttempts), { [weak self] in
                self?.startInitialization()
            })
            return
        }
        if let container = container {
            let pendingColors = self.pendingColors
            self.pendingColors = []
            for color in pendingColors {
                container.setColor(color.color, keyPath: color.keyPath)
            }
            self.play(self.layer.modify({_ in container })!)
        } else {
            self.pendingColors = []
            self.updateState(.failed)
        }
    }
    
    func playAgain() {
        self.layer.with { container -> Void in
            if let container = container {
                self.play(container)
            }
        }
    }
    
    func setColors(_ colors: [LottieColor]) {
        if self.isInitializing {
            self.pendingColors.append(contentsOf: colors)
            return
        }
        self.layer.with { container -> Void in
            for color in colors {
                container?.setColor(color.color, keyPath: color.keyPath)
            }
        }
    }
    
    private var getCurrentFrame:()->Int32? = { return nil }
    var currentFrame: Int32? {
        return self.getCurrentFrame()
    }
    private var getTotalFrames:()->Int32? = { return nil }
    var totalFrames: Int32? {
        return self.getTotalFrames()
    }
    
    private func play(_ player: RenderContainer) {
        
        self.onDispose?()
        self.onDispose = nil
        self.renderToken?.deinstall()
        self.renderToken = nil
        
        self.finished = false
        
        let runOnQueue = animation.runOnQueue
        
        let maximum_renderer_frames: Int = Thread.isMainThread ? 2 : maximum_rendered_frames
        
        let fps: Int = max(1, min(player.fps, max(30, maxRefreshRate)))
        let mainFps: Int = player.mainFps
        let frameStep: Int32 = mainFps >= fps ? max(1, Int32(round(Float(mainFps) / Float(fps)))) : 1
        
        let maxFrames:Int32 = 180
        var currentFrame: Int32 = 0
        var startFrame: Int32 = min(min(player.startFrame, maxFrames), min(player.endFrame, maxFrames))
        var endFrame: Int32 = min(player.endFrame, maxFrames)
        switch self.animation.playPolicy {
        case let .loopAt(firstStart, range):
            startFrame = range.lowerBound
            endFrame = range.upperBound
            if let firstStart = firstStart {
                currentFrame = firstStart
            }
        case let .toEnd(from):
            startFrame = max(min(from, endFrame - 1), startFrame)
            currentFrame = max(min(from, endFrame - 1), startFrame)
        case let .toStart(from):
            startFrame = 1
            
            currentFrame = max(min(from, endFrame - 1), startFrame)
        default:
            break
        }
        
        let initialState = RendererState(container: player, currentFrame: currentFrame, startFrame: startFrame, endFrame: endFrame)
        
        var stateValue:RenderAtomic<RendererState?>? = RenderAtomic(value: initialState)
        let updateState:(_ f:(RendererState?)->RendererState?)->Void = { [weak stateValue] f in
            _ = stateValue?.modify(f)
        }
        
        self.getCurrentFrame = { [weak stateValue] in
            return stateValue?.with { $0?.renderIndex }
        }
        self.getTotalFrames = { [weak stateValue] in
            return stateValue?.with { $0?.endFrame }
        }
        
        var framesTask: ThreadPoolTask? = nil
        
        let isRendering: Atomic<Bool> = Atomic(value: false)
        
        var renderNext:(()->Void)? = nil
        
        var add_frames_impl:(()->Void)? = nil
        
        self.onDispose = {
            updateState {
                $0?.cancel()
            }
            framesTask?.cancel()
            framesTask = nil
            renderNext = nil
            add_frames_impl = nil
            _ = stateValue?.swap(nil)
            stateValue = nil
        }
        
        let currentState:(_ state: RenderAtomic<RendererState?>?) -> RendererState? = { state in
            return state?.with { $0 }
        }
        
        var askedRender: Bool = false
        var playedCount: Int32 = 0
        var loopCount: Int32 = 0
        var previousFrame: Int32 = 0
        var currentPlayerState: LottiePlayerState? = nil
        let starvation: Atomic<(attempts: Int, retryAt: CFAbsoluteTime)> = Atomic(value: (0, 0))
        let framesLock = NSLock()

        let render:()->Void = { [weak self, weak stateValue] in
            var hungry: Bool = false
            var cancelled: Bool = false
            if let renderer = self {
                var current: RenderedFrame?
                updateState { stateValue in
                    guard let state = stateValue else {
                        return stateValue
                    }
                    guard !state.frames.isEmpty else {
                        cancelled = state.cancelled
                        hungry = starvation.with { CFAbsoluteTimeGetCurrent() >= $0.retryAt }
                        return state
                    }
                    current = state.takeFirst()
                    hungry = state.frames.count < maximum_renderer_frames - 1 && starvation.with { CFAbsoluteTimeGetCurrent() >= $0.retryAt }
                    cancelled = state.cancelled
                    return state
                }
                
                
                if !cancelled {
                    if let current = current {
                        let displayFrame = renderer.displayFrame
                        let updateState = renderer.updateState
                        displayFrame(current, .init(fps: fps))
                        playedCount += 1
                        if current.frame > 0 {
                            if currentPlayerState != .playing {
                                updateState(.playing)
                                currentPlayerState = .playing
                            }
                        }
                        
                        if previousFrame > current.frame {
                            loopCount += 1
                        }
                        
                        previousFrame = current.frame
                        
                        if let triggerOn = renderer.animation.triggerOn {
                            let effectiveStart = currentState(stateValue)?.startFrame ?? startFrame
                            let effectiveEnd = currentState(stateValue)?.endFrame ?? endFrame
                            if lottieShouldFireTrigger(triggerOn.0, frame: current.frame, startFrame: effectiveStart, endFrame: effectiveEnd, frameStep: frameStep) {
                                lottieDispatchMain(triggerOn.1)
                            }
                        }
                        
                        let finish:()->Void = {
                            renderer.finished = true
                            cancelled = true
                            if currentPlayerState != .finished {
                                updateState(.finished)
                                currentPlayerState = .finished
                            }
                            renderer.renderToken?.deinstall()
                            renderer.renderToken = nil
                            framesTask?.cancel()
                            let onFinish = renderer.animation.onFinish ?? {}
                            lottieDispatchMain(onFinish)
                        }
                        
                        switch renderer.animation.playPolicy {
                        case .loop:
                            break
                        case let .loopAt(_, range):
                            if current.frame == range.upperBound {
                                finish()
                            }
                        case .once:
                            if let endFrame = currentState(stateValue)?.endFrame, current.frame + frameStep >= endFrame {
                                finish()
                            }
                        case .onceEnd, .toEnd:
                            if let state = currentState(stateValue), state.endFrame - current.frame <= frameStep  {
                                finish()
                            }
                        case .toStart:
                            if current.frame <= 1, playedCount > 1 {
                                finish()
                            }
                        case let .framesCount(limit):
                            if limit <= playedCount {
                                finish()
                            }
                        case let .onceToFrame(frame):
                            if frame <= current.frame  {
                                finish()
                            }
                        case let .playCount(count):
                            if loopCount >= count {
                                finish()
                            }
                        }
                        
                    }
                    if !renderer.finished {
                        let duration = current?.duration ?? (1.0 / TimeInterval(fps))
                        if duration > 0, (renderer.totalFrames ?? 0) > 1 {
                            let loopToken = RenderFpsToken.LoopToken(duration: duration, queue: runOnQueue)
                            if renderer.renderToken?.value != loopToken {
                                renderer.renderToken?.deinstall()
                                let token = RenderFpsToken(duration: duration, queue: runOnQueue, index: loops.getIndex())
                                token.install {
                                    renderNext?()
                                }
                                renderer.renderToken = token
                            }
                        }
                        
                    }
                }
                let isRendering = isRendering.with { $0 }
                if hungry && !isRendering && !cancelled && !askedRender {
                    askedRender = true
                    add_frames_impl?()
                }
            }
            
        }
        
        renderNext = {
            render()
        }
        
        var firstTimeRendered: Bool = true
        
        let maximum = max(1, Int(initialState.endFrame) - Int(initialState.startFrame))
        framesTask = ThreadPoolTask { [weak self, weak stateValue] state in
            guard framesLock.try() else {
                runOnQueue.async {
                    askedRender = false
                }
                return
            }
            _ = isRendering.swap(true)
            var starved = false
            var waitingForFrame = false
            var waitingContainer: RenderContainer?
            var producedFrame = false
            var wrappedWithoutFrame = false
            var terminalFailure = false
            var failedContainer: RenderContainer?
            while let atomic = stateValue, !state.cancelled.with({ $0 }) {
                let input = atomic.with { value -> (state: RendererState, frame: Int32, container: RenderContainer?, frames: [RenderedFrame], previousFrame: RenderedFrame?)? in
                    guard let value = value, !value.cancelled, value.frames.count < min(maximum_renderer_frames, maximum) else {
                        return nil
                    }
                    let input = value.renderInput()
                    return (value, input.frame, input.container, input.frames, input.previousFrame)
                }
                guard let input = input else {
                    break
                }
                terminalFailure = input.container?.hasTerminalFailure == true
                let frame: RenderFrameResult = terminalFailure ? .end : (input.container?.renderResult(at: input.frame, frames: input.frames, previousFrame: input.previousFrame) ?? .end)

                let proceed = atomic.with { value -> Bool in
                    guard let value = value, value === input.state, !value.cancelled else {
                        return false
                    }
                    guard value.currentFrame == input.frame else {
                        return true
                    }
                    if terminalFailure {
                        value.withUpdatedFrames([])
                        _ = value.cancel()
                        return false
                    }
                    if case .failed = frame {
                        failedContainer = input.container
                        value.fail()
                        waitingForFrame = false
                        waitingContainer = nil
                        starved = false
                        producedFrame = false
                        return false
                    }
                    if case .waiting = frame {
                        waitingForFrame = true
                        waitingContainer = input.container
                        return false
                    }
                    if case let .value(frame) = frame {
                        producedFrame = true
                        wrappedWithoutFrame = false
                        value.updateCurrentFrame(input.frame + frameStep)
                        value.addFrame(frame)
                        return true
                    } else if value.startFrame != input.frame, !wrappedWithoutFrame,
                              input.frame > value.endFrame || (value.drewFrameThisLoop && input.frame == value.endFrame) {
                        wrappedWithoutFrame = true
                        value.wrapToStart()
                        value.loopComplete()
                        return true
                    } else {
                        starved = !terminalFailure
                        return false
                    }
                }
                if !proceed {
                    break
                }
            }
            framesLock.unlock()
            _ = isRendering.swap(false)
            var retryDelay: Double?
            var armedAvailabilityCallback = false
            if waitingForFrame {
                _ = starvation.swap((0, 0))
                if let waitingContainer {
                    armedAvailabilityCallback = waitingContainer.setOnFrameAvailable {
                        runOnQueue.async {
                            guard !askedRender, !isRendering.with({ $0 }), let state = currentState(stateValue), !state.cancelled else {
                                return
                            }
                            askedRender = true
                            add_frames_impl?()
                        }
                    }
                }
                retryDelay = armedAvailabilityCallback ? 0.025 : 0.001
            } else if starved {
                let attempts = starvation.with { $0.attempts } + 1
                let delay = lottieRetryDelay(attempts: attempts)
                _ = starvation.swap((attempts, CFAbsoluteTimeGetCurrent() + delay))
                retryDelay = delay
            } else {
                _ = starvation.swap((0, 0))
            }
            runOnQueue.async {
                askedRender = false
                if terminalFailure {
                    self?.renderToken?.deinstall()
                    self?.renderToken = nil
                    framesTask?.cancel()
                    self?.updateState(.failed)
                    return
                }
                if let failedContainer {
                    self?.failPlayback(failedContainer)
                    return
                }
                if firstTimeRendered && producedFrame {
                    firstTimeRendered = false
                    render()
                }
                if let retryDelay = retryDelay {
                    runOnQueue.after(retryDelay, {
                        if waitingForFrame {
                            guard !askedRender, !isRendering.with({ $0 }), let state = currentState(stateValue), !state.cancelled else {
                                return
                            }
                            askedRender = true
                            add_frames_impl?()
                        } else {
                            renderNext?()
                        }
                    })
                }
            }
        }
        
        let frameThreadPool = self.animation.type == .webp ? webPThreadPool : lottieThreadPool
        let add_frames:()->Void = {
            if let framesTask = framesTask {
                frameThreadPool.addTask(framesTask)
            }
        }
        
        add_frames_impl = add_frames
        add_frames()
        
    }
    
}

public final class AnimationPlayerContext {
    private let rendererRef: QueueLocalObject<PlayerRenderer>
    fileprivate let animation: LottieAnimation
    public init(_ animation: LottieAnimation, maxRefreshRate: Int = 60, displayFrame: @escaping(RenderedFrame, LottieRunLoop)->Void, release:@escaping()->Void, updateState: @escaping(LottiePlayerState)->Void) {
        self.animation = animation
        self.rendererRef = QueueLocalObject(queue: animation.runOnQueue, generate: {
            return PlayerRenderer(animation: animation, displayFrame: displayFrame, release: release, updateState: { state in
                delay(0.032, closure: {
                    updateState(state)
                })
            })
        })
        
        self.rendererRef.with { renderer in
            renderer.initializeAndPlay(maxRefreshRate: maxRefreshRate)
        }
    }
    
    public func playAgain() {
        self.rendererRef.with { renderer in
            if renderer.finished {
                renderer.playAgain()
            }
        }
    }
    
    public func setColors(_ colors: [LottieColor]) {
        self.rendererRef.with { renderer in
            renderer.setColors(colors)
        }
    }
    
    public var currentFrame:Int32? {
        var currentFrame:Int32? = nil
        self.rendererRef.syncWith { renderer in
            currentFrame = renderer.currentFrame
        }
        return currentFrame
    }
    public var totalFrames:Int32? {
        var totalFrames:Int32? = nil
        self.rendererRef.syncWith { renderer in
            totalFrames = renderer.totalFrames
        }
        return totalFrames
    }
}


public enum ASLiveTime : Int {
    case chat = 3_600
    case thumb = 259200
    case effect = 241_920 // 7 days
}

public enum ASCachePurpose {
    case none
    case temporaryLZ4(ASLiveTime)
}

public struct LottieAnimationEntryKey : Hashable {
    public let size: CGSize
    public let backingScale: Int
    public let key:LottieAnimationKey
    public let fitzModifier: Int32?
    public let colors: [LottieColor]
    public let mirror: Bool
    public init(key: LottieAnimationKey, size: CGSize, backingScale: Int = Int(System.backingScale), fitzModifier: Int32? = nil, colors: [LottieColor] = [], mirror: Bool = false) {
        self.key = key
        self.size = size
        self.backingScale = backingScale
        self.fitzModifier = fitzModifier
        self.colors = colors
        self.mirror = mirror
    }
    
    public func withUpdatedColors(_ colors: [LottieColor]) -> LottieAnimationEntryKey {
        return LottieAnimationEntryKey(key: key, size: size, backingScale: backingScale, fitzModifier: fitzModifier, colors: colors, mirror: mirror)
    }
    public func withUpdatedBackingScale(_ backingScale: Int) -> LottieAnimationEntryKey {
        return LottieAnimationEntryKey(key: key, size: size, backingScale: backingScale, fitzModifier: fitzModifier, colors: colors, mirror: mirror)
    }
    
    public func hash(into hasher: inout Hasher) {
        hasher.combine(size.width)
        hasher.combine(size.height)
        hasher.combine(backingScale)
        hasher.combine(key)
        if let fitzModifier = fitzModifier {
            hasher.combine(fitzModifier)
        }
        for color in colors {
            hasher.combine(color.keyPath)
            hasher.combine(color.color.argb)
        }
        hasher.combine(mirror)
    }
}

public enum LottieAnimationKey : Hashable {
    case media(MediaId?)
    case bundle(String)
}

public enum LottiePlayPolicy : Hashable, ValueEquatable {
    case loop
    case loopAt(firstStart:Int32?, range: ClosedRange<Int32>)
    case once
    case onceEnd
    case toEnd(from: Int32)
    case toStart(from: Int32)
    case framesCount(Int32)
    case onceToFrame(Int32)
    case playCount(Int32)
    
    
    public func isValueEqual(to rhs: LottiePlayPolicy) -> Bool {
    
    
        let lhs = self
        switch lhs {
        case .loop:
            if case .loop = rhs {
                return true
            }
        case let .loopAt(firstStart, range):
            if case .loopAt(firstStart, range) = rhs {
                return true
            }
        case .once:
            if case .once = rhs {
                return true
            }
        case .onceEnd:
            if case .onceEnd = rhs {
                return true
            }
        case .toEnd:
            if case .toEnd = rhs {
                return true
            }
        case .toStart:
            if case .toStart = rhs {
                return true
            }
        case let .framesCount(count):
            if case .framesCount(count) = rhs {
                return true
            }
        case let .onceToFrame(count):
            if case .onceToFrame(count) = rhs {
                return true
            }
        case .playCount:
            if case .playCount = rhs {
                return true
            }
        }
        return false
    }

}

public struct LottieColor : Equatable {
    public let keyPath: String
    public let color: NSColor
    public init(keyPath: String, color: NSColor) {
        self.keyPath = keyPath
        self.color = color
    }
    public init(keyPath: String, cgColor: CGColor) {
        self.keyPath = keyPath
        self.color = NSColor(cgColor: cgColor) ?? .black
    }
}

func lottieShouldFireTrigger(_ trigger: LottiePlayerTriggerFrame, frame: Int32, startFrame: Int32, endFrame: Int32, frameStep: Int32) -> Bool {
    let step = max(1, frameStep)
    switch trigger {
    case .first:
        return startFrame == frame
    case .last:
        let target = max(startFrame, endFrame - max(2, step))
        return frame >= target && frame - step < target
    case let .custom(index):
        return frame == index || (step > 1 && frame > index && frame - step < index)
    }
}

func lottieShouldMarkCacheFinished(playPolicy: LottiePlayPolicy, loopHadFallback: Bool) -> Bool {
    guard !loopHadFallback else {
        return false
    }
    switch playPolicy {
    case .loop, .once, .onceEnd, .playCount:
        return true
    case .loopAt, .toEnd, .toStart, .framesCount, .onceToFrame:
        return false
    }
}

public enum LottiePlayerTriggerFrame : Equatable {
    case first
    case last
    case custom(Int32)
}

public enum RenderFrameResult {
    case value(RenderedFrame)
    case waiting
    case end
    case failed
}

public protocol RenderContainer : AnyObject {
    var hasTerminalFailure: Bool { get }
    func renderResult(at frame: Int32, frames: [RenderedFrame], previousFrame: RenderedFrame?) -> RenderFrameResult
    func render(at frame: Int32, frames: [RenderedFrame], previousFrame: RenderedFrame?) -> RenderedFrame?
    func renderWaiting(at frame: Int32, timeout: TimeInterval) -> RenderedFrame?
    func cacheFrame(_ current: RenderedFrame)
    func markFinished()
    func setColor(_ color: NSColor, keyPath: String)
    func setOnFrameAvailable(_ callback: (() -> Void)?) -> Bool
    
    var endFrame: Int32 { get }
    var startFrame: Int32 { get }
    
    var fps: Int { get }
    var mainFps: Int { get }

}

public extension RenderContainer {
    var hasTerminalFailure: Bool { return false }
    func setOnFrameAvailable(_ callback: (() -> Void)?) -> Bool { return false }
    func renderResult(at frame: Int32, frames: [RenderedFrame], previousFrame: RenderedFrame?) -> RenderFrameResult {
        if let frame = render(at: frame, frames: frames, previousFrame: previousFrame) { return .value(frame) }
        return .end
    }

    func renderWaiting(at frame: Int32, timeout: TimeInterval) -> RenderedFrame? {
        return self.render(at: frame, frames: [], previousFrame: nil)
    }
}

private final class WebPRenderer : RenderContainer {
    var hasTerminalFailure: Bool { return decoder.hasTerminalFailure }
    
    private let animation: LottieAnimation
    private let decoder: RemoteWebPImageDecoder
    
    init(animation: LottieAnimation, decoder: RemoteWebPImageDecoder) {
        self.animation = animation
        self.decoder = decoder
    }
    
    func render(at frame: Int32, frames: [RenderedFrame], previousFrame: RenderedFrame?) -> RenderedFrame? {
        if let webpFrame = self.decoder.frame(at: UInt(frame), decodeForDisplay: true) {
            return RenderedWebpFrame(key: animation.key, frame: frame, webpData: webpFrame)
        } else {
            return nil
        }
    }
    func cacheFrame(_ current: RenderedFrame) {
        
    }
    func markFinished() {
        
    }
    func setColor(_ color: NSColor, keyPath: String) {
        
    }
    var endFrame: Int32 {
        return Int32(decoder.frameCount)
    }
    var startFrame: Int32 {
        return 0
    }
    var fps: Int {
        return 1
    }
    var mainFps: Int {
        return 1
    }
}

private final class WebmExportRenderer : RenderContainer {

    private let animation: LottieAnimation
    private var decoder: SoftwareVideoSource?
    private let framerate: Int


    private var index: Int32 = 1

    private let fileSupplyment: LottieFileSupplyment?
    private let detectedEndFrame: Atomic<Int32?>

    init(animation: LottieAnimation, decoder: SoftwareVideoSource, fileSupplyment: LottieFileSupplyment?) {
        self.animation = animation
        self.decoder = decoder
        self.framerate = decoder.getFramerate()
        self.fileSupplyment = fileSupplyment
        if let storedEndFrame = fileSupplyment?.endFrame, storedEndFrame > 0 {
            self.detectedEndFrame = Atomic(value: storedEndFrame)
        } else {
            self.detectedEndFrame = Atomic(value: nil)
        }
    }

    private func reachedEnd(at frameIndex: Int32) {
        guard frameIndex > 0 else {
            return
        }
        let updated = self.detectedEndFrame.modify { current in
            return current ?? frameIndex
        }
        if updated == frameIndex, let fileSupplyment = self.fileSupplyment, fileSupplyment.endFrame != frameIndex {
            fileSupplyment.initialize(fps: Int32(self.fps), startFrame: 0, endFrame: frameIndex)
        }
    }

    func render(at frameIndex: Int32, frames: [RenderedFrame], previousFrame: RenderedFrame?) -> RenderedFrame? {

        let s:(w: Int, h: Int) = (w: Int(animation.size.width) * animation.backingScale, h: Int(animation.size.height) * animation.backingScale)

        if let fileSupplyment = fileSupplyment {
            let previous = frameIndex == startFrame ? nil : frames.last ?? previousFrame
            if let pixels = fileSupplyment.readFrame(frame: Int(frameIndex)) {
                return RenderedWebmFrame(key: animation.key, frame: frameIndex, fps: self.fps, size: animation.size, pixels: pixels, backingScale: animation.backingScale, fromCache: true)
            }
            if fileSupplyment.isFinished {
                self.reachedEnd(at: frameIndex)
                return nil
            }
        }

        guard let decoder = self.decoder else {
            return nil
        }
        let frameAndLoop = decoder.readFrame(maxPts: nil)
        if frameAndLoop.0 == nil {
            self.reachedEnd(at: frameIndex)
            return nil
        }

        guard let frame = frameAndLoop.0 else {
            return nil
        }

        self.index += 1

        func processFrame(frame: MediaTrackFrame, s: (w: Int, h: Int)) -> [UInt8]? {
            let destBytesPerRow = LoomBitmap.rowBytes(s.w)
            let bufferSize = s.h * destBytesPerRow

            var destData = Data(count: bufferSize)

            let result = destData.withUnsafeMutableBytes { (destBytes: UnsafeMutableRawBufferPointer) -> Bool in
                guard let destBaseAddress = destBytes.baseAddress else { return false }
                let destBufferPointer = destBaseAddress.assumingMemoryBound(to: UInt8.self)

                guard let imageBuffer = CMSampleBufferGetImageBuffer(frame.sampleBuffer) else { return false }
                CVPixelBufferLockBaseAddress(imageBuffer, CVPixelBufferLockFlags(rawValue: 0))

                let sourceBytesPerRow = CVPixelBufferGetBytesPerRow(imageBuffer)
                let width = CVPixelBufferGetWidth(imageBuffer)
                let height = CVPixelBufferGetHeight(imageBuffer)
                guard let srcData = CVPixelBufferGetBaseAddress(imageBuffer) else {
                    CVPixelBufferUnlockBaseAddress(imageBuffer, CVPixelBufferLockFlags(rawValue: 0))
                    return false
                }

                var sourceBuffer = vImage_Buffer(data: srcData, height: vImagePixelCount(height), width: vImagePixelCount(width), rowBytes: sourceBytesPerRow)
                var destBuffer = vImage_Buffer(data: destBufferPointer, height: vImagePixelCount(s.h), width: vImagePixelCount(s.w), rowBytes: destBytesPerRow)

                let error = vImageScale_ARGB8888(&sourceBuffer, &destBuffer, nil, vImage_Flags(kvImageDoNotTile))

                CVPixelBufferUnlockBaseAddress(imageBuffer, CVPixelBufferLockFlags(rawValue: 0))

                return error == kvImageNoError
            }

            return result ? [UInt8](destData) : nil
        }

        if let pixels = processFrame(frame: frame, s: s) {
            return RenderedWebmFrame(key: animation.key, frame: frameIndex, fps: self.fps, size: animation.size, pixels: pixels, backingScale: animation.backingScale)
        } else {
            return nil
        }
    }
    func cacheFrame(_ current: RenderedFrame) {
        if let fileSupplyment = fileSupplyment, (current as? RenderedWebmFrame)?.fromCache != true {
            fileSupplyment.addFrame(pixels: current.pixels!, frame: current.frame)
        }
    }
    func markFinished() {
        if let fileSupplyment = fileSupplyment {
            fileSupplyment.markFinished()
            self.decoder = nil
        }
    }
    func setColor(_ color: NSColor, keyPath: String) {

    }
    var endFrame: Int32 {
        return self.detectedEndFrame.with { $0 } ?? Int32(180)
    }
    var startFrame: Int32 {
        return 0
    }
    var fps: Int {
        return min(30, framerate)
    }
    var mainFps: Int {
        return 1
    }
}


private final class WebmRenderer : RenderContainer {

    private let animation: LottieAnimation
    private let decoder = Atomic<IsolatedVideoSource?>(value: nil)
    private let initializationFailed = Atomic(value: false)
    private let framerate: Atomic<Int>


    private var index: Int32 = 1

    private let fileSupplyment: LottieFileSupplyment?
    private let detectedEndFrame: Atomic<Int32?>

    init(animation: LottieAnimation, path: String, fileSupplyment: LottieFileSupplyment?, isCancelled: @escaping () -> Bool = { false }, ready: ((Bool) -> Void)? = nil) {
        self.animation = animation
        self.fileSupplyment = fileSupplyment
        self.framerate = Atomic(value: max(1, Int(fileSupplyment?.fps ?? 30)))
        if let storedEndFrame = fileSupplyment?.endFrame, storedEndFrame > 0 {
            self.detectedEndFrame = Atomic(value: storedEndFrame)
        } else {
            self.detectedEndFrame = Atomic(value: nil)
        }
        if fileSupplyment?.isFinished == true {
            ready?(true)
        } else {
            IsolatedVideoSource.open(path: path, isCancelled: { [weak self] in self == nil || isCancelled() }) { [weak self] source in
                guard let self else { return }
                if let source { _ = self.framerate.swap(max(1, source.framerate)) }
                _ = self.decoder.swap(source)
                _ = self.initializationFailed.swap(source == nil)
                ready?(source != nil)
            }
        }
    }

    func setOnFrameAvailable(_ callback: (() -> Void)?) -> Bool {
        guard let source = self.decoder.with({ $0 }) else {
            return false
        }
        source.setOnAvailable(callback)
        return true
    }

    private func reachedEnd(at frameIndex: Int32) {
        guard frameIndex > 0 else {
            return
        }
        let updated = self.detectedEndFrame.modify { current in
            return current ?? frameIndex
        }
        if updated == frameIndex, let fileSupplyment = self.fileSupplyment, fileSupplyment.endFrame != frameIndex {
            fileSupplyment.initialize(fps: Int32(self.fps), startFrame: 0, endFrame: frameIndex)
        }
    }

    func renderWaiting(at frame: Int32, timeout: TimeInterval) -> RenderedFrame? {
        guard !Thread.isMainThread else { return render(at: frame, frames: [], previousFrame: nil) }
        let deadline = ProcessInfo.processInfo.systemUptime + max(0, timeout)
        repeat {
            if let result = render(at: frame, frames: [], previousFrame: nil) { return result }
            if initializationFailed.with({ $0 }) || detectedEndFrame.with({ $0.map { frame >= $0 } ?? false }) { return nil }
            if ProcessInfo.processInfo.systemUptime >= deadline { return nil }
            Thread.sleep(forTimeInterval: 0.001)
        } while true
    }

    func render(at frameIndex: Int32, frames: [RenderedFrame], previousFrame: RenderedFrame?) -> RenderedFrame? {
        if case let .value(frame) = renderResult(at: frameIndex, frames: frames, previousFrame: previousFrame) { return frame }
        return nil
    }

    func renderResult(at frameIndex: Int32, frames: [RenderedFrame], previousFrame: RenderedFrame?) -> RenderFrameResult {

        guard !initializationFailed.with({ $0 }) else { return .failed }
        let s:(w: Int, h: Int) = (w: Int(animation.size.width) * animation.backingScale, h: Int(animation.size.height) * animation.backingScale)

        if let fileSupplyment = fileSupplyment {
            let previous = frameIndex == startFrame ? nil : frames.last ?? previousFrame
            if let pixels = fileSupplyment.readFrame(frame: Int(frameIndex)) {
                return .value(RenderedWebmFrame(key: animation.key, frame: frameIndex, fps: self.fps, size: animation.size, pixels: pixels, backingScale: animation.backingScale, fromCache: true))
            }
            if fileSupplyment.isFinished {
                self.reachedEnd(at: frameIndex)
                return .end
            }
        }

        guard let decoder = self.decoder.with({ $0 }) else { return initializationFailed.with({ $0 }) ? .failed : .waiting }
        let decoded: MediaDecodeVideoFrame
        switch decoder.takeFrame() {
        case let .value(frame): decoded = frame
        case .end:
            self.reachedEnd(at: frameIndex)
            return .end
        case .waiting:
            return .waiting
        case .failed:
            return fail()
        }
        let bytesPerRow = LoomBitmap.rowBytes(s.w)
        let unpremultiply = (LoomBitmap.bgra & CGImageAlphaInfo.premultipliedFirst.rawValue) == 0
        guard let data = isolatedWebmPixels(decoded.pixelBuffer, width: s.w, height: s.h, bytesPerRow: bytesPerRow, unpremultiply: unpremultiply) else { return fail() }
        self.index += 1
        return .value(RenderedWebmFrame(key: animation.key, frame: frameIndex, fps: self.fps, size: animation.size, pixels: [UInt8](data), backingScale: animation.backingScale))
    }
    private func fail() -> RenderFrameResult {
        _ = initializationFailed.swap(true)
        _ = decoder.swap(nil)
        return .failed
    }

    func cacheFrame(_ current: RenderedFrame) {
        if let fileSupplyment = fileSupplyment, (current as? RenderedWebmFrame)?.fromCache != true {
            fileSupplyment.addFrame(pixels: current.pixels!, frame: current.frame)
        }
    }
    func markFinished() {
        if let fileSupplyment = fileSupplyment {
            fileSupplyment.markFinished()
            _ = self.decoder.swap(nil)
        }
    }
    func setColor(_ color: NSColor, keyPath: String) {

    }
    var endFrame: Int32 {
        return self.detectedEndFrame.with { $0 } ?? Int32(180)
    }
    var startFrame: Int32 {
        return 0
    }
    var fps: Int {
        return max(1, min(30, framerate.with { $0 }))
    }
    var mainFps: Int {
        return 1
    }
}


private final class LottieRenderer : RenderContainer {
    var hasTerminalFailure: Bool { return failureCheck.with { $0 }?() ?? false }
    private let failureCheck: Atomic<(() -> Bool)?>
    
    private let animation: LottieAnimation
    private let bridgeValue: Atomic<LottieRendererBridge?>
    private let appliedColors: Atomic<[(String, NSColor)]> = Atomic(value: [])
    private let restoreState: Atomic<(restored: Bool, attempts: Int, retryAt: CFAbsoluteTime)> = Atomic(value: (false, 0, 0))
    private let fileSupplyment: LottieFileSupplyment?
    private let loopHadFallback = Atomic<Bool>(value: false)
    private let animationFps: Int32
    private let animationEndFrame: Int32
    private let animationStartFrame: Int32
    
    init(animation: LottieAnimation, bridge: LottieRendererBridge?, fileSupplyment: LottieFileSupplyment?) {
        self.animation = animation
        self.bridgeValue = Atomic(value: bridge)
        self.failureCheck = Atomic(value: bridge?.terminalFailureCheck)
        self.fileSupplyment = fileSupplyment
        self.animationFps = bridge?.fps() ?? fileSupplyment?.fps ?? 60
        self.animationEndFrame = bridge?.endFrame() ?? fileSupplyment?.endFrame ?? 0
        self.animationStartFrame = bridge?.startFrame() ?? fileSupplyment?.startFrame ?? 0
    }
    private var bridge: LottieRendererBridge? {
        return bridgeValue.with { $0 }
    }
    var fps: Int {
        return max(min(Int(animationFps), self.animation.maximumFps), 24)
    }
    var mainFps: Int {
        return Int(animationFps)
    }
    var endFrame: Int32 {
        return animationEndFrame
    }
    var startFrame: Int32 {
        return animationStartFrame
    }
    
    func setColor(_ color: NSColor, keyPath: String) {
        _ = self.appliedColors.modify { current in
            var current = current
            current.removeAll(where: { $0.0 == keyPath })
            current.append((keyPath, color))
            return current
        }
        self.bridge?.setColor(color, forKeyPath: keyPath)
    }
    
    func cacheFrame(_ current: RenderedFrame) {
        if let fileSupplyment = fileSupplyment, (current as? RenderedLottieFrame)?.fromCache != true, self.bridge != nil {
            fileSupplyment.addFrame(pixels: current.pixels!, frame: current.frame)
        }
    }
    func markFinished() {
        let hadFallback = self.loopHadFallback.swap(false)
        guard lottieShouldMarkCacheFinished(playPolicy: self.animation.playPolicy, loopHadFallback: hadFallback) else {
            return
        }
        if let fileSupplyment = fileSupplyment {
            fileSupplyment.markFinished()
            if !self.restoreState.with({ $0.restored }) {
                _ = self.bridgeValue.swap(nil)
            }
        }
    }
    private func restoreBridge() -> LottieRendererBridge? {
        let now = CFAbsoluteTimeGetCurrent()
        if self.restoreState.with({ now < $0.retryAt }) {
            return nil
        }
        guard let bridge = self.animation.makeBridge() else {
            _ = self.restoreState.modify { state in
                let attempts = state.attempts + 1
                return (state.restored, attempts, now + lottieRetryDelay(attempts: attempts))
            }
            return nil
        }
        _ = self.restoreState.modify { _ in (true, 0, 0) }
        _ = self.bridgeValue.swap(bridge)
        _ = self.failureCheck.swap(bridge.terminalFailureCheck)
        for (keyPath, color) in self.appliedColors.with({ $0 }) {
            bridge.setColor(color, forKeyPath: keyPath)
        }
        return bridge
    }
    func renderWaiting(at frame: Int32, timeout: TimeInterval) -> RenderedFrame? {
        return self.render(at: frame, frames: [], previousFrame: nil, timeout: timeout)
    }

    func render(at frame: Int32, frames: [RenderedFrame], previousFrame: RenderedFrame?) -> RenderedFrame? {
        return self.render(at: frame, frames: frames, previousFrame: previousFrame, timeout: nil)
    }

    private func render(at frame: Int32, frames: [RenderedFrame], previousFrame: RenderedFrame?, timeout: TimeInterval?) -> RenderedFrame? {
        let s:(w: Int, h: Int) = (w: Int(animation.size.width) * animation.backingScale, h: Int(animation.size.height) * animation.backingScale)
        
        var data: [UInt8]?
        var fromCache = false
        var reusable: RenderedLottieFrame?

        if let fileSupplyment = fileSupplyment {
            let previous = frame == startFrame ? nil : frames.last ?? previousFrame
            if let previous = previous as? RenderedLottieFrame, previous.fromCache, previous._image != nil {
                reusable = previous
            }
            switch fileSupplyment.readFrame(frame: Int(frame), previousFrame: reusable.flatMap { Int($0.frame) }) {
            case let .decoded(value):
                data = value
                fromCache = true
                reusable = nil
            case .sameAsPrevious:
                break
            case .none:
                reusable = nil
            }
        }
        if frame >= endFrame {
            return nil
        }
        if let reusable = reusable {
            return RenderedLottieFrame(reusing: reusable, frame: frame)
        }
        if data == nil {
            let bridge = self.bridge ?? (fileSupplyment != nil ? restoreBridge() : nil)
            func renderFrame(s: (w: Int, h: Int), bridge: LottieRendererBridge?, frame: Int32) -> [UInt8]? {
                let bytesPerRow = LoomBitmap.rowBytes(s.w)
                let bufferSize = s.h * bytesPerRow
                guard let bridge, var pixels = LottieFrameBufferPool.shared.take(bufferSize), pixels.count >= bufferSize else {
                    return nil
                }
                for index in pixels.indices {
                    pixels[index] = 0
                }
                let result: Bool
                if let timeout = timeout {
                    result = bridge.renderFrameWaiting(with: frame, into: &pixels, width: Int32(s.w), height: Int32(s.h), bytesPerRow: Int32(bytesPerRow), timeout: timeout)
                } else {
                    result = bridge.renderFrameIfPossible(with: frame, into: &pixels, width: Int32(s.w), height: Int32(s.h), bytesPerRow: Int32(bytesPerRow))
                }
                guard result else {
                    LottieFrameBufferPool.shared.give(pixels, size: bufferSize)
                    return nil
                }
                return pixels
            }

            data = renderFrame(s: s, bridge: bridge, frame: frame)
            if data == nil, let held = (frames.last ?? previousFrame) as? RenderedLottieFrame, held._image != nil {
                _ = self.loopHadFallback.swap(true)
                return RenderedLottieFrame(reusing: held, frame: frame)
            }
        }


        if let data = data {
            return RenderedLottieFrame(key: animation.key, fps: fps, frame: frame, size: animation.size, pixels: data, backingScale: self.animation.backingScale, fromCache: fromCache)
        }

        return nil
    }
    
    deinit {
        var bp:Int = 0
        bp += 1
    }
}

public enum LottieAnimationType {
    case lottie
    case webp
    case webm
}

public final class LottieAnimation : ValueEquatable {
    public func isValueEqual(to rhs: LottieAnimation) -> Bool {
        let lhs = self
        return lhs.key == rhs.key && lhs.playPolicy == rhs.playPolicy && lhs.colors == rhs.colors
    }
    
    public let type: LottieAnimationType
    
    public var liveTime: Int {
        switch cache {
        case .none:
            return 0
        case let .temporaryLZ4(liveTime):
            return liveTime.rawValue
        }
    }
    
    public let compressed: Data
    public let key: LottieAnimationEntryKey
    public let cache: ASCachePurpose
    public let maximumFps: Int
    public let playPolicy: LottiePlayPolicy
    public let colors:[LottieColor]
    public let postbox: Postbox?
    public let runOnQueue: Queue
    private let _onFinish = Atomic<(()->Void)?>(value: nil)
    public var onFinish:(()->Void)? {
        get {
            return _onFinish.with { $0 }
        }
        set {
            _ = _onFinish.swap(newValue)
        }
    }

    private let _triggerOn = Atomic<(LottiePlayerTriggerFrame, ()->Void, ()->Void)?>(value: nil)
    public var triggerOn:(LottiePlayerTriggerFrame, ()->Void, ()->Void)? {
        get {
            return _triggerOn.with { $0 }
        }
        set {
            _ = _triggerOn.swap(newValue)
        }
    }

    
    public init(compressed: Data, key: LottieAnimationEntryKey, type: LottieAnimationType = .lottie, cachePurpose: ASCachePurpose = .temporaryLZ4(.thumb), playPolicy: LottiePlayPolicy = .loop, maximumFps: Int = 60, colors: [LottieColor] = [], postbox: Postbox? = nil, runOnQueue: Queue = lottieStateQueue) {
        self.compressed = compressed
        self.key = key.withUpdatedColors(colors)
        self.cache = cachePurpose
        self.maximumFps = maximumFps
        self.playPolicy = playPolicy
        self.colors = colors
        self.postbox = postbox
        self.runOnQueue = runOnQueue
        self.type = type
    }
    
    public var size: NSSize {
        let size = key.size
        return size
    }
    public var backingScale: Int {
        return key.backingScale
    }
    
    var testContainerFactory: (() -> RenderContainer?)?

    public func withUpdatedBackingScale(_ scale: Int) -> LottieAnimation {
        let animation = LottieAnimation(compressed: self.compressed, key: self.key.withUpdatedBackingScale(scale), type: self.type, cachePurpose: self.cache, playPolicy: self.playPolicy, maximumFps: self.maximumFps, colors: self.colors, postbox: self.postbox, runOnQueue: self.runOnQueue)
        animation.onFinish = self.onFinish
        animation.triggerOn = self.triggerOn
        return animation
    }
    public func withUpdatedPolicy(_ playPolicy: LottiePlayPolicy) -> LottieAnimation {
        let animation = LottieAnimation(compressed: self.compressed, key: self.key, type: self.type, cachePurpose: self.cache, playPolicy: playPolicy, maximumFps: self.maximumFps, colors: colors, postbox: self.postbox, runOnQueue: self.runOnQueue)
        animation.onFinish = self.onFinish
        animation.triggerOn = self.triggerOn
        return animation
    }
    
    var cacheKey: String {
        let fpsSuffix = self.maximumFps == 60 ? "" : "-fps\(self.maximumFps)"
        switch key.key {
        case let .media(id):
            if let id = id {
                if let fitzModifier = key.fitzModifier {
                    return "animation-\(id.namespace)-\(id.id)-\(key.mirror)-fitz\(fitzModifier)\(fpsSuffix)" + self.colors.map { $0.keyPath + $0.color.hexString }.joined(separator: " ")
                } else {
                    return "animation-\(id.namespace)-\(id.id)-\(key.mirror)\(fpsSuffix)" + self.colors.map { $0.keyPath + $0.color.hexString }.joined(separator: " ")
                }
            } else {
                return "\(arc4random())"
            }
        case let .bundle(string):
            return "\(string)-\(key.mirror)\(fpsSuffix)" + self.colors.map { $0.keyPath + $0.color.hexString }.joined(separator: " ")
        }
    }
    
    var bufferSize: Int {
        let s:(w: Int, h: Int) = (w: Int(size.width) * backingScale, h: Int(size.height) * backingScale)
        let bytesPerRow = LoomBitmap.rowBytes(s.w)

        return s.h * bytesPerRow
    }
    
    
    fileprivate func makeBridge() -> LottieRendererBridge? {
        guard !self.compressed.isEmpty else { return nil }
        let color = self.colors.first(where: { $0.keyPath == "" })?.color
        guard let bridge = makeLottieRenderer?(self.compressed, color, self.key.fitzModifier) else { return nil }
        for color in self.colors {
            bridge.setColor(color.color, forKeyPath: color.keyPath)
        }
        return bridge
    }

    public func initialize() -> RenderContainer? {
        if case let .ready(container) = self.initialize(waitingForService: true) {
            return container
        }
        return nil
    }

    fileprivate enum Initialization {
        case ready(RenderContainer?)
        case needsRenderer
    }

    fileprivate func initialize(waitingForService: Bool) -> Initialization {
        if let factory = self.testContainerFactory {
            return .ready(factory())
        }
        switch type {
        case .lottie:
            if !self.compressed.isEmpty {
                let fileSupplyment: LottieFileSupplyment?
                switch self.cache {
                case .temporaryLZ4:
                    fileSupplyment = LottieFileSupplyment(self, bufferSize: bufferSize, queue: Queue())
                case .none:
                    fileSupplyment = nil
                }
                
                if fileSupplyment?.isFinished == true {
                    return .ready(LottieRenderer(animation: self, bridge: nil, fileSupplyment: fileSupplyment))
                }
                if !waitingForService {
                    return .needsRenderer
                }
                if let bridge = self.makeBridge() {
                    fileSupplyment?.initialize(fps: bridge.fps(), startFrame: bridge.startFrame(), endFrame: bridge.endFrame())
                    return .ready(LottieRenderer(animation: self, bridge: bridge, fileSupplyment: fileSupplyment))
                }
            }
        case .webp:
            if !waitingForService { return .needsRenderer }
            let data = self.compressed
            if !data.isEmpty {
                if let decoder = RemoteWebPImageDecoder(data: data, scale: CGFloat(backingScale)) {
                    return .ready(WebPRenderer(animation: self, decoder: decoder))
                }
            }
        case .webm:
            let path = String(data: self.compressed, encoding: .utf8)
            if let path = path {
                let premultiply = (LoomBitmap.bgra & CGImageAlphaInfo.premultipliedFirst.rawValue) == 0
                let fileSupplyment: LottieFileSupplyment?
                switch self.cache {
                case .temporaryLZ4:
                    fileSupplyment = LottieFileSupplyment(self, bufferSize: bufferSize, queue: Queue(), comparesFrames: false)
                case .none:
                    fileSupplyment = nil
                }
                let decoder = SoftwareVideoSource(path: path, hintVP9: true, unpremultiplyAlpha: premultiply, reusePixelBuffers: fileSupplyment == nil)
                return .ready(WebmExportRenderer(animation: self, decoder: decoder, fileSupplyment: fileSupplyment))
            }
        }
        return .ready(nil)
    }
}

public struct LottieRunLoop : Hashable {
    public let fps: Int
    
    public func hash(into hasher: inout Hasher) {
        hasher.combine(fps)
    }
}

private final class ReleasableReference<Value: AnyObject> {
    private let lock = NSLock()
    private var stored: Value?

    init(_ value: Value) {
        self.stored = value
    }

    var value: Value? {
        lock.lock()
        defer { lock.unlock() }
        return stored
    }

    func release() -> Value? {
        lock.lock()
        defer { lock.unlock() }
        let value = stored
        stored = nil
        return value
    }
}

private final class LottieFallbackLayerState {
    var silenced: Bool = false
}

open class LottiePlayerView : View {
    private var context: AnimationPlayerContext?
    private var currentFallback: (layer: SimpleLayer, state: LottieFallbackLayerState)?
    private let _currentState: Atomic<LottiePlayerState> = Atomic(value: .initializing)
    public var currentState: LottiePlayerState {
        return _currentState.with { $0 }
    }
    
    private let stateValue: ValuePromise<LottiePlayerState> = ValuePromise(.initializing, ignoreRepeated: true)
    public var state: Signal<LottiePlayerState, NoError> {
        return stateValue.get()
    }
    public required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
    }
    
    public required override init() {
        super.init()
    }
    
    public var contextAnimation: LottieAnimation? {
        return context?.animation
    }
    
    public override var isFlipped: Bool {
        return true
    }
    
    public override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        update(size: newSize, transition: .immediate)
    }
    
    public func update(size: NSSize, transition: ContainedViewLayoutTransition) {
        for subview in subviews {
            transition.updateFrame(view: subview, frame: size.bounds)
        }
        if let sublayers = layer?.sublayers {
            for sublayer in sublayers {
                transition.updateFrame(layer: sublayer, frame: size.bounds)
            }
        }
    }
    
    public required convenience init?(coder decoder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    public override func viewDidChangeBackingProperties() {
        let scale = Int(backingScaleFactor)
        if let context = context, context.animation.backingScale != scale {
            let animation = context.animation.withUpdatedBackingScale(scale)
            if self.currentState == .finished {
                animation.onFinish = nil
                animation.triggerOn = nil
            }
            self.set(animation, saveContext: true)
        }
    }
    
    public func setColors(_ colors: [LottieColor]) {
        context?.setColors(colors)
    }
    
    public func set(_ animation: LottieAnimation?, reset: Bool = false, saveContext: Bool = false, animated: Bool = false) {
        assert(Thread.isMainThread)
        
        var accept: Bool = true
        switch animation?.playPolicy {
        case let.framesCount(count):
            accept = count != 0
        default:
            break
        }
        
        if let animation = animation, accept {
            if self.contextAnimation != animation || reset {
                let previousFallback = self.currentFallback
                self.currentFallback = nil
                self.stateValue.set(self._currentState.modify { _ in .initializing })
                let fallback = SimpleLayer()
                fallback.frame = CGRect(origin: CGPoint(), size: self.frame.size)
                fallback.contentsGravity = .resize
                self.layer?.addSublayer(fallback)
                if animated {
                    fallback.animateAlpha(from: 0, to: 1, duration: 0.2)
                }
                let layer = ReleasableReference(fallback)
                let fallbackState = LottieFallbackLayerState()
                self.currentFallback = (fallback, fallbackState)

                var cachedContext: AnimationPlayerContext?
                var savedFallback: (layer: SimpleLayer, state: LottieFallbackLayerState)?
                if let context = self.context, saveContext {
                    cachedContext = context
                    savedFallback = previousFallback
                } else {
                    previousFallback?.state.silenced = true
                    cachedContext = nil
                    savedFallback = nil
                }
                let handOff: () -> Void = {
                    if let saved = savedFallback {
                        savedFallback = nil
                        saved.state.silenced = true
                        saved.layer.removeFromSuperlayer()
                    }
                    cachedContext = nil
                }

                self.context = AnimationPlayerContext(animation, displayFrame: { frame, _ in
                    let image = frame.image
                    lottieDispatchMain {
                        layer.value?.contents = image
                        handOff()
                    }
                }, release: {
                    delay(0.032, closure: {
                        handOff()
                        guard let view = layer.release() else {
                            return
                        }
                        if animated {
                            view.animateAlpha(from: 1, to: 0, duration: 0.2, removeOnCompletion: false, completion: { [weak view] _ in
                                view?.removeFromSuperlayer()
                            })
                        } else {
                            view.removeFromSuperlayer()
                        }
                    })
                }, updateState: { [weak self] state in
                    switch state {
                    case .playing, .stoped, .finished, .failed:
                        handOff()
                    default:
                        break
                    }
                    if fallbackState.silenced {
                        return
                    }
                    guard let `self` = self else {
                        return
                    }
                    if let currentFallback = self.currentFallback, currentFallback.state !== fallbackState {
                        return
                    }
                    self.stateValue.set(self._currentState.modify { _ in state } )
                })
            }
        } else {
            self.currentFallback = nil
            self.context = nil
        }
    }
}

