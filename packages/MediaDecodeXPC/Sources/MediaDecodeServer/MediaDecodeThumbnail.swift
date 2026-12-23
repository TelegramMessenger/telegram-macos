import Foundation
import AVFoundation
import Darwin
import MediaDecodeFFmpeg
import MediaDecodeXPC
import BoundedMemory

enum MediaDecodeThumbnail {
    static func outputColorSpace(_ source: CGColorSpace?) -> CGColorSpace {
        if let source, MediaDecodeImages.thumbnailColorSpaceID(source) != nil { return source }
        return CGColorSpace(name: CGColorSpace.sRGB)!
    }

    static func surface(_ image: CGImage, colorSpace: CGColorSpace) -> IOSurface? {
        var buffer: CVPixelBuffer?
        let attributes: [String: Any] = [kCVPixelBufferIOSurfacePropertiesKey as String: [:]]
        guard image.width > 0, image.height > 0, image.width <= 2048, image.height <= 2048,
              CVPixelBufferCreate(nil, image.width, image.height, kCVPixelFormatType_32BGRA, attributes as CFDictionary, &buffer) == kCVReturnSuccess,
              let buffer else { return nil }
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        guard let surface = CVPixelBufferGetIOSurface(buffer)?.takeUnretainedValue(),
              let context = SurfaceBytes.context(surface, width: image.width, height: image.height, bytesPerRow: CVPixelBufferGetBytesPerRow(buffer), space: colorSpace, bitmapInfo: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue) else { return nil }
        context.interpolationQuality = .none
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return surface
    }

    static func renderFirstFrame(decoder: OpaquePointer, maximumSize: CGSize, colorSpace: (CGColorSpace, CGSize) -> Void) -> IOSurface? {
        var frame = MDDecodedFrame()
        defer { MDDecodedFrameRelease(&frame) }
        let status = MDDecoderRead(decoder, &frame)
        let info = MDDecoderGetInfo(decoder)
        MDDecoderClose(decoder)
        guard status == MDDecodeFrame, let buffer = frame.pixelBuffer?.takeUnretainedValue() else { return nil }
        guard let image = MediaDecodeImages.firstFrameImage(buffer, transform: CGAffineTransform(a: info.transformA, b: info.transformB, c: info.transformC, d: info.transformD, tx: info.transformTX, ty: info.transformTY), aspect: info.sampleAspectRatio, maximumSize: maximumSize) else { return nil }
        let outputSpace = outputColorSpace(image.colorSpace)
        let transform = CGAffineTransform(a: info.transformA, b: info.transformB, c: info.transformC, d: info.transformD, tx: info.transformTX, ty: info.transformTY)
        let bounds = CGRect(x: 0, y: 0, width: CVPixelBufferGetWidth(buffer), height: CVPixelBufferGetHeight(buffer)).applying(CGAffineTransform(scaleX: info.sampleAspectRatio, y: 1).concatenating(transform))
        guard let sourceSize = MediaDecodeImages.validatedSourceSize(bounds.size) else { return nil }
        colorSpace(outputSpace, sourceSize)
        return surface(image, colorSpace: outputSpace)
    }
}

final class MediaDecodeThumbnailInput: NSObject, AVAssetResourceLoaderDelegate {
    let queue = DispatchQueue(label: "org.telegram.media.thumbnail-input", qos: .userInitiated)
    private let file: FileHandle
    private let size: Int64
    private var snapshot: URL?

    init?(file: FileHandle, snapshot: Bool = true) {
        var info = stat()
        guard fstat(file.fileDescriptor, &info) == 0, info.st_size > 0, info.st_size <= 68_719_476_736 else { return nil }
        self.file = file
        self.size = info.st_size
        guard snapshot else { return }
        let snapshot = FileManager.default.temporaryDirectory.appendingPathComponent("media-input-" + UUID().uuidString + ".mp4")
        if snapshot.path.withCString({ fclonefileat(file.fileDescriptor, AT_FDCWD, $0, 0) }) == 0 {
            self.snapshot = snapshot
        }
    }

    deinit {
        if let snapshot { try? FileManager.default.removeItem(at: snapshot) }
    }

    private var contentType: String?

    func asset(fileExtension: String) -> AVURLAsset {
        let ext = fileExtension.utf8.allSatisfy({ (48 ... 57).contains($0) || (97 ... 122).contains($0) }) ? fileExtension : ""
        if let snapshot {
            let url = snapshot.appendingPathExtension(ext)
            if snapshot.pathExtension != ext, rename(snapshot.path, url.path) == 0 { self.snapshot = url }
            return AVURLAsset(url: self.snapshot ?? snapshot)
        }
        contentType = UTTypeCreatePreferredIdentifierForTag(kUTTagClassFilenameExtension, ext as CFString, nil)?.takeRetainedValue() as String?
        let asset = AVURLAsset(url: URL(string: "tgmedia://local/media." + ext)!)
        asset.resourceLoader.setDelegate(self, queue: queue)
        return asset
    }

    func resourceLoader(_ resourceLoader: AVAssetResourceLoader, shouldWaitForLoadingOfRequestedResource request: AVAssetResourceLoadingRequest) -> Bool {
        if let info = request.contentInformationRequest {
            info.contentType = contentType
            info.contentLength = size
            info.isByteRangeAccessSupported = true
            if #available(macOS 13.0, *) { info.isEntireLengthAvailableOnDemand = true }
        }
        serve(request)
        return true
    }

    private func serve(_ request: AVAssetResourceLoadingRequest) {
        guard !request.isCancelled, !request.isFinished else { return }
        guard let data = request.dataRequest else { request.finishLoading(); return }
        guard data.requestedOffset >= 0, data.requestedOffset <= size, data.requestedLength >= 0 else {
            request.finishLoading(with: NSError(domain: NSURLErrorDomain, code: NSURLErrorCannotDecodeContentData)); return
        }
        let end = data.requestsAllDataToEndOfResource ? size : data.requestedOffset + min(size - data.requestedOffset, Int64(data.requestedLength))
        var offset = max(data.requestedOffset, data.currentOffset)
        for _ in 0 ..< 8 where offset < end {
            let count = Int(min(512 * 1024, end - offset))
            var bytes = [UInt8](repeating: 0, count: count)
            let read = pread(file.fileDescriptor, &bytes, count, offset)
            guard read == count else { request.finishLoading(with: NSError(domain: NSURLErrorDomain, code: NSURLErrorCannotDecodeContentData)); return }
            data.respond(with: Data(bytes))
            offset += Int64(count)
        }
        if offset >= end { request.finishLoading() }
        else { queue.async { [weak self] in self?.serve(request) } }
    }
}
