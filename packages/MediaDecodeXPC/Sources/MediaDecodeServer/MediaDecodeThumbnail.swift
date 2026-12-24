import AssetBytes
import Foundation
import MediaDecodeFFmpeg
import MediaDecodeXPC
import PlatformMediaMac
import PlatformServices

enum MediaDecodeThumbnail {
    static func outputColorSpace(_ source: MacMediaColorSpace?) -> MacMediaColorSpace {
        MacMediaThumbnail.outputColorSpace(source)
    }

    static func surface(_ image: MacMediaImage, colorSpace: MacMediaColorSpace) -> MacMediaSurface? {
        MacMediaThumbnail.surface(image, colorSpace: colorSpace)
    }

    static func renderFirstFrame(decoder: OpaquePointer, maximumSize: CGSize, colorSpace: (MacMediaColorSpace, CGSize) -> Void) -> MacMediaSurface? {
        var frame = MDDecodedFrame()
        defer { MDDecodedFrameRelease(&frame) }
        let status = MDDecoderRead(decoder, &frame)
        let info = MDDecoderGetInfo(decoder)
        MDDecoderClose(decoder)
        guard status == MDDecodeFrame, let buffer = frame.pixelBuffer?.takeUnretainedValue(),
              let rendered = MacMediaThumbnail.renderFirstFrame(buffer: buffer, transformA: info.transformA, transformB: info.transformB, transformC: info.transformC, transformD: info.transformD, transformTX: info.transformTX, transformTY: info.transformTY, aspect: info.sampleAspectRatio, maximumSize: maximumSize) else { return nil }
        colorSpace(rendered.colorSpace, rendered.sourceSize)
        return rendered.surface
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
