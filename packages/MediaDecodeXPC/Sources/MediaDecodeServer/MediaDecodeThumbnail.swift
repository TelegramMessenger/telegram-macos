import AssetBytes
import Foundation
import MacVideoPixels
import PlatformServices
import MediaDecodeFFmpeg
import MediaDecodeXPC

enum MediaDecodeThumbnail {
    static func firstFrame(_ decoder: OpaquePointer, maximumSize: CGSize) -> MediaDecodeAnswer? {
        var frame = MDDecodedFrame()
        defer { MDDecodedFrameRelease(&frame) }
        let status = MDDecoderRead(decoder, &frame)
        let info = MDDecoderGetInfo(decoder)
        MDDecoderClose(decoder)
        guard status == MDDecodeFrame, let pixels = (frame.pixelBuffer?.takeUnretainedValue()).map(MacVideoPixels.init) else { return nil }
        let transform = CGAffineTransform(a: info.transformA, b: info.transformB, c: info.transformC, d: info.transformD, tx: info.transformTX, ty: info.transformTY)
        let bounds = CGRect(x: 0, y: 0, width: pixels.width, height: pixels.height).applying(CGAffineTransform(scaleX: info.sampleAspectRatio, y: 1).concatenating(transform))
        guard let sourceSize = MediaDecodeFirstFrame.validatedSourceSize(bounds.size),
              let image = MediaDecodeImages.firstFrameImage(pixels, transform: transform, aspect: info.sampleAspectRatio, maximumSize: maximumSize),
              let (surface, colorSpace) = MacVideoImages.thumbnailSurface(image) else { return nil }
        return MediaDecodeAnswer(MediaDecodeReply(.picture, values: [colorSpace, MediaDecodeWire.word(Double(sourceSize.width)), MediaDecodeWire.word(Double(sourceSize.height))]), surface: surface)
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
