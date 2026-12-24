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
            MediaDecodeWire.writeLittleEndian(record.ptsValue, to: &header, at: 0)
            MediaDecodeWire.writeLittleEndian(Int64(record.ptsTimescale), to: &header, at: 8)
            MediaDecodeWire.writeLittleEndian(Int64(record.sampleCount), to: &header, at: 16)
            MediaDecodeWire.writeLittleEndian(Int64(record.data.count), to: &header, at: 24)
            result.append(contentsOf: header)
            result.append(record.data)
        }
        return result
    }

    static func decode<Frame>(_ data: Data, count: Int, sampleRate: Int, channels: Int, makeFrame: (Packet) -> Frame) -> [Frame]? {
        guard (1 ... maximumCount).contains(count), (8000 ... 192000).contains(sampleRate), (1 ... 2).contains(channels), data.count <= MediaDecodeLimits.audioCapacity else { return nil }
        let maxSamples = MediaDecodeLimits.audioCapacity / (channels * 2)
        let bytesPerSample = Int64(channels * 2)
        let base = data.startIndex
        var offset = 0
        var frames: [Frame] = []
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
            let packet = Packet(data: Data(data[payloadStart ..< payloadStart + bytes]), sampleCount: Int(sampleCount),
                                ptsValue: ptsValue, ptsTimescale: Int32(ptsTimescale))
            frames.append(makeFrame(packet))
            offset += bytes
        }
        return offset == data.count ? frames : nil
    }
}

final class MediaDecodeAudioReadBuffer<Frame, Position> {
    private let lock = NSLock()
    private var frames: [Frame] = []
    private var offset = 0
    private var enabled = false
    private var closed = false
    private var ended = false
    var isAtEnd: Bool { lock.lock(); defer { lock.unlock() }; return enabled && !closed && ended && frames.isEmpty }
    func markEnded() { lock.lock(); ended = true; lock.unlock() }
    private var position: Position
    private let endTime: (Frame) -> Position

    init(position: Position, endTime: @escaping (Frame) -> Position) {
        self.position = position
        self.endTime = endTime
    }

    var resumeTime: Position {
        get { lock.lock(); defer { lock.unlock() }; return position }
        set { lock.lock(); position = newValue; lock.unlock() }
    }

    func append(_ frames: [Frame]) {
        lock.lock(); defer { lock.unlock() }
        guard !closed, offset == self.frames.count, frames.count <= MediaDecodeAudioBatch.maximumCount else { return }
        self.frames = frames
        offset = 0
        enabled = false
    }

    func enableCachedReads() {
        lock.lock(); enabled = !closed; lock.unlock()
    }

    func takeCached() -> Frame? {
        lock.lock(); defer { lock.unlock() }
        guard enabled, !closed, let frame = takeLocked() else { return nil }
        position = endTime(frame)
        return frame
    }

    func take() -> Frame? {
        lock.lock(); defer { lock.unlock() }
        return takeLocked()
    }

    private func takeLocked() -> Frame? {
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
