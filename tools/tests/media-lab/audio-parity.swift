import Foundation
import CoreMedia
import MediaLabBeta
import MediaDecodeFFmpeg
import MediaDecodeXPC
import MediaDecodeTransport

final class RangeInput: NSObject, MediaDecodeInputXPC {
    let descriptor: Int32
    init(descriptor: Int32) { self.descriptor = descriptor }
    func read(_ offset: Int64, count: Int32, reply: @escaping (Data?) -> Void) {
        var bytes = Data(count: Int(count))
        let read = bytes.withUnsafeMutableBytes { pread(descriptor, $0.baseAddress, Int(count), offset) }
        reply(read >= 0 ? bytes.prefix(read) : nil)
    }
}

func serviceBatch(path: String, enabled: Bool, range: Bool = false, prefetch: Bool = false, reportReplies: Bool = true) -> MediaLabMeasurement {
    let result = MediaLabMeasurement()
    let start = mediaLabNow()
    let descriptor = open(path, O_RDONLY)
    defer { close(descriptor) }
    let service = MediaLabServiceBatch()
    let entry = MediaLabServiceBatch.Entry(batchAudio: enabled)
    let source = RangeInput(descriptor: descriptor)
    if range { entry.input = MediaDecodeInputReader(input: source, marker: entry.board.baseAddress, size: lseek(descriptor, 0, SEEK_END)) }
    let opened: OpaquePointer?
    if let input = entry.input {
        let size = lseek(descriptor, 0, SEEK_END)
        opened = MDDecoderOpenInput(Unmanaged.passUnretained(input).toOpaque(), size, { context, offset, destination, count in
            guard let context, let destination else { return -1 }
            return Unmanaged<MediaDecodeInputReader>.fromOpaque(context).takeUnretainedValue().read(offset: offset, destination: destination, count: count)
        }, false, false)
    } else { opened = MDDecoderOpen(descriptor, false, false) }
    guard let decoder = opened else { fatalError("Cannot open batch fixture") }
    defer { MDDecoderClose(decoder) }
    let info = MDDecoderGetInfo(decoder)
    var replies = 0
    result.total = mediaLabNow() - start
    for _ in 0 ..< 100_000 {
        if !enabled { entry.audioStarted = false }
        let readStart = mediaLabNow()
        var status: Int32 = -99
        service.readAudioBatch(entry, decoder: decoder) { value, surface in
            precondition(surface == nil)
            status = value
        }
        if status != 2 {
            if status == 0 { result.eof = true }
            else { result.error = "Service batch failed: \(status)" }
            break
        }
        replies += 1
        let metadata = entry.board.metadata
        guard metadata.count == 3, metadata[0] > 0, metadata[0] <= MediaDecodeAudioBatch.maximumCount, metadata[1] > 0,
              (enabled && replies > 1) || metadata[0] == 1 else {
            result.error = "Batch must return one initial packet and one packet per remote read: \(metadata)"
            break
        }
        let ring = entry.ring!
        var data = Data(count: Int(metadata[1]))
        let count = data.count
        precondition(data.withUnsafeMutableBytes { MDRingRead(ring.baseAddress, ring.allocationSize, MediaDecodeLimits.audioCapacity, $0.baseAddress, count) } == count)
        guard let frames = MediaDecodeAudioBatch.decode(data, count: Int(metadata[0]), sampleRate: Int(info.sampleRate), channels: Int(info.channels)) else { fatalError("Invalid service batch payload") }
        let samples = frames.map { try! mediaLabSample(.audio($0)) }
        if prefetch, entry.audioEnd == nil, entry.input == nil || entry.input?.isBuffered == true {
            service.readAudioBatch(entry, decoder: decoder, prefetch: true) { status, surface in
                precondition(surface == nil && status >= 0)
            }
        }
        result.total += mediaLabNow() - readStart
        for sample in samples { result.appendSample(sample) }
    }
    if reportReplies { print("Service \(range ? "range input" : "descriptor") \(enabled ? "batch" : "single packet control") replies=\(replies) outputs=\(result.outputs)") }
    return result
}

func baselineAudio(path: String) -> MediaLabMeasurement {
    let start = mediaLabNow()
    let baseline = MediaLabBetaSource.audio(path: path)
    let result = MediaLabMeasurement()
    result.total = mediaLabNow() - start
    while true {
        let readStart = mediaLabNow()
        let sample = baseline.readSampleBuffer()
        result.total += mediaLabNow() - readStart
        guard let sample else { result.eof = true; break }
        result.appendSample(sample)
    }
    return result
}

var failures = 0
let videoPath = URL(fileURLWithPath: CommandLine.arguments[1]).deletingLastPathComponent().appendingPathComponent("mpeg4.mp4").path
if ProcessInfo.processInfo.environment["MEDIA_BACKEND_SKIP_SURFACE_TESTS"] == "1" {
    print("SKIP unchanged MPEG-4 baseline frame output: IOSurface diagnostic explicitly disabled")
} else if let source = mediaLabVideoBaseline(path: videoPath), source.hasStream {
    var frames = 0
    var ended = false
    for _ in 0 ..< 100_000 {
        let result = source.readFrame(maxPts: nil)
        if result.0 != nil { frames += 1 }
        if result.3 { ended = true; break }
    }
    let matches = frames > 0 && ended
    print("\(matches ? "PASS" : "FAIL") unchanged MPEG-4 lab baseline: frames=\(frames), EOF=\(ended)")
    if !matches { failures += 1 }
} else {
    print("FAIL unchanged MPEG-4 lab baseline: no stream")
    failures += 1
}
for path in CommandLine.arguments.dropFirst().prefix(3) {
    let left = baselineAudio(path: path)
    let descriptor = open(path, O_RDONLY)
    guard let decoder = MDDecoderOpen(descriptor, false, false) else { fatalError("Cannot open audio fixture") }
    close(descriptor)
    let right = MediaLabMeasurement()
    while true {
        var frame = MDDecodedFrame()
        let status = MDDecoderRead(decoder, &frame)
        guard status == MDDecodeFrame else {
            if status != MDDecodeEnd { right.error = "Native decode failed" }
            break
        }
        let pts = CMTime(value: frame.pts, timescale: frame.timescale)
        let duration = CMTime(value: Int64(frame.sampleCount), timescale: frame.sampleRate)
        right.appendAudio(frame.audioBytes!, count: Int(frame.audioByteCount), sampleCount: Int(frame.sampleCount), sampleRate: Int(frame.sampleRate), channels: Int(frame.channels), pts: pts, duration: duration)
        MDDecodedFrameRelease(&frame)
    }
    MDDecoderClose(decoder)
    let matches = left.outputs > 0 && left.error == nil && right.error == nil && left.outputs == right.outputs && left.samples == right.samples && left.content.text == right.content.text && left.timing.text == right.timing.text
    print("\(matches ? "PASS" : "FAIL") \(URL(fileURLWithPath: path).lastPathComponent): frames=\(left.outputs)/\(right.outputs), samples=\(left.samples)/\(right.samples), PCM=\(left.content.text)/\(right.content.text), timing=\(left.timing.text)/\(right.timing.text)")
    if !matches { failures += 1 }
    for (batch, range, prefetch) in [(true, false, false), (false, false, false), (true, true, false), (true, false, true), (true, true, true)] {
        let batched = serviceBatch(path: path, enabled: batch, range: range, prefetch: prefetch)
        let matches = batched.error == nil && batched.eof && left.outputs == batched.outputs && left.samples == batched.samples && left.content.text == batched.content.text && left.timing.text == batched.timing.text
        print("\(matches ? "PASS" : "FAIL") actual service prefetch=\(prefetch) \(range ? "range" : "descriptor") \(batch ? "batch" : "single") \(URL(fileURLWithPath: path).lastPathComponent): frames=\(left.outputs)/\(batched.outputs), samples=\(left.samples)/\(batched.samples), PCM=\(left.content.text)/\(batched.content.text), timing=\(left.timing.text)/\(batched.timing.text), error=\(batched.error ?? "none")")
        if !matches { failures += 1 }
    }
    var baselineTimes: [Double] = []
    var batchTimes: [Double] = []
    for iteration in 0 ..< 7 {
        let baseline: MediaLabMeasurement
        let batch: MediaLabMeasurement
        if iteration % 2 == 0 {
            baseline = baselineAudio(path: path)
            batch = serviceBatch(path: path, enabled: true, reportReplies: false)
        } else {
            batch = serviceBatch(path: path, enabled: true, reportReplies: false)
            baseline = baselineAudio(path: path)
        }
        guard baseline.error == nil, batch.error == nil, baseline.eof, batch.eof,
              baseline.outputs == batch.outputs, baseline.samples == batch.samples,
              baseline.content.text == batch.content.text, baseline.timing.text == batch.timing.text else {
            failures += 1
            continue
        }
        baselineTimes.append(baseline.total)
        batchTimes.append(batch.total)
    }
    let baselineMedian = mediaLabPercentile(baselineTimes, fraction: 0.5)
    let batchMedian = mediaLabPercentile(batchTimes, fraction: 0.5)
    print("Unsigned CPU diagnostic, seven alternating pairs, excludes IPC: baseline=\(baselineMedian)ms, service=\(batchMedian)ms, ratio=\(batchMedian / baselineMedian)x, parity=\(baselineTimes.count)/7")
}
let bufferingPath = CommandLine.arguments[4]
let bufferingFD = open(bufferingPath, O_RDONLY)
guard let bufferingDecoder = MDDecoderOpen(bufferingFD, false, false) else { fatalError("Cannot open short-block FLAC") }
close(bufferingFD)
for pass in 0..<2 {
    let baseline = MediaLabBetaSource.audio(path: bufferingPath)
    let left = MediaLabMeasurement()
    let right = MediaLabMeasurement()
    var timingMatches = true
    var missingTimestamps = 0
    while let sample = baseline.readSampleBuffer() {
        left.appendSample(sample)
        var frame = MDDecodedFrame()
        guard MDDecoderRead(bufferingDecoder, &frame) == MDDecodeFrame else { fatalError("Buffered input became terminal") }
        let pts = CMTime(value: frame.pts, timescale: frame.timescale)
        let duration = CMTime(value: Int64(frame.sampleCount), timescale: frame.sampleRate)
        let referencePTS = CMSampleBufferGetPresentationTimeStamp(sample)
        if referencePTS.value == Int64.min {
            missingTimestamps += 1
            timingMatches = timingMatches && pts == CMTime(value: 1008, timescale: 192000)
        } else {
            timingMatches = timingMatches && CMTimeCompare(pts, referencePTS) == 0
        }
        timingMatches = timingMatches && CMTimeCompare(duration, CMSampleBufferGetDuration(sample)) == 0
        right.appendAudio(frame.audioBytes!, count: Int(frame.audioByteCount), sampleCount: Int(frame.sampleCount), sampleRate: Int(frame.sampleRate), channels: Int(frame.channels), pts: pts, duration: duration)
        MDDecodedFrameRelease(&frame)
    }
    var end = MDDecodedFrame()
    let matches = left.outputs == 55 && right.outputs == 55 && left.content.text == right.content.text && timingMatches && missingTimestamps == 1 && MDDecoderRead(bufferingDecoder, &end) == MDDecodeEnd
    print("\(matches ? "PASS" : "FAIL") short-block 192 kHz FLAC through EOF pass=\(pass): outputs=\(left.outputs)/\(right.outputs), PCM=\(left.content.text)/\(right.content.text), supplied_timing_matches=\(timingMatches), missing_timestamp_continuity=\(missingTimestamps)")
    if !matches { failures += 1 }
    guard MDDecoderSeek(bufferingDecoder, 0, 1000) else { fatalError("Cannot seek buffered fixture") }
}
MDDecoderClose(bufferingDecoder)
exit(failures == 0 ? 0 : 1)
