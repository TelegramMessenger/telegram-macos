import Foundation
import CoreMedia
import CoreVideo
import SwiftSignalKit

enum MediaDecodeError: Error { case busy, rejected, missingTrack, interrupted, unavailable, poisoned }
enum MediaDecodeStreamState { case ready, failed(MediaDecodeError) }
struct MediaDecodeInfo {
    var width = 1920
    var height = 1080
    var duration = CMTime(value: 200, timescale: 1)
    var rotationRadians = Double.pi / 2
    var sampleAspectRatio = 1.0
}
struct MediaDecodeVideoFrame { let pts: CMTime; let duration: CMTime }
struct MediaDecodeAudioFrame {
    let data: Data
    let sampleCount: Int
    let sampleRate: Int
    let channels: Int
    let pts: CMTime
    let duration: CMTime
}
enum MediaDecodeOutput { case video(MediaDecodeVideoFrame), audio(MediaDecodeAudioFrame) }
final class MediaDecodeStream {
    let info: MediaDecodeInfo
    var outputs: [Result<MediaDecodeOutput?, MediaDecodeError>]
    var readCount = 0
    var closed = false
    var pending: ((Result<MediaDecodeOutput?, MediaDecodeError>) -> Void)?
    var deferReads = false
    init(info: MediaDecodeInfo = MediaDecodeInfo(), outputs: [Result<MediaDecodeOutput?, MediaDecodeError>]) {
        self.info = info; self.outputs = outputs
    }
    func read(completion: @escaping (Result<MediaDecodeOutput?, MediaDecodeError>) -> Void) {
        readCount += 1
        if deferReads { pending = completion }
        else { completion(outputs.isEmpty ? .success(nil) : outputs.removeFirst()) }
    }
    func seek(to time: CMTime, completion: @escaping (Bool) -> Void) { completion(true) }
    var stateHandler: ((MediaDecodeStreamState) -> Void)?
    func setStateHandler(_ handler: @escaping (MediaDecodeStreamState) -> Void) { stateHandler = handler }
    func close() { closed = true }
}
final class MediaDecodeClient {
    static let shared = MediaDecodeClient()
    var videoOpenResults: [Result<MediaDecodeStream, MediaDecodeError>] = []
    var videoOpenCount = 0
    var audio: MediaDecodeStream?
    var video: MediaDecodeStream?
    func open(input: IsolatedMediaResourceInput, size: Int64, identity: String, audio: Bool, hardware: Bool, completion: @escaping (Result<MediaDecodeStream, MediaDecodeError>) -> Void) {
        if !audio {
            videoOpenCount += 1
            if !videoOpenResults.isEmpty { completion(videoOpenResults.removeFirst()); return }
        }
        if let stream = audio ? self.audio : self.video { completion(.success(stream)) }
        else { completion(.failure(.missingTrack)) }
    }
}
final class IsolatedMediaResourceInput {
    let identity = "fixture"
    init(postbox: Postbox, reference: MediaResourceReference, size: Int64, location: MediaResourceUserLocation, contentType: MediaResourceUserContentType, fetchAutomatically: Bool) {}
    func cancel() {}
}
func openIsolatedMedia(path: String, audio: Bool, hardware: Bool, completion: @escaping (Result<MediaDecodeStream, MediaDecodeError>) -> Void) { completion(.failure(.rejected)) }
func isolatedMediaTrackFrame(_ frame: MediaDecodeVideoFrame) -> MediaTrackFrame? {
    var pixel: CVPixelBuffer?
    guard CVPixelBufferCreate(nil, 2, 2, kCVPixelFormatType_32BGRA, nil, &pixel) == kCVReturnSuccess, let pixel else { return nil }
    var format: CMVideoFormatDescription?
    guard CMVideoFormatDescriptionCreateForImageBuffer(allocator: nil, imageBuffer: pixel, formatDescriptionOut: &format) == noErr, let format else { return nil }
    var timing = CMSampleTimingInfo(duration: frame.duration, presentationTimeStamp: frame.pts, decodeTimeStamp: .invalid)
    var sample: CMSampleBuffer?
    guard CMSampleBufferCreateReadyWithImageBuffer(allocator: nil, imageBuffer: pixel, formatDescription: format, sampleTiming: &timing, sampleBufferOut: &sample) == noErr, let sample else { return nil }
    return MediaTrackFrame(type: .video, sampleBuffer: sample, resetDecoder: false, decoded: true)
}
