import Foundation
import LoomCore
import PlatformMac
import TgVoipWebrtc
import MetalEngine
import Metal
import CallParts
import YuvConversion

private func copyI420BufferToNV12Buffer(buffer: CallPicture.Planes, layout: CallVideoFrame.I420Layout, pixelBuffer: CVPixelBuffer) -> Bool {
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

private func biPlanarLayout(_ pixelBuffer: CVPixelBuffer) -> CallVideoFrame.PixelLayout? {
    guard CVPixelBufferGetPlaneCount(pixelBuffer) == 2 else { return nil }
    return .biPlanar(
        y: .init(width: CVPixelBufferGetWidthOfPlane(pixelBuffer, 0), height: CVPixelBufferGetHeightOfPlane(pixelBuffer, 0)),
        uv: .init(width: CVPixelBufferGetWidthOfPlane(pixelBuffer, 1), height: CVPixelBufferGetHeightOfPlane(pixelBuffer, 1))
    )
}

public final class VideoSourceOutput: CallVideoOutput<MTLTexture, CVMetalTexture> {
    public final class NativeDataBuffer: DataBuffer {
        private let pixelBuffer: AnyObject

        public init(pixelBuffer: AnyObject) { self.pixelBuffer = pixelBuffer }
    }

    private let textureCache: CVMetalTextureCache?

    public init(frame: CallVideoFrame, textureLayout: TextureLayout, dataBuffer: DataBuffer, textureReferences: [CVMetalTexture] = [], textureCache: CVMetalTextureCache? = nil) {
        self.textureCache = textureCache
        super.init(frame: frame, textureLayout: textureLayout, dataBuffer: dataBuffer, textureReferences: textureReferences)
    }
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

    private func copy(of buffer: CallPicture.Planes, layout: CallVideoFrame.I420Layout) -> Conversion {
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

    func pixels(of picture: CallPicture, copies: Bool = true) -> CallVideoPixels? {
        let buffer: CVPixelBuffer?
        let layout: CallVideoFrame.PixelLayout
        var colorFormat = MTLPixelFormat.bgra8Unorm
        switch picture.pixels {
        case let .native(handle):
            let native = handle as! CVPixelBuffer
            let format = CVPixelBufferGetPixelFormatType(native)
            if format == kCVPixelFormatType_32ARGB { colorFormat = .rgba8Unorm }
            let isColor = format == kCVPixelFormatType_32ARGB || format == kCVPixelFormatType_32BGRA
            guard let planes = isColor ? .bgra(.init(width: CVPixelBufferGetWidth(native), height: CVPixelBufferGetHeight(native))) : biPlanarLayout(native) else { return nil }
            (buffer, layout) = (native, planes)
        case let .planes(source):
            guard let planes = CallVideoFrame.I420Layout(width: source.width, height: source.height),
                  planes.acceptsI420(y: (source.y.count, source.strideY), u: (source.u.count, source.strideU), v: (source.v.count, source.strideV)) else { return nil }
            switch copies ? copy(of: source, layout: planes) : .software {
            case let .converted(copy):
                guard let planes = biPlanarLayout(copy) else { return nil }
                (buffer, layout) = (copy, planes)
            case .software: (buffer, layout) = (nil, .biPlanar(y: planes.luma, uv: planes.chroma))
            case .drop: return nil
            }
        }
        return CallVideoFrame(pixelLayout: layout, turns: picture.turns, deviceTurns: picture.deviceTurns,
                              horizontal: picture.isMirroredHorizontally, vertical: picture.isMirroredVertically)
            .map { CallVideoPixels(frame: $0, buffer: buffer, colorFormat: colorFormat, source: picture) }
    }

    func clear() { pool = nil }
}

struct CallVideoPixels {
    let frame: CallVideoFrame
    let buffer: CVPixelBuffer?
    let colorFormat: MTLPixelFormat
    let source: CallPicture

    var software: CallVideoFrame.Pixels? {
        guard case let .planes(buffer) = source.pixels else { return nil }
        return .init(y: Array(buffer.y), strideY: buffer.strideY, u: Array(buffer.u), strideU: buffer.strideU, v: Array(buffer.v), strideV: buffer.strideV)
    }
}

final class CallVideoOutputMaker {
    private let pool = CallVideoPixelPool()
    private var textureCache: CVMetalTextureCache?

    init() { CVMetalTextureCacheCreate(nil, nil, MetalEngine.shared.device, nil, &textureCache) }

    func output(of picture: CallPicture) -> VideoSourceOutput? {
        guard let pixels = pool.pixels(of: picture, copies: textureCache != nil),
              let result = VideoSourceOutput.presentation(for: pixels.frame, hardware: {
                  guard let textureCache, let buffer = pixels.buffer else { return nil }
                  return makeTextures(frame: pixels.frame, pixelBuffer: buffer, colorFormat: pixels.colorFormat, textureCache: textureCache)
              }, pixels: { pixels.software }) else { return nil }
        if case .software = result.layout { return VideoSourceOutput(frame: pixels.frame, textureLayout: result.layout, dataBuffer: VideoSourceOutput.DataBuffer()) }
        return pixels.buffer.map {
            VideoSourceOutput(frame: pixels.frame, textureLayout: result.layout, dataBuffer: VideoSourceOutput.NativeDataBuffer(pixelBuffer: $0), textureReferences: result.references, textureCache: textureCache)
        }
    }

    func clear() {
        pool.clear()
        if let textureCache { CVMetalTextureCacheFlush(textureCache, 0) }
    }
}

typealias CallPictureMaker = CallVideoPictureMaker<CallPicture, CallVideoPixels, LoomPixelImage>

extension CallVideoPictureMaker where Frame == CallPicture, Source == CallVideoPixels, Picture == LoomPixelImage {
    static func platform() -> CallPictureMaker {
        let pool = CallVideoPixelPool()
        var converters: [CallVideoPictureSize: MacVideoPictures] = [:]
        return CallPictureMaker(source: { pool.pixels(of: $0) }, frame: { $0.frame }, picture: { pixels, size in
            guard let buffer = pixels.buffer else { return pixels.software.flatMap { CallVideoFrame(pixelLayout: pixels.frame.pixelLayout)?.render($0) }?.cgImage }
            if converters[size] == nil { converters[size] = MacVideoPictures(width: size.width, height: size.height) }
            return converters[size]?.picture(of: buffer)
        }, keep: { sizes in converters = converters.filter { sizes.contains($0.key) } })
    }
}
