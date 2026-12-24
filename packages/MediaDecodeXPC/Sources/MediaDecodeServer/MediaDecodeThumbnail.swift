import AssetBytes
import Foundation
import PlatformServices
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
        guard let image = MediaDecodeImages.firstFrameImage(buffer, transform: CGAffineTransform(a: info.transformA, b: info.transformB, c: info.transformC, d: info.transformD, tx: info.transformTX, ty: info.transformTY), aspect: info.sampleAspectRatio, maximumSize: maximumSize, makeTransfer: { MacVideoTransfer()?.transfer }) else { return nil }
        let outputSpace = outputColorSpace(image.colorSpace)
        let transform = CGAffineTransform(a: info.transformA, b: info.transformB, c: info.transformC, d: info.transformD, tx: info.transformTX, ty: info.transformTY)
        let bounds = CGRect(x: 0, y: 0, width: CVPixelBufferGetWidth(buffer), height: CVPixelBufferGetHeight(buffer)).applying(CGAffineTransform(scaleX: info.sampleAspectRatio, y: 1).concatenating(transform))
        guard let sourceSize = MediaDecodeImages.validatedSourceSize(bounds.size) else { return nil }
        colorSpace(outputSpace, sourceSize)
        return surface(image, colorSpace: outputSpace)
    }
}

struct MediaDecodeThumbnailInput {
    private let input: PlatformRegularFiles.AssetInput<AssetByteLoader.Source>

    init?(file: FileHandle, snapshot: Bool = true) {
        let url = snapshot ? FileManager.default.temporaryDirectory.appendingPathComponent("media-input-" + UUID().uuidString + ".mp4") : nil
        guard let input = PlatformRegularFiles.AssetInput(file: file, maximumBytes: MediaDecodeLimits.maximumInputBytes,
                                                         snapshot: url, makeSource: AssetByteLoader.Source.init) else { return nil }
        self.input = input
    }

    func asset(fileExtension: String) -> AssetFile {
        let url = MediaDecodeMetadataProbe.assetURL(fileExtension: fileExtension, snapshot: input.snapshotURL)
        let loader = url.isFileURL ? nil : AssetByteLoader(label: "org.telegram.media.thumbnail-input", fileExtension: url.pathExtension, source: input.source)
        return AssetFile(url: url, loader: loader)
    }
}

extension MediaDecodeMetadataProbe {
    static func read(file: FileHandle, fileExtension: String, snapshot: Bool = true) -> (values: [Int64], title: String?, performer: String?)? {
        guard let input = MediaDecodeThumbnailInput(file: file, snapshot: snapshot) else { return nil }
        return withExtendedLifetime(input) {
            let asset = input.asset(fileExtension: fileExtension)
            let tracks = AssetMetadata.tracks(in: asset)
            guard let values = facts(duration: tracks.duration, audio: tracks.audio, video: tracks.video) else { return nil }
            let tags = AssetMetadata.commonTags(in: asset) { !$0.isEmpty }
            return (values, boundedText(tags.title), boundedText(tags.artist))
        }
    }
}
