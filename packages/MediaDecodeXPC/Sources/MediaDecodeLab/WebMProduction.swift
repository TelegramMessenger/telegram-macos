import Foundation
import AppKit
import CoreMedia
import CoreVideo
import Accelerate
import MediaDecodeXPC
#if canImport(MediaLabBeta)
import MediaLabBeta
import Postbox
import Compression

private func canMakeDirectFrameImage(size: NSSize, backingScale: Int, width: Int, height: Int) -> Bool {
    let scale = CGFloat(backingScale)
    return width > 0 && height > 0 && Int(max(size.width, 1) * scale) == width && Int(max(size.height, 1) * scale) == height
}

private func makeDirectFrameImage(source: UnsafeRawPointer, width: Int, height: Int, bytesPerRow: Int) -> CGImage? {
    let settings = DeviceGraphicsContextSettings.shared
    let bufferSize = height * bytesPerRow
    guard let destination = malloc(bufferSize) else {
        return nil
    }
    let colorSpace: CGColorSpace
    if let displayColorSpace = convertPixelsToDisplayColorSpace(source: source, destination: destination, width: width, height: height, bytesPerRow: bytesPerRow) {
        colorSpace = displayColorSpace
    } else {
        colorSpace = settings.colorSpace
        memcpy(destination, source, bufferSize)
    }
    guard let provider = CGDataProvider(dataInfo: nil, data: destination, size: bufferSize, releaseData: { _, data, _ in
        free(UnsafeMutableRawPointer(mutating: data))
    }) else {
        free(destination)
        return nil
    }
    return CGImage(width: width, height: height, bitsPerComponent: settings.bitsPerComponent, bitsPerPixel: settings.bitsPerPixel, bytesPerRow: bytesPerRow, space: colorSpace, bitmapInfo: settings.opaqueBitmapInfo, provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
}


private final class RenderedWebmFrame : RenderedFrame, Equatable {

    let _image: CGImage?
    let frame: Int32
    let size: NSSize
    let backingScale: Int
    let key: LottieAnimationEntryKey
    private var _data: Data?
    private let fps: Int
    let fromCache: Bool
    init(key: LottieAnimationEntryKey, frame: Int32, fps: Int, size: NSSize, data: Data, backingScale: Int, fromCache: Bool = false) {
        self.key = key
        self.backingScale = backingScale
        self.size = size
        self.frame = frame
        self._data = data
        self.fps = fps
        self.fromCache = fromCache

        let s:(w: Int, h: Int) = (w: Int(size.width) * backingScale, h: Int(size.height) * backingScale)
        let bytesPerRow = DeviceGraphicsContextSettings.shared.bytesPerRow(forWidth: s.w)
        let bufferSize = s.h * bytesPerRow

        _image = data.withUnsafeBytes { pointer in
            let bytes = pointer.baseAddress!.assumingMemoryBound(to: UInt8.self)

            let mutableBytes = UnsafeMutableRawPointer(mutating: bytes)
            var buffer = vImage_Buffer(data: mutableBytes, height: vImagePixelCount(s.h), width: vImagePixelCount(s.w), rowBytes: bytesPerRow)

            if key.mirror && !fromCache {
                vImageHorizontalReflect_ARGB8888(&buffer, &buffer, vImage_Flags(kvImageDoNotTile))
            }
            if canMakeDirectFrameImage(size: size, backingScale: backingScale, width: s.w, height: s.h) {
                return makeDirectFrameImage(source: mutableBytes, width: s.w, height: s.h, bytesPerRow: bytesPerRow)
            }
            return generateImagePixel(size, scale: CGFloat(backingScale), pixelGenerator: { (_, pixelData, bytesPerRow) in
                memcpy(pixelData, mutableBytes, bufferSize)
            })
        }
    }

    var bytesPerRow: Int {
        let s:(w: Int, h: Int) = (w: Int(size.width) * backingScale, h: Int(size.height) * backingScale)
        return DeviceGraphicsContextSettings.shared.bytesPerRow(forWidth: s.w)
    }

    var image: CGImage? {
        return _image
    }
    var duration: TimeInterval {
        return 1.0 / Double(self.fps)
    }
    var bufferSize: Int {
        let s:(w: Int, h: Int) = (w: Int(size.width) * backingScale, h: Int(size.height) * backingScale)
        let bytesPerRow = DeviceGraphicsContextSettings.shared.bytesPerRow(forWidth: s.w)

        return s.h * bytesPerRow
    }
    var data: Data? {
        return _data
    }

    func releaseData() {
        _data = nil
    }
    var mirror: Bool {
        return key.mirror
    }
    static func == (lhs: RenderedWebmFrame, rhs: RenderedWebmFrame) -> Bool {
        return lhs.key == rhs.key
    }

    deinit {

    }
}



private final class RendererState  {
    fileprivate let animation: LottieAnimation
    private(set) var frames: [RenderedFrame]
    private(set) var previousFrame:RenderedFrame?
    private(set) var cachedFrames:[Int32 : RenderedFrame]
    private(set) var currentFrame: Int32
    private(set) var startFrame:Int32
    private(set) var _endFrame: Int32
    private(set) var cancelled: Bool
    private(set) weak var container: RenderContainer?
    private(set) var renderIndex: Int32?
    private(set) var drewFrameThisLoop: Bool = false
    init(cancelled: Bool, animation: LottieAnimation, container: RenderContainer?, frames: [RenderedLottieFrame], cachedFrames: [Int32 : RenderedLottieFrame], currentFrame: Int32, startFrame: Int32, endFrame: Int32) {
        self.animation = animation
        self.cancelled = cancelled
        self.container = container
        self.frames = frames
        self.cachedFrames = cachedFrames
        self.currentFrame = currentFrame
        self.startFrame = startFrame
        self._endFrame = endFrame
    }

    var endFrame: Int32 {
        return container?.endFrame ?? _endFrame
    }

    func withUpdatedFrames(_ frames: [RenderedFrame]) {
        self.frames = frames
    }
    func addFrame(_ frame: RenderedFrame) {
        let prev = frame.frame == 0 ? nil : self.frames.last ?? previousFrame
        self.container?.cacheFrame(prev, frame)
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

    deinit {

    }

    func fail() {
        cancelled = true
        frames.removeAll()
        cachedFrames.removeAll()
        previousFrame = nil
        container = nil
        drewFrameThisLoop = false
    }

    func cancel() -> RendererState {
        self.cancelled = true

        return self
    }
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
    func cacheFrame(_ previous: RenderedFrame?, _ current: RenderedFrame)
    func markFinished()
    func setColor(_ color: NSColor, keyPath: String)

    var endFrame: Int32 { get }
    var startFrame: Int32 { get }

    var fps: Int { get }
    var mainFps: Int { get }

}

public extension RenderContainer {
    var hasTerminalFailure: Bool { return false }
    func renderResult(at frame: Int32, frames: [RenderedFrame], previousFrame: RenderedFrame?) -> RenderFrameResult {
        if let frame = render(at: frame, frames: frames, previousFrame: previousFrame) { return .value(frame) }
        return .end
    }

    func renderWaiting(at frame: Int32, timeout: TimeInterval) -> RenderedFrame? {
        return self.render(at: frame, frames: [], previousFrame: nil)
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
            if let data = fileSupplyment.readFrame(previous: previous?.data, frame: Int(frameIndex)) {
                return RenderedWebmFrame(key: animation.key, frame: frameIndex, fps: self.fps, size: animation.size, data: data, backingScale: animation.backingScale, fromCache: true)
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

        func processFrame(frame: MediaTrackFrame, s: (w: Int, h: Int)) -> Data? {
            let destBytesPerRow = DeviceGraphicsContextSettings.shared.bytesPerRow(forWidth: s.w)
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

            return result ? destData : nil
        }

        if let data = processFrame(frame: frame, s: s) {
            return RenderedWebmFrame(key: animation.key, frame: frameIndex, fps: self.fps, size: animation.size, data: data, backingScale: animation.backingScale)
        } else {
            return nil
        }
    }
    func cacheFrame(_ previous: RenderedFrame?, _ current: RenderedFrame) {
        if let fileSupplyment = fileSupplyment, (current as? RenderedWebmFrame)?.fromCache != true {
            fileSupplyment.addFrame(previous?.data, (current.data!, current.frame))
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

    init(animation: LottieAnimation, path: String, fileSupplyment: LottieFileSupplyment?, ready: ((Bool) -> Void)? = nil) {
        self.animation = animation
        self.fileSupplyment = fileSupplyment
        self.framerate = Atomic(value: Int(fileSupplyment?.fps ?? 30))
        if let storedEndFrame = fileSupplyment?.endFrame, storedEndFrame > 0 {
            self.detectedEndFrame = Atomic(value: storedEndFrame)
        } else {
            self.detectedEndFrame = Atomic(value: nil)
        }
        if fileSupplyment?.isFinished == true {
            ready?(true)
        } else {
            IsolatedVideoSource.open(path: path) { [weak self] source in
                guard let self else { return }
                if let source { _ = self.framerate.swap(source.framerate) }
                _ = self.decoder.swap(source)
                _ = self.initializationFailed.swap(source == nil)
                ready?(source != nil)
            }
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
            if let data = fileSupplyment.readFrame(previous: previous?.data, frame: Int(frameIndex)) {
                return .value(RenderedWebmFrame(key: animation.key, frame: frameIndex, fps: self.fps, size: animation.size, data: data, backingScale: animation.backingScale, fromCache: true))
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
        let bytesPerRow = DeviceGraphicsContextSettings.shared.bytesPerRow(forWidth: s.w)
        let unpremultiply = (DeviceGraphicsContextSettings.shared.opaqueBitmapInfo.rawValue & CGImageAlphaInfo.premultipliedFirst.rawValue) == 0
        guard let data = isolatedWebmPixels(decoded.pixelBuffer, width: s.w, height: s.h, bytesPerRow: bytesPerRow, unpremultiply: unpremultiply) else { return fail() }
        self.index += 1
        return .value(RenderedWebmFrame(key: animation.key, frame: frameIndex, fps: self.fps, size: animation.size, data: data, backingScale: animation.backingScale))
    }
    private func fail() -> RenderFrameResult {
        _ = initializationFailed.swap(true)
        _ = decoder.swap(nil)
        return .failed
    }

    func cacheFrame(_ previous: RenderedFrame?, _ current: RenderedFrame) {
        if let fileSupplyment = fileSupplyment, (current as? RenderedWebmFrame)?.fromCache != true {
            fileSupplyment.addFrame(previous?.data, (current.data!, current.frame))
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
        return min(30, framerate.with { $0 })
    }
    var mainFps: Int {
        return 1
    }
}




private let enableDifference = false

private enum WriteResult {
    case success
    case failed
}
private enum ReadResult {
    case success(Data)
    case cached(Data, ()->Void)
    case failed
}

private var sharedData:Atomic<[LottieAnimationEntryKey:WeakReference<LottieData>]> = Atomic(value: [:])

private struct FrameDst : Codable {
    let offset: Int
    let length: Int
    let finished: Bool
    init(offset: Int, length: Int, finished: Bool) {
        self.offset = offset
        self.length = length
        self.finished = finished
    }
}
private struct DstData : Codable {
    var dest: [Int : FrameDst]
    var fps: Int32
    var startFrame: Int32
    var endFrame: Int32
}


private let version = 72

private func decodeDstData(_ data: Data) -> DstData? {
    guard let root = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any] else {
        return nil
    }
    guard let dest = root["dest"] as? [String: Any], let fps = root["fps"] as? Int, let startFrame = root["startFrame"] as? Int, let endFrame = root["endFrame"] as? Int else {
        return nil
    }
    var result: [Int: FrameDst] = [:]
    result.reserveCapacity(dest.count)
    for (key, value) in dest {
        guard let frame = Int(key), let value = value as? [String: Any], let offset = value["offset"] as? Int, let length = value["length"] as? Int, let finished = value["finished"] as? Bool else {
            return nil
        }
        result[frame] = FrameDst(offset: offset, length: length, finished: finished)
    }
    return DstData(dest: result, fps: Int32(fps), startFrame: Int32(startFrame), endFrame: Int32(endFrame))
}

final class LottieData {
    static let transientScratchBufferSize = 80 * 80 * 4


    fileprivate var map:DstData
    fileprivate let bufferSize: Int

    private let mapPath: String
    private let dataPath: String
    var isFinished: Bool = false {
        didSet {
            assert(queue.isCurrent())
            _ = finishedFlag.swap(isFinished)
            let cpy = map
            for (key, value) in cpy.dest {
                map.dest[key] = .init(offset: value.offset, length: value.length, finished: isFinished)
            }
            self.save()
            if isFinished {
                free(self.encodeScratch)
                self.encodeScratch = nil
                free(self.encodeDestination)
                self.encodeDestination = nil
            }
        }
    }
    fileprivate let finishedFlag: Atomic<Bool> = Atomic(value: false)

    private var readBuffer: UnsafeMutableRawPointer?
    private var readBufferCapacity: Int = 0
    private var decodeScratch: UnsafeMutableRawPointer?
    private var encodeScratch: UnsafeMutableRawPointer?
    private var encodeDestination: UnsafeMutablePointer<UInt8>?

    private var reader: MediaBoxFileReader?
    private var writer: MediaBoxAppendWriter?
    private var isDirty: Bool = false
    private let key: LottieAnimationEntryKey
    fileprivate let queue: Queue

    fileprivate func hasAlreadyFrame(_ frame: Int) -> Bool {
        assert(queue.isCurrent())
        return map.dest[frame] != nil
    }
    fileprivate func readCompressedFrame(frame: Int) -> UnsafeRawBufferPointer? {

        self.writer = nil
        assert(queue.isCurrent())

        if !isFinished {
            return nil
        }

        if let dest = map.dest[frame] {
            let dataReader: MediaBoxFileReader?
            if let reader = self.reader {
                dataReader = reader
            } else {
                dataReader = MediaBoxContent.reader(path: self.dataPath)
                self.reader = dataReader
            }

            guard let dataReader = dataReader else {
                self.map.dest.removeAll()
                self.isDirty = true
                return nil
            }

            if self.readBufferCapacity < max(dest.length, 1) {
                self.readBuffer = realloc(self.readBuffer, max(dest.length, 1))
                self.readBufferCapacity = max(dest.length, 1)
            }
            guard let readBuffer = self.readBuffer else {
                self.readBufferCapacity = 0
                return nil
            }
            let count = dataReader.read(readBuffer, count: dest.length, at: Int64(dest.offset))
            if count == dest.length {
                return UnsafeRawBufferPointer(start: readBuffer, count: dest.length)
            } else {
                self.map.dest.removeValue(forKey: frame)
                self.isDirty = true
                return nil
            }
        }

        return nil
    }

    fileprivate func forgetFrame(_ frame: Int) {
        assert(queue.isCurrent())
        if self.map.dest.removeValue(forKey: frame) != nil {
            self.isDirty = true
        }
    }

    fileprivate var decodeScratchBuffer: UnsafeMutableRawPointer? {
        assert(queue.isCurrent())
        if self.decodeScratch == nil {
            self.decodeScratch = malloc(compression_decode_scratch_buffer_size(COMPRESSION_LZFSE))
        }
        return self.decodeScratch
    }

    fileprivate var encodeScratchBuffer: UnsafeMutableRawPointer? {
        assert(queue.isCurrent())
        if self.encodeScratch == nil {
            self.encodeScratch = malloc(compression_encode_scratch_buffer_size(COMPRESSION_LZFSE))
        }
        return self.encodeScratch
    }

    fileprivate var encodeDestinationBuffer: UnsafeMutablePointer<UInt8> {
        assert(queue.isCurrent())
        if let buffer = self.encodeDestination {
            return buffer
        }
        let buffer = malloc(self.bufferSize)!.assumingMemoryBound(to: UInt8.self)
        self.encodeDestination = buffer
        return buffer
    }

    private func save() {
        queue.sync {
            self.isDirty = false
            let data = try? PropertyListEncoder().encode(self.map)
            if let data = data {
                MediaBoxContent.write(NSKeyedArchiver.archivedData(withRootObject: data), to: self.mapPath)
            }
        }
    }

    deinit {
        if isDirty {
            save()
        }
        free(self.readBuffer)
        free(self.decodeScratch)
        free(self.encodeScratch)
        free(self.encodeDestination)
        _ = sharedData.modify { value in
            var value = value
            if value[self.key]?.value == nil {
                value.removeValue(forKey: self.key)
            }
            return value
        }
    }

    fileprivate func writeFrame(frame: Int, data:Data) -> WriteResult {
        self.reader = nil
        assert(queue.isCurrent())
        if map.dest[frame] == nil {
            let dataWriter: MediaBoxAppendWriter?
            if let writer = self.writer {
                dataWriter = writer
            } else {
                dataWriter = MediaBoxAppendWriter.open(path: self.dataPath)
                self.writer = dataWriter
            }

            guard let dataWriter = dataWriter, let length = dataWriter.append(data) else {
                return .failed
            }
            var frames = self.map.dest
            frames[frame] = FrameDst(offset: Int(length), length: data.count, finished: isFinished)
            self.map = DstData(dest: frames, fps: self.map.fps, startFrame: self.map.startFrame, endFrame: self.map.endFrame)
            self.isDirty = true
        }

        return .success
    }


    static var directoryOverride: String?

    fileprivate static var directory: String {
        let path = directoryOverride ?? defaultDirectory
        try? FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true, attributes: nil)
        return path
    }

    fileprivate static var movedLegacyDirectory = false

    fileprivate static let defaultDirectory: String = {
        let container = ApiEnvironment.containerURL!.path
        let path = container + "/lottie-animations"
        let legacy = container + "/trlottie-animations"
        let fileManager = FileManager.default
        if fileManager.fileExists(atPath: legacy) {
            if !fileManager.fileExists(atPath: path), (try? fileManager.moveItem(atPath: legacy, toPath: path)) != nil {
                movedLegacyDirectory = true
            } else {
                DispatchQueue.global(qos: .utility).async {
                    try? FileManager.default.removeItem(atPath: legacy)
                }
            }
        }
        return path + "/"
    }()


    static func mapPath(_ animation: LottieAnimation, bufferSize: Int) -> String {

        let path = LottieData.directory + animation.cacheKey

        return path + "-v\(version)-lzfse-bs\(bufferSize)-lt\(animation.liveTime)-map"
    }

    static func dataPath(_ animation: LottieAnimation, bufferSize: Int) -> String {
        let path = LottieData.directory + animation.cacheKey

        return path + "-v\(version)-lzfse-bs\(bufferSize)-lt\(animation.liveTime)-data"
    }

    init(_ animation: LottieAnimation, bufferSize: Int, queue: Queue) {
        self.queue = queue
        self.mapPath = LottieData.mapPath(animation, bufferSize: bufferSize)
        self.dataPath = LottieData.dataPath(animation, bufferSize: bufferSize)
        self.key = animation.key


        let deferr:(LottieData)->Void = { data in
            if !FileManager.default.fileExists(atPath: data.mapPath) {
                FileManager.default.createFile(atPath: data.mapPath, contents: nil, attributes: nil)
            }
            if !FileManager.default.fileExists(atPath: data.dataPath) {
                FileManager.default.createFile(atPath: data.dataPath, contents: nil, attributes: nil)
            }
            try? FileManager.default.setAttributes([.modificationDate : Date()], ofItemAtPath: data.mapPath)
            try? FileManager.default.setAttributes([.modificationDate : Date()], ofItemAtPath: data.dataPath)

        }

        guard FileManager.default.isReadableFile(atPath: self.mapPath) else {
            self.map = .init(dest: [:], fps: 0, startFrame: 0, endFrame: 0)
            self.bufferSize = bufferSize
            deferr(self)
            return
        }

        guard let data = MediaBoxContent.read(path: self.mapPath).flatMap({ NSKeyedUnarchiver.unarchiveObject(with: $0) as? Data }) else {
            self.map = .init(dest: [:], fps: 0, startFrame: 0, endFrame: 0)
            self.bufferSize = bufferSize
            deferr(self)
            return
        }
        if let map = decodeDstData(data) {
            self.map = map
            self.bufferSize = bufferSize
            deferr(self)
        } else {
            do {
                self.map = try PropertyListDecoder().decode(DstData.self, from: data)
                self.bufferSize = bufferSize
                deferr(self)
            } catch {
                self.map = .init(dest: [:], fps: 0, startFrame: 0, endFrame: 0)
                self.bufferSize = bufferSize
                deferr(self)
            }
        }

        if !self.map.dest.isEmpty, self.map.dest.filter ({ $0.value.finished }).count == self.map.dest.count {
            self.isFinished = true
            _ = self.finishedFlag.swap(true)
        }
    }

    func initialize(fps: Int32, startFrame: Int32, endFrame: Int32) {
        self.map.fps = fps
        self.map.startFrame = startFrame
        self.map.endFrame = endFrame
        self.isDirty = true
    }

}

private let lzfseQueue = Queue(name: "LZFSE BUFFER Queue", qos: DispatchQoS.default)


enum LottieCachedFrame {
    case decoded(Data)
    case sameAsPrevious
}

final class LottieFileSupplyment {
    fileprivate let bufferSize: Int
    fileprivate let data:LottieData
    fileprivate let queue: Queue
    private var lastCompressed: UnsafeMutableRawPointer?
    private var lastCompressedCapacity: Int = 0
    private var lastCompressedLength: Int = 0
    private var lastCompressedFrame: Int?

    deinit {
        free(self.lastCompressed)
    }

    init(_ animation:LottieAnimation, bufferSize: Int, queue: Queue) {
        let key = animation.key
        let data: LottieData
        if let cached = sharedData.with({ $0[key]?.value }) {
            data = cached
        } else {
            let created = LottieData(animation, bufferSize: bufferSize, queue: queue)
            var registered: LottieData = created
            _ = sharedData.modify { value in
                var value = value
                if let existing = value[key]?.value {
                    registered = existing
                } else {
                    value[key] = WeakReference(value: created)
                }
                return value
            }
            data = registered
        }
        self.data = data
        self.queue = data.queue
        self.bufferSize = bufferSize
        if self.isFinished { _ = MediaLabWebMRuntime.finishedCaches.modify { $0 + 1 } }
    }

    func initialize(fps: Int32, startFrame: Int32, endFrame: Int32) {
        queue.sync {
            self.data.initialize(fps: fps, startFrame: startFrame, endFrame: endFrame)
        }

    }

    var fps: Int32 {
        var fps: Int32 = 0
        queue.sync {
            fps = self.data.map.fps
        }
        return fps
    }
    var endFrame: Int32 {
        var endFrame: Int32 = 0
        queue.sync {
            endFrame = self.data.map.endFrame
        }
        return endFrame
    }
    var startFrame: Int32 {
        var startFrame: Int32 = 0
        queue.sync {
            startFrame = self.data.map.startFrame
        }
        return startFrame
    }

    func markFinished() {
        _ = self.data.finishedFlag.swap(true)
        queue.async {
            if !self.data.isFinished {
                self.data.isFinished = true
            }
        }
    }
    var isFinished: Bool {
        return self.data.finishedFlag.with { $0 }
    }



    func addFrame(_ previous: Data?, _ current: (Data, Int32)) {
        queue.async {

            if !self.data.hasAlreadyFrame(Int(current.1)), current.0.count >= self.bufferSize {
                current.0.withUnsafeBytes { pointer in
                    let address = pointer.baseAddress!.assumingMemoryBound(to: UInt8.self)
                    let ui64Address = pointer.baseAddress!.assumingMemoryBound(to: UInt64.self)
                    let dst: UnsafeMutablePointer<UInt8> = self.data.encodeDestinationBuffer
                    var stored: Data?
                    if let previous = previous, enableDifference {
                        let uint64Bs = self.bufferSize / 8
                        let dstDelta: UnsafeMutablePointer<UInt8> = malloc(self.bufferSize)!.assumingMemoryBound(to: UInt8.self)

                        previous.withUnsafeBytes { pointer in
                            memcpy(dstDelta, pointer.baseAddress!.assumingMemoryBound(to: UInt8.self), self.bufferSize)

                            let ui64Dst = dstDelta.withMemoryRebound(to: UInt64.self, capacity: uint64Bs, { previousBytes in
                                return previousBytes
                            })

                            var i: Int = 0
                            while i < uint64Bs {
                                ui64Dst[i] = ui64Dst[i] ^ ui64Address[i]
                                i &+= 1
                            }

                            let ui8 = ui64Dst.withMemoryRebound(to: UInt8.self, capacity: self.bufferSize, { body in
                                return body
                            })

                            stored = LottieFrameCodec.encode(ui8, frameSize: self.bufferSize, into: dst, scratch: nil)
                            dstDelta.deallocate()
                        }


                    } else {
                        let scratch = self.bufferSize <= LottieData.transientScratchBufferSize ? nil : self.data.encodeScratchBuffer
                        stored = LottieFrameCodec.encode(address, frameSize: self.bufferSize, into: dst, scratch: scratch)
                    }
                    if let stored = stored {
                        let _ = self.data.writeFrame(frame: Int(current.1), data: stored)
                    }
                }
            }
        }
    }


    func readFrame(previous: Data?, frame: Int) -> Data? {
        switch self.readFrame(previous: previous, frame: frame, previousFrame: nil) {
        case let .decoded(data):
            return data
        case .sameAsPrevious, .none:
            return nil
        }
    }

    func readFrame(previous: Data?, frame: Int, previousFrame: Int?) -> LottieCachedFrame? {
        if !self.data.finishedFlag.with({ $0 }) {
            return nil
        }
        var rendered: LottieCachedFrame? = nil
        queue.sync {

            if self.data.isFinished {
                if let compressed = self.data.readCompressedFrame(frame: frame) {
                    let isSameAsPrevious = previousFrame != nil && previousFrame == self.lastCompressedFrame && compressed.count == self.lastCompressedLength && (compressed.count == 0 || memcmp(compressed.baseAddress!, self.lastCompressed!, compressed.count) == 0)
                    if self.lastCompressedCapacity < max(compressed.count, 1) {
                        self.lastCompressed = realloc(self.lastCompressed, max(compressed.count, 1))
                        self.lastCompressedCapacity = max(compressed.count, 1)
                    }
                    if let lastCompressed = self.lastCompressed, let baseAddress = compressed.baseAddress, compressed.count > 0 {
                        memcpy(lastCompressed, baseAddress, compressed.count)
                    }
                    self.lastCompressedLength = compressed.count
                    self.lastCompressedFrame = frame
                    if isSameAsPrevious {
                        rendered = .sameAsPrevious
                        return
                    }
                    let address = malloc(bufferSize)!.assumingMemoryBound(to: UInt8.self)
                    guard LottieFrameCodec.decode(compressed, frameSize: bufferSize, into: address, scratch: self.data.decodeScratchBuffer) else {
                        free(address)
                        self.lastCompressedFrame = nil
                        self.data.forgetFrame(frame)
                        return
                    }
                    do {
                        if let previous = previous, enableDifference {
                            previous.withUnsafeBytes { pointer in
                                let previousBytes = pointer.baseAddress!.assumingMemoryBound(to: UInt64.self)
                                let uint64Bs = self.bufferSize / 8
                                address.withMemoryRebound(to: UInt64.self, capacity: uint64Bs, { address in
                                    var i = 0
                                    while i < uint64Bs {
                                        address[i] = previousBytes[i] ^ address[i]
                                        i &+= 1
                                    }
                                })
                            }
                        }
                    }
                    rendered = .decoded(Data(bytesNoCopy: address, count: bufferSize, deallocator: .free))
                } else {
                    self.lastCompressedFrame = nil
                }
            }
        }
        return rendered
    }


}




import Foundation
import Compression

enum LottieFrameCodec {
    static func encode(_ frame: UnsafePointer<UInt8>, frameSize: Int, into destination: UnsafeMutablePointer<UInt8>, scratch: UnsafeMutableRawPointer?) -> Data? {
        guard frameSize > 1 else {
            return nil
        }
        let length = compression_encode_buffer(destination, frameSize - 1, frame, frameSize, scratch, COMPRESSION_LZFSE)
        if length > 0, length < frameSize {
            return Data(bytes: destination, count: length)
        }
        return Data(bytes: frame, count: frameSize)
    }

    static func decode(_ stored: UnsafeRawBufferPointer, frameSize: Int, into destination: UnsafeMutablePointer<UInt8>, scratch: UnsafeMutableRawPointer?) -> Bool {
        guard frameSize > 1, let base = stored.baseAddress, stored.count > 0, stored.count <= frameSize else {
            return false
        }
        if stored.count == frameSize {
            memcpy(destination, base, frameSize)
            return true
        }
        let decoded = compression_decode_buffer(destination, frameSize, base.assumingMemoryBound(to: UInt8.self), stored.count, scratch, COMPRESSION_LZFSE)
        return decoded == frameSize
    }
}

private let lottieInitializationQueue: OperationQueue = {
    let queue = OperationQueue()
    queue.name = "lottieInitializationQueue"
    queue.maxConcurrentOperationCount = 3
    queue.qualityOfService = .default
    return queue
}()





final class IsolatedVideoSource {
    let info: MediaDecodeInfo
    let framerate: Int
    private let stream: MediaDecodeStream
    private let buffer: MediaDecodePrefetch<MediaDecodeVideoFrame>

    private init(stream: MediaDecodeStream, first: MediaDecodeVideoFrame) {
        self.stream = stream
        self.info = stream.info
        self.framerate = Int(stream.info.frameRate)
        var initial: MediaDecodeVideoFrame? = first
        self.buffer = MediaDecodePrefetch(capacity: 1, read: { completion in
            if let first = initial {
                initial = nil
                completion(.success(first))
            } else {
                stream.read { result in
                    switch result {
                    case let .success(.video(frame)): completion(.success(frame))
                    case .success(nil): completion(.success(nil))
                    case .success(.audio): completion(.failure(.invalidReply))
                    case let .failure(error): completion(.failure(error))
                    }
                }
            }
        }, seek: { time, completion in stream.seek(to: time, completion: completion) })
        self.buffer.start()
    }

    deinit {
        buffer.close()
        stream.close()
    }

    static func open(path: String, hardware: Bool = false, completion: @escaping (IsolatedVideoSource?) -> Void) {
        let deadline = DispatchTime.now() + 10
        func attempt() {
            openIsolatedMedia(path: path, audio: false, hardware: hardware, prefetchVideo: false) { result in
                if case .failure(.busy) = result, DispatchTime.now() < deadline {
                    DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + 0.01) { attempt() }
                    return
                }
                guard case let .success(stream) = result else { completion(nil); return }
                stream.read { result in
                    guard case let .success(.video(first)) = result else { stream.close(); completion(nil); return }
                    completion(IsolatedVideoSource(stream: stream, first: first))
                }
            }
        }
        attempt()
    }

    func takeFrame() -> MediaDecodePrefetched<MediaDecodeVideoFrame> {
        let value = buffer.take()
        if case .end = value { buffer.seek(to: .zero) }
        return value
    }

    func readFrame(maxPts: CMTime?) -> (MediaTrackFrame?, CGFloat, CGFloat, Bool, Bool) {
        switch takeFrame() {
        case let .value(frame):
            let offset = maxPts.flatMap { CMTimeCompare(frame.pts, $0) < 0 ? $0 : nil } ?? .zero
            return (isolatedMediaTrackFrame(frame, offset: offset), CGFloat(info.rotationRadians), CGFloat(info.sampleAspectRatio), false, false)
        case .end:
            return (nil, CGFloat(info.rotationRadians), CGFloat(info.sampleAspectRatio), true, false)
        case .failed:
            return (nil, CGFloat(info.rotationRadians), CGFloat(info.sampleAspectRatio), false, true)
        case .waiting:
            return (nil, CGFloat(info.rotationRadians), CGFloat(info.sampleAspectRatio), false, false)
        }
    }
}

func isolatedMediaTrackFrame(_ frame: MediaDecodeVideoFrame, offset: CMTime = .zero) -> MediaTrackFrame? {
    var format: CMVideoFormatDescription?
    guard CMVideoFormatDescriptionCreateForImageBuffer(allocator: kCFAllocatorDefault, imageBuffer: frame.pixelBuffer, formatDescriptionOut: &format) == noErr, let format else { return nil }
    var timing = CMSampleTimingInfo(duration: frame.duration, presentationTimeStamp: CMTimeAdd(frame.pts, offset), decodeTimeStamp: .invalid)
    var sample: CMSampleBuffer?
    guard CMSampleBufferCreateReadyWithImageBuffer(allocator: kCFAllocatorDefault, imageBuffer: frame.pixelBuffer, formatDescription: format, sampleTiming: &timing, sampleBufferOut: &sample) == noErr, let sample else { return nil }
    return MediaTrackFrame(type: .video, sampleBuffer: sample, resetDecoder: false, decoded: true)
}

func isolatedWebmPixels(_ buffer: CVPixelBuffer, width: Int, height: Int, bytesPerRow: Int, unpremultiply: Bool) -> Data? {
    MediaDecodePixels.webm(buffer, width: width, height: height, bytesPerRow: bytesPerRow, unpremultiply: unpremultiply)
}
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
    func startInitialization() {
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
                case .temporaryLZ4: supplyment = LottieFileSupplyment(animation, bufferSize: animation.bufferSize, queue: Queue())
                case .none: supplyment = nil
                }
                let initialized = DispatchGroup()
                initialized.enter()
                let holder = Atomic<WebmRenderer?>(value: nil)
                let container = WebmRenderer(animation: animation, path: path, fileSupplyment: supplyment) { [weak self] accepted in
                    initialized.notify(queue: runOnQueue.queue) {
                        guard let self else { return }
                        self.isInitializing = false
                        self.completeInitialization(accepted ? holder.with { $0 } : nil)
                        _ = holder.swap(nil)
                    }
                }
                _ = holder.swap(container)
                initialized.leave()
            }
            return
        }
 }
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
                let renderStarted = mediaLabNow()
                let frame: RenderFrameResult = terminalFailure ? .end : (input.container?.renderResult(at: input.frame, frames: input.frames, previousFrame: input.previousFrame) ?? .end)

                if input.frame > input.state.startFrame, case .value = frame { renderSteps.append(mediaLabNow() - renderStarted) }
                var currentFrame = input.frame
                if mainFps >= fps {
                    if currentFrame % Int32(round(Float(mainFps) / Float(fps))) != 0 {
                        currentFrame += 1
                    }
                }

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
                        starved = false
                        producedFrame = false
                        return false
                    }
                    if case .waiting = frame {
                        waitingForFrame = true
                        return false
                    }
                    if case let .value(frame) = frame {
                        producedFrame = true
                        wrappedWithoutFrame = false
                        value.updateCurrentFrame(currentFrame + 1)
                        value.addFrame(frame)
                        return true
                    } else if value.startFrame != currentFrame, !wrappedWithoutFrame,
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
                if input.state.currentFrame == input.state.startFrame, wrappedWithoutFrame { ended = true; break }
                if !proceed {
                    break
                }
            }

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

#else
func mediaLabWebMPlayback(client: MediaDecodeClient?, path: String, videoCount: Int, emoji: Bool) -> [String: Any] { ["scheduled": false, "error": "Pinned beta renderer missing"] }
#endif
