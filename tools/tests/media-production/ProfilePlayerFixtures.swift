import AVFoundation
import CoreMedia
import Foundation
import SwiftSignalKit

protocol MediaDecodeInputXPC {}
protocol MediaDecodeInputLifecycle {}
enum IsolatedMediaFileInput {
    static let maximumRead = 512 * 1024
}

final class MediaDecodeClient {
    static let shared = MediaDecodeClient()

    func open(input: IsolatedMediaResourceInput, size: Int64, identity: String, audio: Bool, hardware: Bool, completion: @escaping (Result<MediaDecodeStream, MediaDecodeError>) -> Void) {
        input.read(0, count: Int32(size)) { data in
            guard let data, let stream = try? self.decode(data) else { completion(.failure(.rejected)); return }
            completion(.success(stream))
        }
    }

    private func decode(_ data: Data) throws -> MediaDecodeStream {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".wav")
        try data.write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        let file = try AVAudioFile(forReading: url, commonFormat: .pcmFormatInt16, interleaved: true)
        let format = file.processingFormat
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 2048)!
        var outputs: [Result<MediaDecodeOutput?, MediaDecodeError>] = []
        var sampleIndex: Int64 = 0
        while file.framePosition < file.length {
            try file.read(into: buffer)
            let audio = buffer.audioBufferList.pointee.mBuffers
            let frame = MediaDecodeAudioFrame(data: Data(bytes: audio.mData!, count: Int(audio.mDataByteSize)), sampleCount: Int(buffer.frameLength), sampleRate: Int(format.sampleRate), channels: Int(format.channelCount), pts: CMTime(value: sampleIndex, timescale: 44100), duration: CMTime(value: Int64(buffer.frameLength), timescale: 44100))
            outputs.append(.success(.audio(frame)))
            sampleIndex += Int64(buffer.frameLength)
        }
        return MediaDecodeStream(info: MediaDecodeInfo(width: 0, height: 0, duration: CMTime(value: file.length, timescale: 44100)), outputs: outputs)
    }
}

func openIsolatedMedia(path: String, audio: Bool, hardware: Bool, completion: @escaping (Result<MediaDecodeStream, MediaDecodeError>) -> Void) {
    completion(.failure(.rejected))
}

public struct AudioFeatureFrame {}
enum AudioFeatureExtractor { static let hop = 512 }
final class MediaPlayerAudioFeatureTap { var frames: Signal<[AudioFeatureFrame], NoError> { .never() } }
final class ContentFilterVideoFrames {}
func isolatedMediaTrackFrame(_ frame: MediaDecodeVideoFrame, filterFrames: ContentFilterVideoFrames?) -> MediaTrackFrame? { isolatedMediaTrackFrame(frame) }

public final class MediaPlayerView {}
final class VideoPlayerProxy {
    var visibilityUpdated: ((Bool) -> Void)?
    var takeFrameAndQueue: (Queue, () -> MediaTrackFrameResult)?
    var state: (CMTimebase, Bool, Double, Double)?
    init(queue: Queue) {}
    func flush(removeImage: Bool = false) {}
    func attachNodeAndRelease(_ node: Unmanaged<MediaPlayerView>) { node.release() }
}

struct FFMpegMediaFrameSource: MediaFrameSource {
    init(queue: Queue, postbox: Postbox, userLocation: MediaResourceUserLocation, userContentType: MediaResourceUserContentType, resourceReference: MediaResourceReference, tempFilePath: String?, limitedFileRange: Range<Int64>?, streamable: Bool, isSeekable: Bool, video: Bool, preferSoftwareDecoding: Bool, fetchAutomatically: Bool) {}
    func addEventSink(_ f: @escaping (MediaTrackEvent) -> Void) -> Int { 0 }
    func removeEventSink(_ index: Int) {}
    func generateFrames(until timestamp: Double, types: [MediaTrackFrameType]) {}
    func seek(timestamp: Double) -> Signal<QueueLocalObject<MediaFrameSourceSeekResult>, MediaFrameSourceSeekError> { .fail(.generic) }
}

func createTimebase() -> Unmanaged<CMTimebase>? {
    var timebase: CMTimebase?
    CMTimebaseCreateWithSourceClock(allocator: nil, sourceClock: CMClockGetHostTimeClock(), timebaseOut: &timebase)
    return timebase.map(Unmanaged.passRetained)
}

final class MediaPlayerAudioRenderer {
    static var awaitFlush: ((@escaping () -> Void) -> Void)?
    static let renderedFrames = Atomic(value: 0)
    let audioTimebase = createTimebase()!.takeRetainedValue()
    private let updatedRate: () -> Void

    init(playAndRecord: Bool, forceAudioToSpeaker: Bool, baseRate: Double, volume: Float, audioFeatureTap: MediaPlayerAudioFeatureTap?, updatedRate: @escaping () -> Void, audioPaused: @escaping () -> Void) {
        self.updatedRate = updatedRate
    }

    func start() {}
    func stop() { setRate(0) }
    func setRate(_ rate: Double) {
        guard CMTimebaseGetRate(audioTimebase) != rate else { return }
        CMTimebaseSetRate(audioTimebase, rate: rate)
        updatedRate()
    }
    func setVolume(_ volume: Float) {}
    func setBaseRate(_ rate: Double) {}
    func setForceAudioToSpeaker(_ flag: Bool) {}
    func primeAudioFeatures() {}
    func endRequestingFrames() {}
    func flushBuffers(at time: CMTime, completion: @escaping () -> Void) {
        CMTimebaseSetTime(audioTimebase, time: time)
        if let awaitFlush = Self.awaitFlush { awaitFlush(completion) } else { completion() }
    }
    func beginRequestingFrames(queue: DispatchQueue, takeFrame: @escaping () -> MediaTrackFrameResult) {
        queue.async {
            guard case let .frame(frame) = takeFrame() else { return }
            Self.renderedFrames.modify { $0 + CMSampleBufferGetNumSamples(frame.sampleBuffer) }
        }
    }
}
