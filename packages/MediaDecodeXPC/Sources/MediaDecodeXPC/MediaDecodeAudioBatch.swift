import Foundation
import MediaDecodeValidation

public enum MediaDecodeAudioBatch {
    public static let maximumCount = 64
    public static let headerSize = 32

    public struct Packet: Equatable {
        public let data: Data
        public let sampleCount: Int
        public let ptsValue: Int64
        public let ptsTimescale: Int32

        public init(data: Data, sampleCount: Int, ptsValue: Int64, ptsTimescale: Int32) {
            self.data = data; self.sampleCount = sampleCount
            self.ptsValue = ptsValue; self.ptsTimescale = ptsTimescale
        }
    }

    @_specialize(exported: true, where Packets == [Packet])
    public static func encodePackets<Packets: Collection>(_ records: Packets, channels: Int) -> Data? where Packets.Element == Packet {
        guard (1 ... maximumCount).contains(records.count), (1 ... 2).contains(channels) else { return nil }
        let maxSamples = MediaDecodeLimits.audioCapacity / (channels * 2)
        var totalBytes = 0
        for record in records {
            guard record.ptsTimescale > 0,
                  record.sampleCount > 0, record.sampleCount <= maxSamples,
                  record.data.count == record.sampleCount * channels * 2,
                  record.data.count + headerSize <= MediaDecodeLimits.audioCapacity - totalBytes else { return nil }
            totalBytes += headerSize + record.data.count
        }
        var result = Data(capacity: totalBytes)
        var header = [UInt8](repeating: 0, count: headerSize)
        for record in records {
            for (index, word) in [record.ptsValue, Int64(record.ptsTimescale), Int64(record.sampleCount), Int64(record.data.count)].enumerated() {
                MediaDecodeWire.writeLittleEndian(word, to: &header, at: index * 8)
            }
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
            let ptsValue = MediaDecodeWire.readLittleEndianInt64(data, at: headerStart)
            let ptsTimescale = MediaDecodeWire.readLittleEndianInt64(data, at: headerStart + 8)
            let sampleCount = MediaDecodeWire.readLittleEndianInt64(data, at: headerStart + 16)
            let byteCount = MediaDecodeWire.readLittleEndianInt64(data, at: headerStart + 24)
            guard MediaDecodeLimits.acceptsTime(value: ptsValue, timescale: ptsTimescale),
                  sampleCount > 0, sampleCount <= maxSamples,
                  byteCount == sampleCount * bytesPerSample else { return nil }
            offset += headerSize
            guard byteCount <= data.count - offset else { return nil }
            let bytes = Int(byteCount)
            let payloadStart = base + offset
            frames.append(MediaDecodeAudioFrame(data: Data(data[payloadStart ..< payloadStart + bytes]), sampleCount: Int(sampleCount),
                                                sampleRate: sampleRate, channels: channels,
                                                pts: MediaTime(value: ptsValue, timescale: Int32(ptsTimescale)),
                                                duration: MediaTime(value: sampleCount, timescale: Int32(sampleRate))))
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
    private var position = MediaTime.zero

    var isAtEnd: Bool { lock.withLock { enabled && !closed && ended && frames.isEmpty } }
    func markEnded() { lock.withLock { ended = true } }

    var resumeTime: MediaTime {
        get { lock.withLock { position } }
        set { lock.withLock { position = newValue } }
    }

    func append(_ frames: [MediaDecodeAudioFrame]) {
        lock.withLock {
            guard !closed, offset == self.frames.count, frames.count <= MediaDecodeAudioBatch.maximumCount else { return }
            self.frames = frames
            offset = 0
            enabled = false
        }
    }

    func enableCachedReads() { lock.withLock { enabled = !closed } }

    func takeCached() -> MediaDecodeAudioFrame? {
        lock.withLock {
            guard enabled, !closed, let frame = takeLocked() else { return nil }
            position = frame.pts + frame.duration
            return frame
        }
    }

    func take() -> MediaDecodeAudioFrame? { lock.withLock { takeLocked() } }

    private func takeLocked() -> MediaDecodeAudioFrame? {
        guard offset < frames.count else { return nil }
        let frame = frames[offset]
        offset += 1
        if offset == frames.count { frames.removeAll(keepingCapacity: true); offset = 0 }
        return frame
    }

    private func clear(closing: Bool) {
        lock.withLock {
            frames.removeAll(keepingCapacity: true); offset = 0; enabled = false; ended = false
            if closing { closed = true }
        }
    }

    func reset() { clear(closing: false) }
    func close() { clear(closing: true) }
}
