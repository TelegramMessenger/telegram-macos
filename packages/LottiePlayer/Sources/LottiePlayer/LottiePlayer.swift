import Foundation
import ContentDigest
import LottieFrameStorage
import TelegramRust
import LottieRenderXPC
import ColorPalette
import Strings
import SwiftSignalKit
import Postbox
import LoomCore; import LoomUI; import PlatformServices; import Colors; import FoundationUtils
import TelegramCore
import MediaDecodeXPC

public protocol LottieRendererBridge: AnyObject {
    var hasTerminalFailure: Bool { get }
    func renderFrameIfPossible(with index: Int32, pixels: inout [UInt8], width: Int32, height: Int32, bytesPerRow: Int32) -> Bool
    func renderFrameWaiting(with index: Int32, pixels: inout [UInt8], width: Int32, height: Int32, bytesPerRow: Int32, timeout: TimeInterval) -> Bool
    func startFrame() -> Int32
    func endFrame() -> Int32
    func fps() -> Int32
    func setColor(_ color: PlatformColor, forKeyPath keyPath: String)
}

public extension LottieRendererBridge {
    func setColor(_ color: PlatformColor, forKeyPath keyPath: String) {}
}

private let lottieRendererHookLock = NSLock()
private var defaultLottieRenderer: ((Data, PlatformColor?, Int32?) -> LottieRendererBridge?)?
private var customLottieRenderer: ((Data, PlatformColor?, Int32?) -> LottieRendererBridge?)?

func installDefaultLottieRenderer(_ factory: @escaping (Data, PlatformColor?, Int32?) -> LottieRendererBridge?) {
    lottieRendererHookLock.withLock {
        defaultLottieRenderer = factory
        customLottieRenderer = nil
    }
}

public var makeLottieRenderer: ((Data, PlatformColor?, Int32?) -> LottieRendererBridge?)? {
    get { lottieRendererHookLock.withLock { customLottieRenderer ?? defaultLottieRenderer } }
    set { lottieRendererHookLock.withLock { customLottieRenderer = newValue } }
}

public let lottieThreadPool: ThreadPool = ThreadPool(threadCount: 4, threadPriority: 1.0)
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
    var image: LoomPixelImage? { get }
    var frame: Int32 { get }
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

private func frameSpace(_ image: LoomPixelImage) -> LoomColorSpace {
    #if canImport(CoreGraphics)
    return image.colorSpace.flatMap { $0.model == .rgb ? $0 : nil } ?? LoomRasterSpace.sRGB
    #else
    return LoomRasterSpace.sRGB
    #endif
}

private func filterFrameIfNeeded(_ image: LoomPixelImage) -> LoomPixelImage {
    let filter = ContentFilter.current
    guard !filter.isIdentity else { return image }
    var drawing = LoomPictureDrawing(size: image.pixelSize, space: frameSpace(image))
    drawing.draw(image, in: drawing.bounds)
    return drawing.image(adjusting: filter.applyBGRA) ?? image
}

func mirrorFrameRows(_ pixels: inout [UInt8], width: Int, height: Int, bytesPerRow: Int) {
    guard width > 1, frameLayoutFits(pixels.count, width: width, height: height, bytesPerRow: bytesPerRow),
          let stride = UInt32(exactly: bytesPerRow), var result = LottieFrameBufferPool.shared.take(pixels.count) else { return }
    let length = height * bytesPerRow, layout = UInt64(stride) << 32 | UInt64(width)
    guard telegram_pixel_mirror(layout, pixels, length, &result, length) == TELEGRAM_RUST_DONE else { return }
    if length < pixels.count { result.replaceSubrange(length..., with: pixels[length...]) }
    pixels = result
}

func makeDirectFrameImage(source: [UInt8], width: Int, height: Int, bytesPerRow: Int) -> LoomPixelImage? {
    guard frameLayoutFits(source.count, width: width, height: height, bytesPerRow: bytesPerRow) else {
        return nil
    }
    let bufferSize = height * bytesPerRow
    let pool = LottieFrameBufferPool.shared
    if var destination = pool.take(bufferSize), let displayColorSpace = convertPixelsToDisplayColorSpace(source: source, destination: &destination, width: width, height: height, bytesPerRow: bytesPerRow) {
        let image = LoomBitmap.image(destination, width: width, height: height, bytesPerRow: bytesPerRow, space: displayColorSpace).map(filterFrameIfNeeded)
        pool.give(destination, size: bufferSize)
        return image
    }
    return LoomBitmap.image(source, width: width, height: height, bytesPerRow: bytesPerRow, space: deviceColorSpace).map(filterFrameIfNeeded)
}

private func makeContextFrameImage(_ pixels: [UInt8], size: NSSize, backingScale: Int, bufferSize: Int) -> LoomPixelImage? {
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
    return LoomBitmap.image(canvas, width: contextWidth, height: contextHeight, bytesPerRow: contextBytesPerRow, space: deviceColorSpace).map(filterFrameIfNeeded)
}

func makeFrameImage(_ pixels: [UInt8], size: NSSize, backingScale: Int, width: Int, height: Int, bytesPerRow: Int) -> LoomPixelImage? {
    if canMakeDirectFrameImage(size: size, backingScale: backingScale, width: width, height: height) {
        return makeDirectFrameImage(source: pixels, width: width, height: height, bytesPerRow: bytesPerRow)
    }
    return makeContextFrameImage(pixels, size: size, backingScale: backingScale, bufferSize: height * bytesPerRow)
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
            if loops[token.value]?.remove(token) == true {
                loops.removeValue(forKey: token.value)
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
    private let isWaitingForMain = Atomic<Bool>(value: false)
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
        guard !isWaitingForMain.with({ $0 }) else { return }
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
            _ = isWaitingForMain.swap(true)
            DispatchQueue.main.async { [isWaitingForMain] in
                for action in batch.actions {
                    action()
                }
                _ = isWaitingForMain.swap(false)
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


final class RenderedPixelFrame: RenderedFrame, ValueEquatable {
    let frame: Int32
    let size: NSSize
    let backingScale: Int
    let key: LottieAnimationEntryKey
    let fps: Int
    let fromCache: Bool
    let _image: LoomPixelImage?

    init(key: LottieAnimationEntryKey, frame: Int32, fps: Int, size: NSSize, pixels: [UInt8], backingScale: Int, fromCache: Bool = false) {
        self.key = key
        self.frame = frame
        self.size = size
        self.backingScale = backingScale
        self.fps = fps
        self.fromCache = fromCache
        let s: (w: Int, h: Int) = (w: Int(size.width) * backingScale, h: Int(size.height) * backingScale)
        let bytesPerRow = LoomBitmap.rowBytes(s.w)
        let bufferSize = s.h * bytesPerRow
        guard s.w > 0, s.h > 0, bufferSize > 0, pixels.count >= bufferSize else {
            _image = nil
            return
        }
        var framePixels = pixels
        if key.mirror && !fromCache {
            mirrorFrameRows(&framePixels, width: s.w, height: s.h, bytesPerRow: bytesPerRow)
        }
        _image = makeFrameImage(framePixels, size: size, backingScale: backingScale, width: s.w, height: s.h, bytesPerRow: bytesPerRow)
    }

    init(reusing previous: RenderedPixelFrame, frame: Int32) {
        self.key = previous.key
        self.frame = frame
        self.size = previous.size
        self.backingScale = previous.backingScale
        self.fps = previous.fps
        self.fromCache = true
        self._image = previous._image
    }

    var duration: TimeInterval { 1.0 / Double(fps) }
    var image: LoomPixelImage? { _image }
    func isValueEqual(to rhs: RenderedPixelFrame) -> Bool { frame == rhs.frame }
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
    private var initializationAttempts: Int = 0
    deinit {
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
        if Thread.isMainThread, let factory = self.animation.testContainerFactory {
            self.completeInitialization(factory())
            return
        }
        let animation = self.animation
        let runOnQueue = animation.runOnQueue
        lottieInitializationQueue.addOperation { [weak self] in
            if self == nil {
                return
            }
            let container = animation.initialize()
            runOnQueue.async {
                guard let self = self else {
                    return
                }
                self.completeInitialization(container)
            }
        }
    }
    
    private func completeInitialization(_ container: RenderContainer?) {
        if container == nil, !self.animation.compressed.isEmpty, self.initializationAttempts < lottieInitializationAttempts {
            self.initializationAttempts += 1
            self.animation.runOnQueue.after(lottieRetryDelay(attempts: self.initializationAttempts), { [weak self] in
                self?.startInitialization()
            })
            return
        }
        if let container = container {
            self.play(self.layer.modify({ _ in container })!)
        } else {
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
        
        var stateValue:Atomic<RendererState?>? = Atomic(value: initialState)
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
        
        let currentState:(_ state: Atomic<RendererState?>?) -> RendererState? = { state in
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
        
        renderNext = render
        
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
                        starved = false
                        producedFrame = false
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
            if starved {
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
                    runOnQueue.after(retryDelay, { renderNext?() })
                }
            }
        }
        
        let add_frames: () -> Void = {
            if let framesTask = framesTask {
                lottieThreadPool.addTask(framesTask)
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
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.032, execute: {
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

public extension CGFloat {
    var animationScale: Int { Swift.max(1, Int(rounded(.up))) }
}

public struct LottieAnimationEntryKey : Hashable {
    public let size: CGSize
    public let backingScale: Int
    public let key:LottieAnimationKey
    public let fitzModifier: Int32?
    public let colors: [LottieColor]
    public let mirror: Bool
    public init(key: LottieAnimationKey, size: CGSize, backingScale: Int = System.backingScale.animationScale, fitzModifier: Int32? = nil, colors: [LottieColor] = [], mirror: Bool = false) {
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

    private enum Identity: Hashable {
        case loop, loopAt(Int32?, ClosedRange<Int32>), once, onceEnd
        case toEnd, toStart, framesCount(Int32), onceToFrame(Int32), playCount
    }

    private var identity: Identity {
        switch self {
        case .loop: return .loop
        case let .loopAt(start, range): return .loopAt(start, range)
        case .once: return .once
        case .onceEnd: return .onceEnd
        case .toEnd: return .toEnd
        case .toStart: return .toStart
        case let .framesCount(count): return .framesCount(count)
        case let .onceToFrame(frame): return .onceToFrame(frame)
        case .playCount: return .playCount
        }
    }

    public func isValueEqual(to rhs: LottiePlayPolicy) -> Bool {
        identity == rhs.identity
    }

    public func hash(into hasher: inout Hasher) {
        identity.hash(into: &hasher)
    }
}

public struct LottieColor : Equatable {
    public let keyPath: String
    public let color: PlatformColor
    public init(keyPath: String, color: PlatformColor) {
        self.keyPath = keyPath
        self.color = color
    }
    public init(keyPath: String, cgColor: LoomColor) {
        self.keyPath = keyPath
        self.color = PlatformColor(cgColor)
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

func lottieShouldMarkCacheFinished(playPolicy: LottiePlayPolicy) -> Bool {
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
    case end
    case failed
}

public protocol RenderContainer : AnyObject {
    var hasTerminalFailure: Bool { get }
    func renderResult(at frame: Int32, frames: [RenderedFrame], previousFrame: RenderedFrame?) -> RenderFrameResult
    func render(at frame: Int32, frames: [RenderedFrame], previousFrame: RenderedFrame?) -> RenderedFrame?
    func renderWaiting(at frame: Int32, timeout: TimeInterval) -> RenderedFrame?
    func markFinished()
    
    var endFrame: Int32 { get }
    var startFrame: Int32 { get }
    
    var fps: Int { get }
    var mainFps: Int { get }

}

public extension RenderContainer {
    var hasTerminalFailure: Bool { return false }
    func markFinished() {}
    func renderResult(at frame: Int32, frames: [RenderedFrame], previousFrame: RenderedFrame?) -> RenderFrameResult {
        if let frame = render(at: frame, frames: frames, previousFrame: previousFrame) { return .value(frame) }
        return .end
    }

    func renderWaiting(at frame: Int32, timeout: TimeInterval) -> RenderedFrame? {
        return self.render(at: frame, frames: [], previousFrame: nil)
    }
}


private final class LottieRenderer: RenderContainer {
    var hasTerminalFailure: Bool { bridge.hasTerminalFailure }
    private let animation: LottieAnimation
    private let bridge: LottieRendererBridge
    private let mirroredInSource: Bool

    init(animation: LottieAnimation, bridge: LottieRendererBridge, mirroredInSource: Bool) {
        self.animation = animation
        self.bridge = bridge
        self.mirroredInSource = mirroredInSource
    }

    var fps: Int {
        max(min(Int(bridge.fps()), animation.maximumFps), 24)
    }

    var mainFps: Int {
        Int(bridge.fps())
    }

    var endFrame: Int32 {
        bridge.endFrame()
    }

    var startFrame: Int32 {
        bridge.startFrame()
    }


    func markFinished() {
        guard animation.liveTime > 0,
              lottieShouldMarkCacheFinished(playPolicy: animation.playPolicy) else {
            return
        }
        (bridge as? LottieFrameSourceSession)?.park()
    }

    func renderWaiting(at frame: Int32, timeout: TimeInterval) -> RenderedFrame? {
        renderFrame(at: frame, frames: [], previousFrame: nil, timeout: timeout)
    }

    func render(at frame: Int32, frames: [RenderedFrame], previousFrame: RenderedFrame?) -> RenderedFrame? {
        renderFrame(at: frame, frames: frames, previousFrame: previousFrame, timeout: nil)
    }

    private func renderFrame(at frame: Int32, frames: [RenderedFrame], previousFrame: RenderedFrame?, timeout: TimeInterval?) -> RenderedFrame? {
        guard frame >= 0, frame < endFrame else { return nil }
        let width = Int(animation.size.width) * animation.backingScale
        let height = Int(animation.size.height) * animation.backingScale
        let bytesPerRow = LoomBitmap.rowBytes(width)
        let bufferSize = height * bytesPerRow
        guard width > 0, height > 0, bufferSize > 0,
              var pixels = LottieFrameBufferPool.shared.take(bufferSize),
              pixels.count >= bufferSize else {
            return nil
        }
        defer { LottieFrameBufferPool.shared.give(pixels, size: bufferSize) }
        if !mirroredInSource {
            for index in pixels.indices { pixels[index] = 0 }
        }
        let ok: Bool
        if let timeout {
            ok = bridge.renderFrameWaiting(
                with: frame,
                pixels: &pixels,
                width: Int32(width),
                height: Int32(height),
                bytesPerRow: Int32(bytesPerRow),
                timeout: timeout
            )
        } else {
            ok = bridge.renderFrameIfPossible(
                with: frame,
                pixels: &pixels,
                width: Int32(width),
                height: Int32(height),
                bytesPerRow: Int32(bytesPerRow)
            )
        }
        guard ok else {
            if let held = (frames.last ?? previousFrame) as? RenderedPixelFrame, held._image != nil {
                return RenderedPixelFrame(reusing: held, frame: frame)
            }
            return nil
        }
        return RenderedPixelFrame(
            key: animation.key,
            frame: frame,
            fps: fps,
            size: animation.size,
            pixels: pixels,
            backingScale: animation.backingScale,
            fromCache: mirroredInSource
        )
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
    

    fileprivate func frameSourceDescriptor(kind: FrameSourceKind = .lottie, colors: [LottieColor]) -> FrameSourceDescriptor {
        let contentId: String
        switch key.key {
        case let .media(id?):
            contentId = "media/\(id.namespace)/\(id.id)"
        case .media(nil):
            contentId = "sha256/" + SHA256Digest.hexadecimal(SHA256Digest.hash(compressed))
        case let .bundle(name):
            contentId = "bundle/\(name)"
        }
        let base = colors.first(where: { $0.keyPath == "" }).map { frameSourceColor($0.color) }
        let keyPaths = colors
            .filter { !$0.keyPath.isEmpty }
            .map { FrameSourceKeyPathColor(keyPath: $0.keyPath, color: frameSourceColor($0.color)) }
        return FrameSourceDescriptor(
            kind: kind,
            contentId: contentId,
            fitzModifier: key.fitzModifier,
            baseColor: base,
            keyPathColors: keyPaths,
            mirror: key.mirror
        )
    }

    public func initialize() -> RenderContainer? {
        if let factory = self.testContainerFactory { return factory() }
        switch type {
        case .lottie:
            guard !self.compressed.isEmpty else { return nil }
            if lottieRendererHookLock.withLock({ customLottieRenderer }) == nil, let source = FrameSource.shared {
                let desc = frameSourceDescriptor(colors: colors)
                let session = LottieFrameSourceSession(
                    source: source,
                    descriptor: desc,
                    data: compressed,
                    cache: liveTime > 0
                )
                return session.map { LottieRenderer(animation: self, bridge: $0, mirroredInSource: true) }
            }
            let color = self.colors.first(where: { $0.keyPath == "" })?.color
            guard let bridge = makeLottieRenderer?(self.compressed, color, self.key.fitzModifier) else { return nil }
            for item in self.colors { bridge.setColor(item.color, forKeyPath: item.keyPath) }
            return LottieRenderer(animation: self, bridge: bridge, mirroredInSource: false)
        case .webp:
            guard !self.compressed.isEmpty, let source = FrameSource.shared else { return nil }
            let desc = frameSourceDescriptor(kind: .stillImage, colors: colors)
            return LottieFrameSourceSession(source: source, descriptor: desc, data: compressed, cache: liveTime > 0).map {
                LottieRenderer(animation: self, bridge: $0, mirroredInSource: true)
            }
        case .webm:
            guard let path = String(data: self.compressed, encoding: .utf8),
                  let source = FrameSource.shared else { return nil }
            let desc = frameSourceDescriptor(kind: .videoWebm, colors: colors)
            return LottieFrameSourceSession(source: source, descriptor: desc, data: Data(), path: path, cache: liveTime > 0).map {
                WebmFrameSourceRenderer(animation: self, session: $0)
            }
        }
    }
}

public struct LottieRunLoop : Hashable {
    public let fps: Int
}
