import LoomUI
import LoomCore
import InputDataUI
import Foundation
import TgVoipWebrtc
import SwiftSignalKit
import MetalEngine
import Metal
import TelegramVoip
import YuvConversion

private func copyI420BufferToNV12Buffer(buffer: OngoingGroupCallContext.VideoFrameData.I420Buffer, layout: CallVideoFrame.I420Layout, pixelBuffer: CVPixelBuffer) -> Bool {
    guard CVPixelBufferGetPixelFormatType(pixelBuffer) == kCVPixelFormatType_420YpCbCr8BiPlanarFullRange,
          CVPixelBufferGetPlaneCount(pixelBuffer) == 2,
          CVPixelBufferGetWidthOfPlane(pixelBuffer, 0) == buffer.width,
          CVPixelBufferGetHeightOfPlane(pixelBuffer, 0) == buffer.height,
          CVPixelBufferGetWidthOfPlane(pixelBuffer, 1) >= layout.chroma.width,
          CVPixelBufferGetHeightOfPlane(pixelBuffer, 1) >= layout.chroma.height,
          CVPixelBufferLockBaseAddress(pixelBuffer, []) == kCVReturnSuccess else { return false }
    defer { CVPixelBufferUnlockBaseAddress(pixelBuffer, []) }

    let dstStrideY = CVPixelBufferGetBytesPerRowOfPlane(pixelBuffer, 0)
    let dstStrideUV = CVPixelBufferGetBytesPerRowOfPlane(pixelBuffer, 1)
    guard layout.acceptsNV12(strideY: dstStrideY, strideUV: dstStrideUV),
          let dstY = CVPixelBufferGetBaseAddressOfPlane(pixelBuffer, 0),
          let dstUV = CVPixelBufferGetBaseAddressOfPlane(pixelBuffer, 1) else { return false }

    buffer.y.withUnsafeBytes { srcYBuffer in
        guard let srcY = srcYBuffer.baseAddress else { return }
        buffer.u.withUnsafeBytes { srcUBuffer in
            guard let srcU = srcUBuffer.baseAddress else { return }
            buffer.v.withUnsafeBytes { srcVBuffer in
                guard let srcV = srcVBuffer.baseAddress else { return }
                LibYUVConverter.i420ToNV12(withSrcY: srcY.assumingMemoryBound(to: UInt8.self), srcStrideY: Int32(buffer.strideY), srcU: srcU.assumingMemoryBound(to: UInt8.self), srcStrideU: Int32(buffer.strideU), srcV: srcV.assumingMemoryBound(to: UInt8.self), srcStrideV: Int32(buffer.strideV), dstY: dstY.assumingMemoryBound(to: UInt8.self), dstStrideY: Int32(dstStrideY), dstUV: dstUV.assumingMemoryBound(to: UInt8.self), dstStrideUV: Int32(dstStrideUV), width: Int32(buffer.width), height: Int32(buffer.height))
            }
        }
    }

    return true
}

extension CallVideoFrame {
    init?(pixelLayout: PixelLayout, orientation: OngoingCallVideoOrientation, deviceRelativeOrientation: OngoingCallVideoOrientation?, mirrorHorizontally: Bool, mirrorVertically: Bool) {
        func turns(_ value: OngoingCallVideoOrientation) -> Int {
            switch value {
            case .rotation0: return 0
            case .rotation90: return 1
            case .rotation180: return 2
            case .rotation270: return 3
            }
        }
        self.init(pixelLayout: pixelLayout, turns: turns(orientation), deviceTurns: deviceRelativeOrientation.map(turns),
                  horizontal: mirrorHorizontally, vertical: mirrorVertically)
    }
}

private func biPlanarLayout(_ pixelBuffer: CVPixelBuffer) -> CallVideoFrame.PixelLayout? {
    guard CVPixelBufferGetPlaneCount(pixelBuffer) == 2 else { return nil }
    return .biPlanar(
        y: .init(width: CVPixelBufferGetWidthOfPlane(pixelBuffer, 0), height: CVPixelBufferGetHeightOfPlane(pixelBuffer, 0)),
        uv: .init(width: CVPixelBufferGetWidthOfPlane(pixelBuffer, 1), height: CVPixelBufferGetHeightOfPlane(pixelBuffer, 1))
    )
}

public final class VideoSourceOutput: CallVideoOutput<MTLTexture, CVMetalTexture> {
    public final class NativeDataBuffer: DataBuffer {
        private let pixelBufferValue: CVPixelBuffer

        public init(pixelBuffer: CVPixelBuffer) { self.pixelBufferValue = pixelBuffer }
    }

    private let textureCache: CVMetalTextureCache?

    public init(frame: CallVideoFrame, textureLayout: TextureLayout, dataBuffer: DataBuffer, textureReferences: [CVMetalTexture] = [], textureCache: CVMetalTextureCache? = nil) {
        self.textureCache = textureCache
        super.init(frame: frame, textureLayout: textureLayout, dataBuffer: dataBuffer, textureReferences: textureReferences)
    }
}

public protocol VideoSource: AnyObject {
    typealias Output = VideoSourceOutput
    var currentOutput: Output? { get }
    func addOnUpdated(_ f: @escaping () -> Void) -> Disposable
}

private func makeTextures(frame: CallVideoFrame, pixelBuffer: CVPixelBuffer, colorFormat: MTLPixelFormat, textureCache: CVMetalTextureCache) -> (layout: VideoSourceOutput.TextureLayout, references: [CVMetalTexture])? {
    VideoSourceOutput.textures(for: frame) { plane, channel, index in
        let format: MTLPixelFormat
        switch channel {
        case .color: format = colorFormat
        case .luma: format = .r8Unorm
        case .chroma: format = .rg8Unorm
        }
        var reference: CVMetalTexture?
        let status = CVMetalTextureCacheCreateTextureFromImage(nil, textureCache, pixelBuffer, nil, format, plane.width, plane.height, index, &reference)
        guard status == kCVReturnSuccess, let reference, let texture = CVMetalTextureGetTexture(reference) else { return nil }
        return (reference, texture)
    }
}

private final class PixelBufferPool {
    let width: Int
    let height: Int
    let pool: CVPixelBufferPool
    
    init?(width: Int, height: Int) {
        self.width = width
        self.height = height
        
        let bufferOptions = [kCVPixelBufferPoolMinimumBufferCountKey as String: 4 as NSNumber]
        let pixelBufferOptions: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarFullRange as NSNumber,
            kCVPixelBufferWidthKey as String: width as NSNumber,
            kCVPixelBufferHeightKey as String: height as NSNumber,
            kCVPixelBufferIOSurfacePropertiesKey as String: [:] as NSDictionary
        ]
        
        var pool: CVPixelBufferPool?
        CVPixelBufferPoolCreate(nil, bufferOptions as CFDictionary, pixelBufferOptions as CFDictionary, &pool)
        guard let pool else { return nil }
        self.pool = pool
    }
}

final class CallVideoPixelPool {
    private var pool: PixelBufferPool?
    
    private enum Conversion {
        case converted(CVPixelBuffer)
        case software
        case drop
    }

    private func copy(of buffer: OngoingGroupCallContext.VideoFrameData.I420Buffer, layout: CallVideoFrame.I420Layout) -> Conversion {
        if self.pool?.width != buffer.width || self.pool?.height != buffer.height {
            self.pool = PixelBufferPool(width: buffer.width, height: buffer.height)
        }
        guard let pool = self.pool else { return .software }
        let auxAttributes: [String: Any] = [kCVPixelBufferPoolAllocationThresholdKey as String: 5 as NSNumber]
        var pixelBuffer: CVPixelBuffer?
        let result = CVPixelBufferPoolCreatePixelBufferWithAuxAttributes(kCFAllocatorDefault, pool.pool, auxAttributes as CFDictionary, &pixelBuffer)
        guard result == kCVReturnSuccess, let pixelBuffer else { return .drop }
        guard copyI420BufferToNV12Buffer(buffer: buffer, layout: layout, pixelBuffer: pixelBuffer) else { return .software }
        return .converted(pixelBuffer)
    }

    func pixels(of data: OngoingGroupCallContext.VideoFrameData, copies: Bool = true) -> CallVideoPixels? {
        let buffer: CVPixelBuffer?
        let layout: CallVideoFrame.PixelLayout
        var colorFormat = MTLPixelFormat.bgra8Unorm
        switch data.buffer {
        case let .argb(native), let .bgra(native):
            buffer = native.pixelBuffer
            layout = .bgra(.init(width: CVPixelBufferGetWidth(native.pixelBuffer), height: CVPixelBufferGetHeight(native.pixelBuffer)))
            if case .argb = data.buffer { colorFormat = .rgba8Unorm }
        case let .native(native):
            guard let planes = biPlanarLayout(native.pixelBuffer) else { return nil }
            (buffer, layout) = (native.pixelBuffer, planes)
        case let .i420(source):
            guard let planes = CallVideoFrame.I420Layout(width: source.width, height: source.height),
                  planes.acceptsI420(y: (source.y.count, source.strideY), u: (source.u.count, source.strideU), v: (source.v.count, source.strideV)) else { return nil }
            switch copies ? copy(of: source, layout: planes) : .software {
            case let .converted(copy):
                guard let planes = biPlanarLayout(copy) else { return nil }
                (buffer, layout) = (copy, planes)
            case .software: (buffer, layout) = (nil, .biPlanar(y: planes.luma, uv: planes.chroma))
            case .drop: return nil
            }
        default: return nil
        }
        return CallVideoFrame(pixelLayout: layout, orientation: data.orientation, deviceRelativeOrientation: data.deviceRelativeOrientation,
                              mirrorHorizontally: data.mirrorHorizontally, mirrorVertically: data.mirrorVertically)
            .map { CallVideoPixels(frame: $0, buffer: buffer, colorFormat: colorFormat, source: data) }
    }

    func clear() { pool = nil }
}

struct CallVideoPixels {
    let frame: CallVideoFrame
    let buffer: CVPixelBuffer?
    let colorFormat: MTLPixelFormat
    let source: OngoingGroupCallContext.VideoFrameData

    var software: CallVideoFrame.Pixels? {
        guard case let .i420(buffer) = source.buffer else { return nil }
        return .i420(y: Array(buffer.y), strideY: buffer.strideY, u: Array(buffer.u), strideU: buffer.strideU, v: Array(buffer.v), strideV: buffer.strideV)
    }
}

private final class AdaptedCallVideoSource: VideoSource {
    private let queue: Queue
    private var onUpdatedListeners = Bag<() -> Void>()
    private(set) var currentOutput: Output?
    
    private var textureCache: CVMetalTextureCache?
    private var pixelBufferPoolState: QueueLocalObject<CallVideoPixelPool>
    
    private var videoFrameDisposable: Disposable?
    private let listenerCount = Atomic<Int>(value: 0)
    
    init(videoStreamSignal: Signal<OngoingGroupCallContext.VideoFrameData, NoError>) {
        let queue = Queue(name: "AdaptedCallVideoSource")
        self.queue = queue
        let pixelBufferPoolState = QueueLocalObject(queue: queue, generate: { CallVideoPixelPool() })
        self.pixelBufferPoolState = pixelBufferPoolState
        
        CVMetalTextureCacheCreate(nil, nil, MetalEngine.shared.device, nil, &self.textureCache)
        
        self.videoFrameDisposable = (CallVideoTuning.isOptimized ? videoStreamSignal : videoStreamSignal |> deliverOnMainQueue).start(next: { [weak self] videoFrameData in
            guard let self else { return }
            let textureCache = self.textureCache
            if CallVideoTuning.isOptimized && self.listenerCount.with({ $0 }) == 0 { return }
            
            queue.async { [weak self] in
                if CallVideoTuning.isOptimized, let self, self.listenerCount.with({ $0 }) == 0 { return }
                guard let pixels = pixelBufferPoolState.unsafeGet()?.pixels(of: videoFrameData, copies: textureCache != nil),
                      let result = VideoSourceOutput.presentation(for: pixels.frame, hardware: {
                    guard let textureCache, let buffer = pixels.buffer else { return nil }
                    return makeTextures(frame: pixels.frame, pixelBuffer: buffer, colorFormat: pixels.colorFormat, textureCache: textureCache)
                }, pixels: { pixels.software }) else { return }
                let output: VideoSourceOutput
                if case .software = result.layout {
                    output = VideoSourceOutput(frame: pixels.frame, textureLayout: result.layout, dataBuffer: VideoSourceOutput.DataBuffer())
                } else {
                    guard let pixelBuffer = pixels.buffer else { return }
                    output = VideoSourceOutput(frame: pixels.frame, textureLayout: result.layout, dataBuffer: VideoSourceOutput.NativeDataBuffer(pixelBuffer: pixelBuffer), textureReferences: result.references, textureCache: textureCache)
                }
                
                DispatchQueue.main.async {
                    guard let self else { return }
                    if CallVideoTuning.isOptimized && self.onUpdatedListeners.isEmpty { return }
                    self.currentOutput = output
                    for onUpdated in self.onUpdatedListeners.copyItems() {
                        onUpdated()
                    }
                }
            }
        })
    }
    
    func addOnUpdated(_ f: @escaping () -> Void) -> Disposable {
        let index = self.onUpdatedListeners.add(f)
        let _ = self.listenerCount.modify { $0 + 1 }
        
        return ActionDisposable { [weak self] in
            DispatchQueue.main.async {
                guard let self else { return }
                self.onUpdatedListeners.remove(index)
                let count = self.listenerCount.modify { max(0, $0 - 1) }
                if count == 0 && CallVideoTuning.isOptimized {
                    self.releaseOutputs()
                }
            }
        }
    }
    
    private func releaseOutputs() {
        self.currentOutput = nil
        let pixelBufferPoolState = self.pixelBufferPoolState
        let textureCache = self.textureCache
        self.queue.async {
            pixelBufferPoolState.unsafeGet()?.clear()
            if let textureCache {
                CVMetalTextureCacheFlush(textureCache, 0)
            }
        }
    }
    
    deinit {
        self.videoFrameDisposable?.dispose()
    }
}

public func MetalVideoMakeSource(videoStreamSignal: Signal<OngoingGroupCallContext.VideoFrameData, NoError>) -> VideoSource {
    return AdaptedCallVideoSource(videoStreamSignal: videoStreamSignal)
}

private let callVideoDocument: Document = {
    guard let document = try? LoomScreenSource.bundled(id: "call.video", bundle: .module).bundledDocument() else {
        preconditionFailure("Missing call video document")
    }
    return document
}()

public func MetalVideoMakeView(_ video: MetalCallVideo) -> LoomView {
    let view = LoomView(document: callVideoDocument, frame: NSMakeRect(0, 0, 300, 300), layers: { _ in video }, trust: .app, rendersInitially: false)
    view.passesThroughNonInteractive = true
    return view
}

public func MetalVideoMakeVideo(videoSource: VideoSource) -> MetalCallVideo {
    let video = MetalCallVideo()
    video.video = videoSource
    return video
}
