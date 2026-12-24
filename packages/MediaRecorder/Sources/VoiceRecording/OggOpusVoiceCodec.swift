import Foundation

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

public struct OggOpusVoiceCodec: VoiceCodec {
    private let packets: OpusPacketCodec
    private let serial: () -> UInt32

    public init(packets: OpusPacketCodec) {
        self.init(packets: packets, serial: { UInt32.random(in: .min ... .max) })
    }

    init(packets: OpusPacketCodec, serial: @escaping () -> UInt32) {
        self.packets = packets
        self.serial = serial
    }

    public func encoder(into file: VoiceFile) -> VoiceEncoder? {
        packets.makeEncoder().flatMap { OggOpusVoiceEncoder($0, version: packets.version, serial: serial(), file: file) }
    }

    public func encoder(continuing file: VoiceFile) -> VoiceEncoder? {
        if file.data.isEmpty { return encoder(into: file) }
        guard let reader = OggOpusVoiceDecoder(file.data, packets: packets), let encoder = packets.makeEncoder(),
            let writer = OggOpusVoiceEncoder(encoder, version: packets.version, serial: serial(), file: file, isReplacing: true) else { return nil }
        while let samples = reader.next() {
            guard writer.write(samples) else { return nil }
        }
        guard reader.isAtEnd else { return nil }
        writer.flush()
        return writer
    }

    public func decoder(path: String) -> VoiceDecoder? {
        FileManager.default.contents(atPath: path).flatMap { OggOpusVoiceDecoder($0, packets: packets) }
    }
}

private final class OggOpusVoiceEncoder: VoiceEncoder {
    private let encoder: OpusPacketEncoder
    private let file: VoiceFile
    private var pages: OggPageWriter
    private let skipped: Int64
    private var replacement: Data?
    private var isReplacementReady = false
    private var samples: [Int16] = []
    private var packet: [UInt8]?
    private var (total, encoded) = (Int64(0), Int64(0))
    private var (isFinished, isFailed) = (false, false)

    init?(_ encoder: OpusPacketEncoder, version: String, serial: UInt32, file: VoiceFile, isReplacing: Bool = false) {
        guard let skipped = UInt16(exactly: encoder.lookahead) else { return nil }
        self.encoder = encoder
        self.file = file
        self.skipped = Int64(skipped)
        self.pages = OggPageWriter(serial: serial)
        self.replacement = isReplacing ? Data() : nil
        let version = Array(version.utf8)
        var comments = Array("OpusTags".utf8) + littleEndian(UInt32(version.count)) + version + [0, 0, 0, 0]
        comments += [UInt8](repeating: 0, count: (comments.count + 512 + 255) / 255 * 255 - 1 - comments.count)
        pages.add(Array("OpusHead".utf8) + [1, 1] + littleEndian(skipped) + littleEndian(UInt32(voiceSampleRate)) + [0, 0, 0], position: 0)
        writePages()
        pages.add(comments, position: 0)
        writePages()
    }

    private init(_ encoder: OpusPacketEncoder, copying other: OggOpusVoiceEncoder, into file: VoiceFile) {
        (self.encoder, self.file, pages, skipped, replacement) = (encoder, file, other.pages, other.skipped, nil)
        (samples, packet) = (other.samples, other.packet)
        (total, encoded) = (other.total, other.encoded)
    }

    var duration: Double { Double(total) / Double(voiceSampleRate) }

    private func writePage() {
        let page = Data(pages.nextPage())
        if replacement == nil {
            file.append(page)
        } else {
            replacement?.append(page)
        }
    }

    private func writePages() {
        while !pages.isEmpty { writePage() }
    }

    func write(_ packet: [UInt8]) -> Bool {
        guard packet.count % 2 == 0 else { return false }
        return write(pcm16Samples(packet))
    }

    func write(_ added: [Int16]) -> Bool {
        guard !isFinished, !isFailed, replaceFile() else { return false }
        total += Int64(added.count)
        samples += added
        while samples.count >= voiceFrameSamples {
            guard encode(Array(samples.prefix(voiceFrameSamples))) else { return false }
            samples.removeFirst(voiceFrameSamples)
        }
        return true
    }

    private func encode(_ frame: [Int16]) -> Bool {
        submit(at: encoded)
        packet = encoder.encode(frame)
        encoded += Int64(voiceFrameSamples)
        isFailed = packet == nil
        return !isFailed
    }

    private func submit(at position: Int64, isLast: Bool = false) {
        guard let packet else { return }
        self.packet = nil
        pages.add(packet, position: position, isLast: isLast)
        if isLast || position - pages.position >= Int64(voiceSampleRate) { writePages() }
        while pages.isPageFull { writePage() }
    }

    private func replaceFile() -> Bool {
        guard isReplacementReady, let data = replacement else { return true }
        guard file.replace(with: data) else { return false }
        replacement = nil
        return true
    }

    func flush() {
        submit(at: encoded)
        writePages()
        if replacement != nil { isReplacementReady = true }
    }

    func pause() -> Bool {
        guard !isFailed else { return false }
        if !isFinished { flush() }
        return true
    }

    func resume() -> Bool { !isFinished && !isFailed }

    func finish() -> Bool {
        if isFinished { return true }
        guard !isFailed, replaceFile() else { return false }
        let end = total + skipped
        while encoded < end || !samples.isEmpty {
            let frame = samples + [Int16](repeating: 0, count: voiceFrameSamples - samples.count)
            samples = []
            guard encode(frame) else { return false }
        }
        submit(at: end, isLast: true)
        isFinished = true
        return true
    }

    func finishedCopy(at path: String) -> Bool {
        let copy = VoiceFile(path: path)
        guard copy.replace(with: replacement ?? file.data) else { return false }
        if isFinished { return true }
        return encoder.copy().map { OggOpusVoiceEncoder($0, copying: self, into: copy).finish() } ?? false
    }
}

final class OggOpusVoiceDecoder: VoiceDecoder {
    private let decoder: OpusPacketDecoder
    private var packets: ArraySlice<[UInt8]>
    private var skipped: Int
    private var remaining: Int
    private var held: ArraySlice<Int16> = []
    private var isFailed = false

    init?(_ data: Data, packets codec: OpusPacketCodec) {
        guard let file = OggPackets([UInt8](data)), file.packets.count >= 2, let decoder = codec.makeDecoder() else { return nil }
        let head = file.packets[0]
        guard head.count == 19, head.starts(with: Array("OpusHead".utf8)), head[8] & 0xf0 == 0, head[9] == 1, head[18] == 0,
            file.packets[1].starts(with: Array("OpusTags".utf8)) else { return nil }
        self.decoder = decoder
        self.packets = file.packets.dropFirst(2)
        self.skipped = Int(head[10]) | Int(head[11]) << 8
        self.remaining = max(0, Int(clamping: max(0, file.end)) - skipped)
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

    func read(into buffer: inout [UInt8], samples: Int) -> Int {
        if held.isEmpty { held = next()?[...] ?? [] }
        guard !isFailed, samples <= buffer.count / 2 else { return -1 }
        let part = Array(held.prefix(samples))
        buffer.replaceSubrange(0 ..< part.count * 2, with: recorderPCM16Data(part))
        held = held.dropFirst(part.count)
        return part.count
    }
}
