import AVFoundation
import CoreImage
import SwiftSignalKit
import TelegramMedia

struct StoryCreationAudioTrack {
    struct Timing: Codable {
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

    func waveform() -> [Double] {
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
        var peaks = [Int](repeating: 0, count: 80)
        while let sample = output.copyNextSampleBuffer(), let data = CMSampleBufferGetDataBuffer(sample) {
            let time = CMSampleBufferGetPresentationTimeStamp(sample).seconds - sourceStart
            guard time.isFinite else { continue }
            let count = CMBlockBufferGetDataLength(data) / 2
            guard count > 0 else { continue }
            var bytes = [UInt8](repeating: 0, count: count * 2)
            guard CMBlockBufferCopyDataBytes(data, atOffset: 0, dataLength: bytes.count, destination: &bytes) == noErr else { continue }
            for index in 0 ..< count {
                let value = Int16(bitPattern: UInt16(bytes[index * 2]) | UInt16(bytes[index * 2 + 1]) << 8)
                let position = max(0, min(1, (time + Double(index) / 8000) / duration))
                let bin = min(peaks.count - 1, Int(position * Double(peaks.count)))
                peaks[bin] = max(peaks[bin], abs(Int(value)))
            }
        }
        let peak = Double(max(1, peaks.max() ?? 1))
        return peaks.map { Double($0) / peak }
    }

    static func makePhotoVideo(_ image: CGImage, duration: Double) -> Signal<StoryDraftFile?, NoError> {
        return Signal { subscriber in
            let complete: (StoryDraftFile?) -> Void = { subscriber.putNext($0); subscriber.putCompletion() }

            let file = StoryDraftFile.temporary("mp4")
            let width = max(18, image.width / 18 * 18)
            let height = width * 16 / 9
            guard duration.isFinite, duration > 0, let writer = try? AVAssetWriter(outputURL: file.url, fileType: .mp4) else {
                complete(nil)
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
                complete(nil)
                return EmptyDisposable
            }
            writer.add(input)
            guard writer.startWriting() else {
                complete(nil)
                return EmptyDisposable
            }
            writer.startSession(atSourceTime: .zero)
            var buffer: CVPixelBuffer?
            if let pool = adaptor.pixelBufferPool {
                CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer)
            }
            guard let buffer else {
                writer.cancelWriting()
                complete(nil)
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
                    complete(nil)
                    return
                }
                while input.isReadyForMoreMediaData, index < frames {
                    guard adaptor.append(buffer, withPresentationTime: CMTime(value: Int64(index), timescale: 30)) else {
                        finished = true
                        writer.cancelWriting()
                        complete(nil)
                        return
                    }
                    index += 1
                }
                if index == frames {
                    finished = true
                    writer.endSession(atSourceTime: CMTime(seconds: duration, preferredTimescale: 600))
                    input.markAsFinished()
                    writer.finishWriting {
                        complete(writer.status == .completed ? file : nil)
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
