import AVFoundation
import CoreImage
import SwiftSignalKit

struct StoryCreationAudioTrack {
    struct Timing: Codable, Equatable {
        var start: Double
        var trim: ClosedRange<Double>
        var volume: Float = 1
    }

    let file: StoryDraftFile
    let title: String
    let duration: Double
    let sourceStart: Double
    var timing: Timing

    init?(file: StoryDraftFile, start: Double = 0, maximumDuration: Double, title: String? = nil) {
        let asset = AVURLAsset(url: file.url)
        guard let track = asset.tracks(withMediaType: .audio).first else { return nil }
        let duration = track.timeRange.duration.seconds
        let sourceStart = track.timeRange.start.seconds
        guard duration.isFinite, duration > 0, sourceStart.isFinite, maximumDuration > 0 else { return nil }
        self.file = file
        self.duration = duration
        self.sourceStart = sourceStart
        self.title = title ?? asset.commonMetadata.first { $0.commonKey == .commonKeyTitle }?.stringValue
            ?? file.url.deletingPathExtension().lastPathComponent
        self.timing = Timing(start: start, trim: 0...min(duration, maximumDuration))
    }

    var selectedDuration: Double { timing.trim.upperBound - timing.trim.lowerBound }
    var volume: Float { timing.volume.isFinite ? min(1.5, max(0, timing.volume)) : 1 }

    mutating func restore(_ stored: Timing) {
        let lower = min(duration, max(0, stored.trim.lowerBound))
        let upper = min(duration, max(lower, stored.trim.upperBound))
        guard stored.start.isFinite, stored.start >= 0, upper > lower else { return }
        timing = Timing(start: stored.start, trim: lower...upper, volume: stored.volume)
    }

    func insert(in asset: AVMutableComposition, storyRange: ClosedRange<Double>) -> [CMPersistentTrackID: Float] {
        let start = max(storyRange.lowerBound, timing.start)
        let end = min(storyRange.upperBound, timing.start + selectedDuration)
        guard end > start else { return [:] }
        let source = AVURLAsset(url: file.url)
        let from = CMTime(seconds: sourceStart + timing.trim.lowerBound + start - timing.start, preferredTimescale: 600)
        let range = CMTimeRange(start: from, duration: CMTime(seconds: end - start, preferredTimescale: 600))
        let destination = CMTime(seconds: start - storyRange.lowerBound, preferredTimescale: 600)
        let tracks = StoryCreationVideoNote.insertAudio(from: source, range: range, in: asset, at: destination)
        return Dictionary(uniqueKeysWithValues: tracks.map { ($0.trackID, volume) })
    }

    func waveform() -> [CGImage] {
        let asset = AVURLAsset(url: file.url)
        guard let track = asset.tracks(withMediaType: .audio).first,
              let reader = try? AVAssetReader(asset: asset) else { return [] }
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 8000, AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false
        ])
        guard reader.canAdd(output) else { return [] }
        reader.add(output)
        guard reader.startReading() else { return [] }
        let tileCount = 8
        let barsPerTile = 10
        var peaks = [Int](repeating: 0, count: tileCount * barsPerTile)
        while let sample = output.copyNextSampleBuffer(), let data = CMSampleBufferGetDataBuffer(sample) {
            let time = CMSampleBufferGetPresentationTimeStamp(sample).seconds - sourceStart
            guard time.isFinite else { continue }
            let count = CMBlockBufferGetDataLength(data) / MemoryLayout<Int16>.size
            guard count > 0 else { continue }
            var values = [Int16](repeating: 0, count: count)
            let copied = values.withUnsafeMutableBytes { buffer in
                CMBlockBufferCopyDataBytes(data, atOffset: 0, dataLength: buffer.count, destination: buffer.baseAddress!)
            }
            guard copied == noErr else { continue }
            for (index, value) in values.enumerated() {
                let position = max(0, min(1, (time + Double(index) / 8000) / duration))
                let bin = min(peaks.count - 1, Int(position * Double(peaks.count)))
                peaks[bin] = max(peaks[bin], abs(Int(value)))
            }
        }
        let peak = max(1, peaks.max() ?? 1)
        return (0..<tileCount).compactMap { index in
            guard let context = CGContext(data: nil, width: 40, height: 40, bitsPerComponent: 8, bytesPerRow: 0,
                    space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
            context.setFillColor(CGColor(red: 0.09, green: 0.19, blue: 0.26, alpha: 1))
            context.fill(CGRect(x: 0, y: 0, width: 40, height: 40))
            context.setFillColor(CGColor(red: 0.38, green: 0.77, blue: 1, alpha: 1))
            for bar in 0..<barsPerTile {
                let height = max(2, CGFloat(peaks[index * barsPerTile + bar]) * 28 / CGFloat(peak))
                context.fill(CGRect(x: CGFloat(bar * 4 + 1), y: (40 - height) / 2, width: 2, height: height))
            }
            return context.makeImage()
        }
    }

    static func makePhotoVideo(_ image: CGImage, duration: Double) -> Signal<StoryDraftFile?, NoError> {
        return Signal { subscriber in
            let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension("mp4")
            let file = StoryDraftFile(url, owned: true)
            let width = max(18, image.width / 18 * 18)
            let height = width * 16 / 9
            guard duration.isFinite, duration > 0, let writer = try? AVAssetWriter(outputURL: url, fileType: .mp4) else {
                subscriber.putNext(nil)
                subscriber.putCompletion()
                return EmptyDisposable
            }
            let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
                AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: width, AVVideoHeightKey: height
            ])
            let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                kCVPixelBufferWidthKey as String: width, kCVPixelBufferHeightKey as String: height
            ])
            guard writer.canAdd(input) else {
                subscriber.putNext(nil)
                subscriber.putCompletion()
                return EmptyDisposable
            }
            writer.add(input)
            guard writer.startWriting() else {
                subscriber.putNext(nil)
                subscriber.putCompletion()
                return EmptyDisposable
            }
            writer.startSession(atSourceTime: .zero)
            var buffer: CVPixelBuffer?
            if let pool = adaptor.pixelBufferPool {
                CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer)
            }
            guard let buffer else {
                writer.cancelWriting()
                subscriber.putNext(nil)
                subscriber.putCompletion()
                return EmptyDisposable
            }
            let source = CIImage(cgImage: image).transformed(by: CGAffineTransform(scaleX: CGFloat(width) / CGFloat(image.width),
                                                                                    y: CGFloat(height) / CGFloat(image.height)))
            CIContext().render(source, to: buffer)
            let queue = DispatchQueue(label: "StoryAudioPhotoWriter")
            let frames = max(1, Int(ceil(duration * 30)))
            var index = 0
            var finished = false
            input.requestMediaDataWhenReady(on: queue) {
                guard !finished else { return }
                guard writer.status == .writing else {
                    finished = true
                    subscriber.putNext(nil)
                    subscriber.putCompletion()
                    return
                }
                while input.isReadyForMoreMediaData, index < frames {
                    guard adaptor.append(buffer, withPresentationTime: CMTime(value: Int64(index), timescale: 30)) else {
                        finished = true
                        writer.cancelWriting()
                        subscriber.putNext(nil)
                        subscriber.putCompletion()
                        return
                    }
                    index += 1
                }
                if index == frames {
                    finished = true
                    writer.endSession(atSourceTime: CMTime(seconds: duration, preferredTimescale: 600))
                    input.markAsFinished()
                    writer.finishWriting {
                        subscriber.putNext(writer.status == .completed ? file : nil)
                        subscriber.putCompletion()
                    }
                }
            }
            return ActionDisposable {
                queue.async {
                    if writer.status == .writing {
                        writer.cancelWriting()
                    }
                }
            }
        } |> runOn(Queue.concurrentDefaultQueue())
    }
}
