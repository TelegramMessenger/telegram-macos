import Foundation
import TelegramRust

let recorderEncoderPacketByteCount = 16000 / 1000 * 60 * 2

private func convertRateBytes(_ id: UInt64, _ input: [UInt8], guess: Int) -> [UInt8] {
    guard input.count >= 2 else { return [] }
    var output = [UInt8](repeating: 0, count: guess * 2 + 8)
    if telegram_sound_rate_convert(id, input, input.count, &output, output.count) != TELEGRAM_RUST_DONE {
        var room: UInt64 = 0
        guard telegram_sound_rate_room(id, input, input.count, &room, 8) == TELEGRAM_RUST_DONE, room > 0 else { return [] }
        output = [UInt8](repeating: 0, count: Int(room) * 2 + 8)
        guard telegram_sound_rate_convert(id, input, input.count, &output, output.count) == TELEGRAM_RUST_DONE else { return [] }
    }
    output.removeLast(output.count - Int(readLE64(output, at: output.count - 8)) * 2)
    return output
}

struct RecorderPCM16Upsampler {
    private let ratio: Int
    private var handle: SoundHandle

    init?(sampleRate: Int32) {
        guard sampleRate == 16000 || sampleRate == 24000,
              let handle = SoundHandle(telegram_sound_rate_open(0, littleEndian(Int64(sampleRate)), 8).object, clone: { telegram_sound_rate_open($0, [], 0).object ?? 0 }) else { return nil }
        (self.ratio, self.handle) = (sampleRate == 16000 ? 3 : 2, handle)
    }

    private mutating func uniqueId() -> UInt64 {
        if !isKnownUniquelyReferenced(&handle) { handle = handle.copy() }
        return handle.id
    }

    mutating func resample(_ bytes: [UInt8]) -> [UInt8] {
        convertRateBytes(uniqueId(), bytes, guess: (bytes.count / 2) * ratio)
    }

    mutating func finish() -> [UInt8] {
        var tail = [UInt8](repeating: 0, count: 8)
        guard telegram_sound_rate_finish(uniqueId(), [], 0, &tail, 8) == TELEGRAM_RUST_DONE else { return [] }
        let count = Int(UInt16(tail[6]) | UInt16(tail[7]) << 8)
        return count > 0 && count <= 3 ? Array(tail[0 ..< count * 2]) : []
    }
}

func recorderFillEncoderPacket(_ packet: inout [UInt8], from bytes: [UInt8], offset: inout Int) -> Bool {
    let taken = min(max(0, recorderEncoderPacketByteCount - packet.count), max(0, bytes.count - offset))
    if taken > 0 {
        packet.append(contentsOf: bytes[offset ..< offset + taken])
        offset += taken
    }
    return packet.count >= recorderEncoderPacketByteCount
}

func recorderFinishEncoderPacket(_ tail: inout [UInt8], write: (inout [UInt8]) -> Bool, end: () -> Bool) -> Bool {
    if !tail.isEmpty {
        guard write(&tail) else { return false }
        tail.removeAll()
    }
    return end()
}

private func unpackWaveform(_ raw: [UInt8]) -> (samples: Data, peak: Int32)? {
    guard raw.count >= 4 else { return nil }
    let peak = UInt32(raw[0]) | UInt32(raw[1]) << 8 | UInt32(raw[2]) << 16 | UInt32(raw[3]) << 24
    return (Data(raw.dropFirst(4)), Int32(bitPattern: peak))
}

struct RecorderWaveformMeter {
    private var handle = SoundHandle(telegram_sound_levels_open(0, [], 0).object ?? 0) { telegram_sound_levels_open($0, [], 0).object ?? 0 }!
    private(set) var peakCount = 0

    var samples: [Int16] { (telegram_sound_levels_peaks(handle.id, [], 0).bytes).map(pcm16Samples) ?? [] }

    private mutating func uniqueId() -> UInt64 {
        if !isKnownUniquelyReferenced(&handle) { handle = handle.copy() }
        return handle.id
    }

    mutating func trim(from start: Double, to end: Double) {
        var count: UInt64 = 0
        if telegram_sound_levels_trim(uniqueId(), [start, end], 16, &count, 8) == TELEGRAM_RUST_DONE { peakCount = Int(count) }
    }

    mutating func consume(_ packet: [UInt8], reportMicLevel: (Float) -> Void) {
        let maxLevels = (packet.count / 2 + 1199) / 1200
        var out = [UInt32](repeating: 0, count: maxLevels + 4)
        guard telegram_sound_levels_add(uniqueId(), packet, packet.count, &out, out.count * 4) == TELEGRAM_RUST_DONE else { return }
        peakCount = Int(UInt64(out[maxLevels]) | UInt64(out[maxLevels + 1]) << 32)
        let reported = min(maxLevels, Int(UInt64(out[maxLevels + 2]) | UInt64(out[maxLevels + 3]) << 32))
        for index in 0 ..< reported { reportMicLevel(Float(bitPattern: out[index])) }
    }

    func waveform(buckets: Int) -> (samples: Data, peak: Int32)? {
        guard buckets > 0 else { return nil }
        return telegram_sound_levels_waveform(handle.id, littleEndian(UInt64(buckets)), 8).bytes.flatMap(unpackWaveform)
    }
}

func recorderDisplayWaveform(_ source: [Int16], buckets: Int) -> (samples: Data, peak: Int32)? {
    guard !source.isEmpty, buckets > 0 else { return nil }
    return telegram_sound_waveform(UInt64(buckets), source, source.count * 2).bytes.flatMap(unpackWaveform)
}

func pcm16Samples(_ bytes: [UInt8]) -> [Int16] {
    (0 ..< bytes.count / 2).map { Int16(bitPattern: UInt16(bytes[2 * $0]) | UInt16(bytes[2 * $0 + 1]) << 8) }
}

func recorderPCM16Data(_ samples: [Int16]) -> Data {
    Data(samples.flatMap { [UInt8(truncatingIfNeeded: $0), UInt8(truncatingIfNeeded: UInt16(bitPattern: $0) >> 8)] })
}

struct LinearPCM16Resampler {
    private let inputRate: Int
    private let outputRate: Int
    private var handle: SoundHandle?

    init(inputRate: Int, outputRate: Int) {
        (self.inputRate, self.outputRate) = (inputRate, outputRate)
        self.handle = outputRate == 48000 ? SoundHandle(telegram_sound_rate_open(0, littleEndian(Int64(inputRate)), 8).object, clone: { telegram_sound_rate_open($0, [], 0).object ?? 0 }) : nil
    }

    private mutating func uniqueId() -> UInt64? {
        guard handle != nil else { return nil }
        if !isKnownUniquelyReferenced(&handle) { handle = handle?.copy() }
        return handle?.id
    }

    mutating func resample(_ input: [Int16]) -> [Int16] {
        guard let id = uniqueId(), !input.isEmpty else { return [] }
        let byteCount = input.count * 2
        var output = [Int16](repeating: 0, count: input.count * outputRate / inputRate + 8)
        if telegram_sound_rate_convert(id, input, byteCount, &output, output.count * 2) != TELEGRAM_RUST_DONE {
            var room: UInt64 = 0
            guard telegram_sound_rate_room(id, input, byteCount, &room, 8) == TELEGRAM_RUST_DONE, room > 0 else { return [] }
            output = [Int16](repeating: 0, count: Int(room) + 4)
            guard telegram_sound_rate_convert(id, input, byteCount, &output, output.count * 2) == TELEGRAM_RUST_DONE else { return [] }
        }
        let base = output.count - 4
        let written = (0 ..< 4).reduce(UInt64(0)) { $0 | UInt64(UInt16(bitPattern: output[base + $1])) << ($1 * 16) }
        output.removeLast(output.count - Int(written))
        return output
    }

    mutating func resample(pcm16Bytes bytes: [UInt8]) -> [UInt8] {
        guard let id = uniqueId(), bytes.count >= 2 else { return [] }
        return convertRateBytes(id, bytes, guess: (bytes.count / 2) * outputRate / inputRate + 4)
    }
}
