import AVFoundation
import AssetBytes
import CoreMedia
import CoreVideo
import Foundation
import MacVideoPixels
import PlatformServices

private func videoContentType(for pathExtension: String) -> String {
    switch pathExtension.lowercased() {
    case "mov", "qt": return "com.apple.quicktime-movie"
    case "mp4": return "public.mpeg-4"
    case "m4v": return "com.apple.m4v-video"
    case "webm": return "org.webmproject.webm"
    case "3gp": return "public.3gpp"
    case "3g2": return "public.3gpp2"
    case "mpeg", "mpg": return "public.mpeg"
    case "ts": return "public.mpeg-2-transport-stream"
    case "avi": return "public.avi"
    default: return "public.mpeg-4"
    }
}

private func makeVideoAsset(path: String, pathExtension: String, openByteSource: (() -> PlatformVideoByteSource?)?) -> AVURLAsset {
    let fileURL = URL(fileURLWithPath: path)
    if openByteSource == nil, !fileURL.pathExtension.isEmpty || pathExtension.isEmpty {
        return AVURLAsset(url: fileURL)
    }
    var components = URLComponents()
    components.scheme = "tgplatformvideo"
    components.host = "local"
    components.path = (path.hasPrefix("/") ? path : "/" + path) + (pathExtension.isEmpty ? "" : "." + pathExtension)
    let url = components.url ?? URL(string: "tgplatformvideo://local/file.\(pathExtension)")!
    let loader = AssetByteLoader(label: "org.telegram.PlatformVideoMediaLoader", contentType: videoContentType(for: pathExtension), isWholeAvailable: true) {
        if let openByteSource {
            guard let source = openByteSource() else { return nil }
            return AssetByteLoader.Source(size: source.size, read: source.read)
        }
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: path),
              let fileSize = (attributes[.size] as? NSNumber)?.int64Value,
              let handle = FileHandle(forReadingAtPath: path) else { return nil }
        return AssetByteLoader.Source(size: fileSize) { offset, count in
            guard offset >= 0, count >= 0 else { return nil }
            handle.seek(toFileOffset: UInt64(offset))
            return handle.readData(ofLength: count)
        }
    }
    return AssetFile(url: url, loader: loader).urlAsset
}

private final class MacVideoFrames {
    private let asset: AVURLAsset
    private var reader: AVAssetReader?
    private var output: AVAssetReaderTrackOutput?

    init(_ asset: AVURLAsset) { self.asset = asset }

    func restart() {
        reader?.cancelReading()
        reader = nil
        output = nil
        guard let track = asset.tracks(withMediaType: .video).first, let reader = try? AVAssetReader(asset: asset) else {
            return
        }
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
        output.alwaysCopiesSampleData = false
        guard reader.canAdd(output) else { return }
        reader.add(output)
        guard reader.startReading() else { return }
        self.reader = reader
        self.output = output
    }

    func next() -> (() -> PlatformImage?)? {
        if output == nil { restart() }
        guard let sample = output?.copyNextSampleBuffer() else { return nil }
        return { CMSampleBufferGetImageBuffer(sample).flatMap { PlatformImage(videoFrame: $0) } }
    }

    deinit {
        reader?.cancelReading()
    }
}

private func openFrameFile(_ url: URL, width: Int, height: Int, bitRate: Int, keyFrameInterval: Int?) -> PlatformVideoFrameFile? {
    guard let writer = try? AVAssetWriter(outputURL: url, fileType: .mp4) else { return nil }
    var compression: [String: Any] = [AVVideoAverageBitRateKey: bitRate]
    compression[AVVideoMaxKeyFrameIntervalKey] = keyFrameInterval
    let settings: [String: Any] = [
        AVVideoCodecKey: AVVideoCodecType.h264,
        AVVideoWidthKey: width,
        AVVideoHeightKey: height,
        AVVideoCompressionPropertiesKey: compression
    ]
    let input = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
    input.expectsMediaDataInRealTime = false
    let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
        kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
        kCVPixelBufferWidthKey as String: width,
        kCVPixelBufferHeightKey as String: height
    ])
    guard writer.canAdd(input) else { return nil }
    writer.add(input)
    guard writer.startWriting() else { return nil }
    writer.startSession(atSourceTime: .zero)
    func stamp(_ time: PlatformVideoTime) -> CMTime { CMTime(value: time.ticks, timescale: time.timescale) }
    return PlatformVideoFrameFile(prepare: { image, time in
        autoreleasepool {
            guard let pool = adaptor.pixelBufferPool else { return nil }
            var pixelBuffer: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, pool, &pixelBuffer)
            guard let buffer = pixelBuffer, image.fill(videoFrame: buffer) else { return nil }
            return {
                guard writer.status == .writing else { return .failed }
                guard input.isReadyForMoreMediaData else { return .skipped }
                return autoreleasepool { adaptor.append(buffer, withPresentationTime: stamp(time)) } ? .written : .failed
            }
        }
    }, finish: { end, completed in
        input.markAsFinished()
        writer.endSession(atSourceTime: stamp(end))
        writer.finishWriting { completed(writer.status == .completed) }
    }, cancel: writer.cancelWriting)
}

final class MacVideoMedia: PlatformVideoMedia {
    func previewImage(path: String, pathExtension: String, maximumSize: CGSize, seconds: Double, openByteSource: (() -> PlatformVideoByteSource?)?) -> PlatformImage? {
        let generator = AVAssetImageGenerator(asset: makeVideoAsset(path: path, pathExtension: pathExtension, openByteSource: openByteSource))
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = maximumSize
        let time = seconds == 0 ? .zero : CMTime(seconds: seconds, preferredTimescale: 600)
        return (try? generator.copyCGImage(at: time, actualTime: nil)).map { PlatformImage($0) }
    }

    func makeFrameReader(path: String, pathExtension: String, targetFps: Int, openByteSource: (() -> PlatformVideoByteSource?)?) -> PlatformVideoFrameReader? {
        guard targetFps > 0 else { return nil }
        let asset = makeVideoAsset(path: path, pathExtension: pathExtension, openByteSource: openByteSource)
        guard let track = asset.tracks(withMediaType: .video).first, asset.duration.seconds > 0 else { return nil }
        let frames = MacVideoFrames(asset)
        return SteppedVideoFrameReader(duration: asset.duration.seconds, frameRate: Double(track.nominalFrameRate), targetFps: targetFps,
                                       rewind: {
                                           frames.restart()
                                           return true
                                       },
                                       next: { frames.next() })
    }

    func makeFrameWriter(url: URL, size: CGSize, fps: Int, bitRate: Int?, keyFrameInterval: Int?) -> PlatformVideoFrameWriter? {
        SteppedVideoFrameWriter(url: url, size: size, fps: fps, bitRate: bitRate) { openFrameFile(url, width: $0, height: $1, bitRate: $2, keyFrameInterval: keyFrameInterval) }
    }

    func image(fromSampleBuffer sampleBuffer: AnyObject) -> PlatformImage? {
        guard CFGetTypeID(sampleBuffer) == CMSampleBufferGetTypeID() else { return nil }
        let sample = sampleBuffer as! CMSampleBuffer
        guard let buffer = CMSampleBufferGetImageBuffer(sample) else { return nil }
        let whole = CGSize(width: CVPixelBufferGetWidth(buffer), height: CVPixelBufferGetHeight(buffer))
        return PlatformImage(videoFrame: buffer) ?? MacVideoImages.image(buffer, transform: .identity, aspect: 1, maximumSize: whole).map { PlatformImage($0) }
    }
}
