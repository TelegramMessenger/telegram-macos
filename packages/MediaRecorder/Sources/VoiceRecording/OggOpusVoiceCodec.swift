import Foundation
import TelegramRust

public let voiceSampleRate = 48000
public let voiceFrameSamples = 960

func pcm16Samples(_ bytes: [UInt8]) -> [Int16] {
    var output = [Int16](repeating: 0, count: bytes.count / 2)
    return telegram_voice_pcm_samples(0, bytes, bytes.count, &output, output.count * 2) == TELEGRAM_RUST_DONE ? output : []
}

func recorderPCM16Data(_ samples: [Int16]) -> Data {
    var output = [UInt8](repeating: 0, count: samples.count * 2)
    return telegram_voice_pcm_bytes(0, samples, samples.count * 2, &output, output.count) == TELEGRAM_RUST_DONE ? Data(output) : Data()
}

func temporaryVoicePath(_ name: String) -> String {
    NSTemporaryDirectory() + name + "_" + UUID().uuidString + ".ogg"
}

public protocol VoiceUpload: AnyObject {
    var id: Int64 { get }
    func fileDidChangedSize(_ complete: Bool)
    func stopUpdates()
}

public protocol OpusPacketCodec {
    var version: String { get }
    func makeEncoder() -> OpusPacketEncoder?
    func makeDecoder() -> OpusPacketDecoder?
}

public protocol OpusPacketEncoder: AnyObject {
    var lookahead: Int { get }
    func encode(_ samples: [Int16]) -> [UInt8]?
    func copy() -> OpusPacketEncoder?
}

public protocol OpusPacketDecoder: AnyObject {
    func decode(_ packet: [UInt8]) -> [Int16]?
}

public struct OggOpusVoiceCodec {
    private let packets: OpusPacketCodec?
    private let serial: () -> UInt32

    public init(packets: OpusPacketCodec?) {
        self.init(packets: packets, serial: { UInt32.random(in: .min ... .max) })
    }

    init(packets: OpusPacketCodec?, serial: @escaping () -> UInt32) {
        (self.packets, self.serial) = (packets, serial)
    }

    public func encoder(into file: VoiceFile) -> OggOpusVoiceEncoder? {
        packets.flatMap { codec in codec.makeEncoder().flatMap { OggOpusVoiceEncoder($0, version: codec.version, serial: serial(), file: file) } }
    }

    public func encoder(continuing file: VoiceFile) -> OggOpusVoiceEncoder? {
        if file.data.isEmpty { return encoder(into: file) }
        guard let codec = packets, let reader = OggOpusVoiceDecoder(file.data, packets: codec), let encoder = codec.makeEncoder(),
              let writer = OggOpusVoiceEncoder(encoder, version: codec.version, serial: serial(), file: file, isReplacing: true) else { return nil }
        while let samples = reader.next() {
            guard writer.write(samples) else { return nil }
        }
        guard reader.isAtEnd else { return nil }
        writer.flush()
        return writer
    }

    public func decoder(path: String) -> OggOpusVoiceDecoder? {
        packets.flatMap { codec in FileManager.default.contents(atPath: path).flatMap { OggOpusVoiceDecoder($0, packets: codec) } }
    }
}

public final class OggOpusVoiceEncoder {
    private let encoder: OpusPacketEncoder
    private let file: VoiceFile
    private let message: UInt64
    private var replacement: Data?
    private var isReplacementReady = false
    public private(set) var duration: Double = 0

    init?(_ encoder: OpusPacketEncoder, version: String, serial: UInt32, file: VoiceFile, isReplacing: Bool = false) {
        guard let skipped = UInt16(exactly: encoder.lookahead) else { return nil }
        var args: [UInt8] = []
        args.append(littleEndian: serial)
        args.append(littleEndian: skipped)
        args.append(contentsOf: version.utf8)
        guard let message = telegram_sound_pages_open(0, args, args.count).object else { return nil }
        (self.encoder, self.file, self.message, self.replacement) = (encoder, file, message, isReplacing ? Data() : nil)
        emit(telegram_sound_pages_next(message, [], 0).bytes ?? [])
    }

    private init?(_ encoder: OpusPacketEncoder, copying other: OggOpusVoiceEncoder, into file: VoiceFile) {
        guard let message = telegram_sound_pages_open(other.message, [], 0).object else { return nil }
        (self.encoder, self.file, self.message, self.duration) = (encoder, file, message, other.duration)
    }

    deinit { _ = loom_bridge_free(message) }

    private func emit(_ bytes: [UInt8]) {
        guard !bytes.isEmpty else { return }
        if replacement == nil { file.append(Data(bytes)) } else { replacement?.append(contentsOf: bytes) }
    }

    private func replaceFile() -> Bool {
        guard isReplacementReady, let data = replacement else { return true }
        guard file.replace(with: data) else { return false }
        replacement = nil
        return true
    }

    private func push(_ frames: ArraySlice<UInt8>, finishing: Bool) -> Bool {
        var input: [UInt8] = [2, finishing ? 2 : 0], count: UInt32 = 0, packets: [UInt8] = []
        for start in stride(from: frames.startIndex, to: frames.endIndex, by: voiceFrameSamples * 2) {
            guard let encoded = encoder.encode(pcm16Samples(Array(frames[start ..< start + voiceFrameSamples * 2]))) else {
                input[1] |= 1
                break
            }
            packets.append(counted: encoded)
            count += 1
        }
        input.append(littleEndian: count)
        input.append(contentsOf: packets)
        guard let reply = telegram_sound_pages_next(message, input, input.count).bytes, reply.count >= 9 else { return false }
        var reader = TelegramRustReader(reply)
        let ok = reader.u8() == 1
        if let seconds = reader.f64() { duration = seconds }
        emit(Array(reply.dropFirst(9)))
        return ok
    }

    public func write(_ packet: [UInt8]) -> Bool {
        guard replaceFile() else { return false }
        var input: [UInt8] = [1]
        input.append(contentsOf: packet)
        guard let reply = telegram_sound_pages_next(message, input, input.count).bytes, reply.count >= 8 else { return false }
        var reader = TelegramRustReader(reply)
        if let seconds = reader.f64() { duration = seconds }
        let frames = reply.dropFirst(8)
        return frames.isEmpty || push(frames, finishing: false)
    }

    func write(_ samples: [Int16]) -> Bool { write([UInt8](recorderPCM16Data(samples))) }
    public func flush() { _ = pause() }

    public func pause() -> Bool {
        guard let bytes = telegram_sound_pages_next(message, [3], 1).bytes else { return false }
        emit(bytes)
        if replacement != nil { isReplacementReady = true }
        return true
    }

    public func resume() -> Bool { telegram_sound_pages_next(message, [5], 1).bytes?.first == 1 }

    public func finish() -> Bool {
        guard replaceFile(), let reply = telegram_sound_pages_next(message, [4], 1).bytes, let status = reply.first else { return false }
        return status == 1 || (status == 2 && push(reply.dropFirst(1), finishing: true))
    }

    public func finishedCopy(at path: String) -> Bool {
        let copy = VoiceFile(path: path)
        guard copy.replace(with: replacement ?? file.data) else { return false }
        if telegram_sound_pages_next(message, [5], 1).bytes?.last == 1 { return true }
        return encoder.copy().flatMap { OggOpusVoiceEncoder($0, copying: self, into: copy)?.finish() } ?? false
    }
}

public final class OggOpusVoiceDecoder {
    private let decoder: OpusPacketDecoder
    private var packets: ArraySlice<[UInt8]>
    private var skipped: Int, remaining: Int
    private var held: ArraySlice<Int16> = []
    private(set) var isFailed = false

    init?(_ data: Data, packets codec: OpusPacketCodec) {
        guard let raw = telegram_sound_packets(1, [UInt8](data), data.count).bytes, let decoder = codec.makeDecoder() else { return nil }
        var reader = TelegramRustReader(raw)
        guard let skipped = reader.u32(), let remaining = reader.u64(), let count = reader.count() else { return nil }
        var list: [[UInt8]] = []
        list.reserveCapacity(count)
        for _ in 0 ..< count {
            guard let slice = reader.slice() else { return nil }
            list.append(Array(slice))
        }
        guard reader.offset == raw.count else { return nil }
        (self.decoder, self.packets, self.skipped, self.remaining) = (decoder, list[...], Int(skipped), Int(clamping: remaining))
    }

    var isAtEnd: Bool { !isFailed && remaining == 0 }

    func next() -> [Int16]? {
        while held.isEmpty {
            guard !isFailed, remaining > 0, let packet = packets.popFirst() else { return nil }
            guard let samples = decoder.decode(packet), !samples.isEmpty else {
                isFailed = true
                return nil
            }
            let dropped = min(skipped, samples.count)
            skipped -= dropped
            held = samples.dropFirst(dropped).prefix(remaining)
            remaining -= held.count
        }
        defer { held = [] }
        return Array(held)
    }

    public func read(_ samples: inout [Int16]) -> Int {
        if held.isEmpty { held = next()?[...] ?? [] }
        guard !isFailed else { return -1 }
        let count = min(held.count, samples.count)
        for index in 0 ..< count { samples[index] = held[held.startIndex + index] }
        held = held.dropFirst(count)
        return count
    }
}

public func trimVoice(_ path: String, to outputPath: String, start: Double, end: Double, codec: OggOpusVoiceCodec) -> Bool {
    guard start.isFinite, end.isFinite, start >= 0, end > start,
          let startSample = Int(exactly: (start * Double(voiceSampleRate)).rounded()),
          let endSample = Int(exactly: (end * Double(voiceSampleRate)).rounded()),
          endSample > startSample, let decoder = codec.decoder(path: path) else { return false }
    let outputURL = URL(fileURLWithPath: outputPath)
    guard (try? Data().write(to: outputURL, options: .withoutOverwriting)) != nil else { return false }
    var succeeded = false
    defer { if !succeeded { try? FileManager.default.removeItem(at: outputURL) } }
    let file = VoiceFile(path: outputPath)
    guard let encoder = codec.encoder(into: file) else { return false }
    var cursor = 0, copied = 0
    while cursor < endSample, let decoded = decoder.next() {
        let first = max(0, startSample - cursor), last = min(decoded.count, endSample - cursor)
        if first < last {
            guard encoder.write(Array(decoded[first ..< last])) else { return false }
            copied += last - first
        }
        cursor += decoded.count
    }
    guard !decoder.isFailed, copied == endSample - startSample, encoder.finish(), (try? Data(contentsOf: outputURL)) == file.data else { return false }
    succeeded = true
    return true
}
