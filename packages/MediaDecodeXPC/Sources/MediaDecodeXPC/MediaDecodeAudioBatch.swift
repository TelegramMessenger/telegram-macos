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

    private static func writeLittleEndian(_ value: Int64, to buffer: inout [UInt8], at offset: Int) {
        let bits = UInt64(bitPattern: value)
        buffer[offset] = UInt8(truncatingIfNeeded: bits)
        buffer[offset + 1] = UInt8(truncatingIfNeeded: bits >> 8)
        buffer[offset + 2] = UInt8(truncatingIfNeeded: bits >> 16)
        buffer[offset + 3] = UInt8(truncatingIfNeeded: bits >> 24)
        buffer[offset + 4] = UInt8(truncatingIfNeeded: bits >> 32)
        buffer[offset + 5] = UInt8(truncatingIfNeeded: bits >> 40)
        buffer[offset + 6] = UInt8(truncatingIfNeeded: bits >> 48)
        buffer[offset + 7] = UInt8(truncatingIfNeeded: bits >> 56)
    }

    private static func readLittleEndianInt64(_ buffer: Data, at offset: Data.Index) -> Int64 {
        let b0 = UInt64(buffer[offset])
        let b1 = UInt64(buffer[offset + 1]) << 8
        let b2 = UInt64(buffer[offset + 2]) << 16
        let b3 = UInt64(buffer[offset + 3]) << 24
        let b4 = UInt64(buffer[offset + 4]) << 32
        let b5 = UInt64(buffer[offset + 5]) << 40
        let b6 = UInt64(buffer[offset + 6]) << 48
        let b7 = UInt64(buffer[offset + 7]) << 56
        return Int64(bitPattern: b0 | b1 | b2 | b3 | b4 | b5 | b6 | b7)
    }

    public static func encode(_ records: [MediaDecodeAudioRecord], channels: Int) -> Data? {
        guard (1 ... maximumCount).contains(records.count), (1 ... 2).contains(channels) else { return nil }
        let maxSamples = MediaDecodeLimits.audioCapacity / (channels * 2)
        var totalBytes = 0
        for record in records {
            guard record.pts.isNumeric, record.pts.timescale > 0,
                  record.sampleCount > 0, record.sampleCount <= maxSamples,
                  record.data.count == record.sampleCount * channels * 2,
                  record.data.count + headerSize <= MediaDecodeLimits.audioCapacity - totalBytes else { return nil }
            totalBytes += headerSize + record.data.count
        }
        var result = Data(capacity: totalBytes)
        var header = [UInt8](repeating: 0, count: headerSize)
        for record in records {
            writeLittleEndian(record.pts.value, to: &header, at: 0)
            writeLittleEndian(Int64(record.pts.timescale), to: &header, at: 8)
            writeLittleEndian(Int64(record.sampleCount), to: &header, at: 16)
            writeLittleEndian(Int64(record.data.count), to: &header, at: 24)
            result.append(contentsOf: header)
            result.append(record.data)
        }
        return result
    }

    public static func decode(_ data: Data, count: Int, sampleRate: Int, channels: Int) -> [MediaDecodeAudioFrame]? {
        guard (1 ... maximumCount).contains(count), (8000 ... 192000).contains(sampleRate), (1 ... 2).contains(channels), data.count <= MediaDecodeLimits.audioCapacity else { return nil }
        let maxSamples = MediaDecodeLimits.audioCapacity / (channels * 2)
        let bytesPerSample = Int64(channels * 2)
        let base = data.startIndex
        var offset = 0
        var frames: [MediaDecodeAudioFrame] = []
        frames.reserveCapacity(count)
        for _ in 0 ..< count {
            guard headerSize <= data.count - offset else { return nil }
            let headerStart = base + offset
            let ptsValue = readLittleEndianInt64(data, at: headerStart)
            let ptsTimescale = readLittleEndianInt64(data, at: headerStart + 8)
            let sampleCount = readLittleEndianInt64(data, at: headerStart + 16)
            let byteCount = readLittleEndianInt64(data, at: headerStart + 24)
            guard MediaDecodeLimits.acceptsTime(value: ptsValue, timescale: ptsTimescale),
                  sampleCount > 0, sampleCount <= maxSamples,
                  byteCount == sampleCount * bytesPerSample else { return nil }
            offset += headerSize
            guard byteCount <= data.count - offset else { return nil }
            let bytes = Int(byteCount)
            let payloadStart = base + offset
            frames.append(MediaDecodeAudioFrame(data: Data(data[payloadStart ..< payloadStart + bytes]), sampleCount: Int(sampleCount), sampleRate: sampleRate, channels: channels, pts: CMTime(value: ptsValue, timescale: Int32(ptsTimescale)), duration: CMTime(value: sampleCount, timescale: Int32(sampleRate))))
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
