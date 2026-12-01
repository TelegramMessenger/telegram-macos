import Foundation
import CoreMedia

public struct MediaDecodeAudioRecord {
    public let data: Data
    public let pts: CMTime
    public let sampleCount: Int

    public init(data: Data, pts: CMTime, sampleCount: Int) {
        self.data = data; self.pts = pts; self.sampleCount = sampleCount
    }
}

public enum MediaDecodeAudioBatch {
    public static let maximumCount = 64
    public static let headerSize = 32

    public static func encode(_ records: [MediaDecodeAudioRecord], channels: Int) -> Data? {
        guard (1 ... maximumCount).contains(records.count), (1 ... 2).contains(channels) else { return nil }
        var result = Data()
        for record in records {
            guard record.pts.isNumeric, record.pts.timescale > 0,
                  record.sampleCount > 0, record.sampleCount <= MediaDecodeLimits.audioCapacity / (channels * 2),
                  record.data.count == record.sampleCount * channels * 2,
                  record.data.count + headerSize <= MediaDecodeLimits.audioCapacity - result.count else { return nil }
            result.append(MediaDecodeWire.encode([record.pts.value, Int64(record.pts.timescale), Int64(record.sampleCount), Int64(record.data.count)]))
            result.append(record.data)
        }
        return result
    }

    public static func decode(_ data: Data, count: Int, sampleRate: Int, channels: Int) -> [MediaDecodeAudioFrame]? {
        guard (1 ... maximumCount).contains(count), (8000 ... 192000).contains(sampleRate), (1 ... 2).contains(channels), data.count <= MediaDecodeLimits.audioCapacity else { return nil }
        var offset = 0
        var frames: [MediaDecodeAudioFrame] = []
        for _ in 0 ..< count {
            guard headerSize <= data.count - offset,
                  let values = MediaDecodeWire.decode(Data(data[offset ..< offset + headerSize]), count: 4),
                  MediaDecodeLimits.acceptsTime(value: values[0], timescale: values[1]), values[2] > 0,
                  values[2] <= MediaDecodeLimits.audioCapacity / (channels * 2),
                  values[3] == values[2] * Int64(channels * 2) else { return nil }
            offset += headerSize
            guard values[3] <= data.count - offset else { return nil }
            let bytes = Int(values[3])
            frames.append(MediaDecodeAudioFrame(data: Data(data[offset ..< offset + bytes]), sampleCount: Int(values[2]), sampleRate: sampleRate, channels: channels, pts: CMTime(value: values[0], timescale: Int32(values[1])), duration: CMTime(value: values[2], timescale: Int32(sampleRate))))
            offset += bytes
        }
        return offset == data.count ? frames : nil
    }
}

final class MediaDecodeAudioReadBuffer {
    private let lock = NSLock()
    private var frames: [MediaDecodeAudioFrame] = []
    private var offset = 0
    private var enabled = false
    private var closed = false
    private var ended = false
    var isAtEnd: Bool { lock.lock(); defer { lock.unlock() }; return enabled && !closed && ended && frames.isEmpty }
    func markEnded() { lock.lock(); ended = true; lock.unlock() }
    private var position = CMTime.zero
    var count: Int { lock.lock(); defer { lock.unlock() }; return frames.count - offset }
    var resumeTime: CMTime {
        get { lock.lock(); defer { lock.unlock() }; return position }
        set { lock.lock(); position = newValue; lock.unlock() }
    }

    func append(_ frames: [MediaDecodeAudioFrame]) {
        lock.lock(); defer { lock.unlock() }
        guard !closed, offset == self.frames.count, frames.count <= MediaDecodeAudioBatch.maximumCount else { return }
        self.frames = frames
        offset = 0
        enabled = false
    }

    func enableCachedReads() {
        lock.lock(); enabled = !closed; lock.unlock()
    }

    func takeCached() -> MediaDecodeAudioFrame? {
        lock.lock(); defer { lock.unlock() }
        guard enabled, !closed, let frame = takeLocked() else { return nil }
        position = CMTimeAdd(frame.pts, frame.duration)
        return frame
    }

    func take() -> MediaDecodeAudioFrame? {
        lock.lock(); defer { lock.unlock() }
        return takeLocked()
    }

    private func takeLocked() -> MediaDecodeAudioFrame? {
        guard offset < frames.count else { return nil }
        let frame = frames[offset]
        offset += 1
        if offset == frames.count { frames.removeAll(keepingCapacity: true); offset = 0 }
        return frame
    }

    func reset() {
        lock.lock(); defer { lock.unlock() }
        frames.removeAll(keepingCapacity: true); offset = 0; enabled = false; ended = false
    }

    func close() {
        lock.lock(); defer { lock.unlock() }
        frames.removeAll(keepingCapacity: true); offset = 0; enabled = false; ended = false; closed = true
    }
}
