import AssetBytes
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

final class MediaDecodeThumbnailInput {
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

    private var loader: AssetByteLoader?

    func asset(fileExtension: String) -> AVURLAsset {
        let ext = fileExtension.utf8.allSatisfy({ (48 ... 57).contains($0) || (97 ... 122).contains($0) }) ? fileExtension : ""
        if let snapshot {
            let url = snapshot.appendingPathExtension(ext)
            if snapshot.pathExtension != ext, rename(snapshot.path, url.path) == 0 { self.snapshot = url }
            return AVURLAsset(url: self.snapshot ?? snapshot)
        }
        let contentType = UTTypeCreatePreferredIdentifierForTag(kUTTagClassFilenameExtension, ext as CFString, nil)?.takeRetainedValue() as String?
        let asset = AVURLAsset(url: URL(string: "tgmedia://local/media." + ext)!)
        let loader = AssetByteLoader(label: "org.telegram.media.thumbnail-input", contentType: contentType, isWholeAvailable: true) { [file, size] in
            AssetByteLoader.Source(size: size) { offset, count in
                var bytes = [UInt8](repeating: 0, count: count)
                return pread(file.fileDescriptor, &bytes, count, offset) == count ? Data(bytes) : nil
            }
        }
        loader.attach(to: asset)
        self.loader = loader
        return asset
    }
}

extension MediaDecodeMetadataProbe {
    static func read(file: FileHandle, fileExtension: String, snapshot: Bool = true) -> (values: [Int64], title: String?, performer: String?)? {
        guard let input = MediaDecodeThumbnailInput(file: file, snapshot: snapshot) else { return nil }
        let asset = input.asset(fileExtension: fileExtension)
        return withExtendedLifetime(input) {
            let video = asset.tracks(withMediaType: .video).first.map { ($0.naturalSize.applying($0.preferredTransform), Double($0.nominalFrameRate)) }
            let audio = asset.tracks(withMediaType: .audio).first?.timeRange
            guard let values = facts(duration: asset.duration.seconds, audio: audio.map { ($0.duration.seconds, $0.start.seconds) }, video: video) else { return nil }
            let metadata = asset.commonMetadata
            func text(_ identifier: AVMetadataIdentifier) -> String? {
                boundedText(AVMetadataItem.metadataItems(from: metadata, filteredByIdentifier: identifier).compactMap(\.stringValue).first { !$0.isEmpty })
            }
            return (values, text(.commonIdentifierTitle), text(.commonIdentifierArtist))
        }
    }
}
