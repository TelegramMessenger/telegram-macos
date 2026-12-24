import AVFoundation
import AssetBytes
import CoreMedia
import CoreVideo
import Foundation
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

private final class MacVideoFrameReader: PlatformVideoFrameReader {
    private let asset: AVURLAsset
    private var reader: AVAssetReader?
    private var output: AVAssetReaderTrackOutput?
    private var position: Int = -1
    private var current: PlatformImage?
    private let fps: Double
    private let targetFps: Int
    let frameCount: Int

    init?(path: String, pathExtension: String, targetFps: Int, openByteSource: (() -> PlatformVideoByteSource?)?) {
        guard targetFps > 0 else { return nil }
        self.asset = makeVideoAsset(path: path, pathExtension: pathExtension, openByteSource: openByteSource)
        guard let track = asset.tracks(withMediaType: .video).first, asset.duration.seconds > 0 else {
            return nil
        }
        let nominal = Double(track.nominalFrameRate)
        self.fps = nominal > 0 ? nominal : Double(targetFps)
        self.targetFps = targetFps
        self.frameCount = max(1, Int(asset.duration.seconds * Double(targetFps)))
    }

    private func restart() {
        reader?.cancelReading()
        reader = nil
        output = nil
        position = -1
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

    func image(at index: Int) -> PlatformImage? {
        let target = Int(Double(index) * fps / Double(targetFps))
        if target < position || output == nil {
            restart()
        }
        while position < target, let output {
            guard let sample = output.copyNextSampleBuffer() else { break }
            position += 1
            if position == target, let buffer = CMSampleBufferGetImageBuffer(sample) {
                current = PlatformImage(videoFrame: buffer)
            }
        }
        return current
    }

    deinit {
        reader?.cancelReading()
    }
}

private final class MacVideoFrameWriter: PlatformVideoFrameWriter {
    private let url: URL
    private let fps: Int32
    private let writer: AVAssetWriter
    private let input: AVAssetWriterInput
    private let adaptor: AVAssetWriterInputPixelBufferAdaptor

    init?(url: URL, size: CGSize, fps: Int) {
        let width = Int(size.width)
        let height = Int(size.height)
        guard width > 0, height > 0, fps > 0, let writer = try? AVAssetWriter(outputURL: url, fileType: .mp4) else {
            return nil
        }
        let settings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: width,
            AVVideoHeightKey: height,
            AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: max(2000000, width * height * 4)]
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
        self.url = url
        self.fps = Int32(fps)
        self.writer = writer
        self.input = input
        self.adaptor = adaptor
    }

    func append(_ image: PlatformImage, atFrame index: Int) -> Bool {
        return autoreleasepool {
            guard let pool = adaptor.pixelBufferPool else { return false }
            var pixelBuffer: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, pool, &pixelBuffer)
            guard let buffer = pixelBuffer, image.fill(videoFrame: buffer) else { return false }
            while !input.isReadyForMoreMediaData, writer.status == .writing {
                Thread.sleep(forTimeInterval: 0.005)
            }
            return writer.status == .writing && adaptor.append(buffer, withPresentationTime: CMTime(value: Int64(index), timescale: fps))
        }
    }

    func finish(frameCount: Int) -> Bool {
        input.markAsFinished()
        writer.endSession(atSourceTime: CMTime(value: Int64(frameCount), timescale: fps))
        let semaphore = DispatchSemaphore(value: 0)
        writer.finishWriting {
            semaphore.signal()
        }
        semaphore.wait()
        guard writer.status == .completed else {
            try? FileManager.default.removeItem(at: url)
            return false
        }
        return true
    }

    func cancel() {
        writer.cancelWriting()
        try? FileManager.default.removeItem(at: url)
    }
}

private struct MacVideoThumbnails: PlatformVideoThumbnails {
    let thumbnails: AssetThumbnails

    var duration: (value: Int64, timescale: Int32)? { thumbnails.duration }

    func thumbnailTime(at seconds: Double) -> (value: Int64, timescale: Int32)? { thumbnails.thumbnailTime(at: seconds) }

    func firstFrame(size: CGSize) -> PlatformImage? { thumbnails.firstFrame(size: size).map { PlatformImage($0) } }

    func generate(size: CGSize, ticks: [Int64], timescale: Int32, reply: @escaping (Int64, Int32, Int64, PlatformImage?) -> Void) -> () -> Void {
        thumbnails.generate(size: size, ticks: ticks, timescale: timescale) { value, timescale, epoch, image in
            reply(value, timescale, epoch, image.map { PlatformImage($0) })
        }
    }
}

final class MacVideoMedia: PlatformVideoMedia {
    func thumbnails(of source: PlatformVideoSource) -> PlatformVideoThumbnails {
        let loader = source.openByteSource.map { open in
            AssetByteLoader(label: "org.telegram.PlatformVideoSourceLoader", contentType: source.contentType) {
                open().map { AssetByteLoader.Source(size: $0.size, read: $0.read) }
            }
        }
        return MacVideoThumbnails(thumbnails: AssetFile(url: source.url, loader: loader).thumbnails(composition: nil))
    }

    func thumbnails(ofAsset nativeAsset: AnyObject, composition: AnyObject) -> PlatformVideoThumbnails? {
        AssetThumbnails.fromPlatformAsset(nativeAsset, composition: composition).map { MacVideoThumbnails(thumbnails: $0) }
    }

    func previewImage(path: String, pathExtension: String, maximumSize: CGSize, openByteSource: (() -> PlatformVideoByteSource?)?) -> PlatformImage? {
        let generator = AVAssetImageGenerator(asset: makeVideoAsset(path: path, pathExtension: pathExtension, openByteSource: openByteSource))
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = maximumSize
        return (try? generator.copyCGImage(at: .zero, actualTime: nil)).map { PlatformImage($0) }
    }

    func makeFrameReader(path: String, pathExtension: String, targetFps: Int, openByteSource: (() -> PlatformVideoByteSource?)?) -> PlatformVideoFrameReader? {
        MacVideoFrameReader(path: path, pathExtension: pathExtension, targetFps: targetFps, openByteSource: openByteSource)
    }

    func makeFrameWriter(url: URL, size: CGSize, fps: Int) -> PlatformVideoFrameWriter? {
        MacVideoFrameWriter(url: url, size: size, fps: fps)
    }

    func image(fromSampleBuffer sampleBuffer: AnyObject) -> PlatformImage? {
        guard CFGetTypeID(sampleBuffer) == CMSampleBufferGetTypeID() else { return nil }
        let sample = sampleBuffer as! CMSampleBuffer
        guard let buffer = CMSampleBufferGetImageBuffer(sample) else { return nil }
        return PlatformImage(videoFrame: buffer)
    }
}
