import Foundation
import MediaDecodeSession
import MediaDecodeValidation
import MediaDecodeXPC
import TelegramRust

final class MediaEncodeHelperStreams {
    private let admission = MediaDecodeStreamBudget(maximum: 12)
    private let streams = MediaDecodeStreamTable<MediaEncodeHelperStream>()

    func open(_ id: Int64, _ format: MediaEncodeFormat, budget: MediaDecodeSurfaceBudget, isCancelled: () -> Bool) -> MediaDecodeAnswer {
        guard admission.reserve() else { return MediaDecodeAnswer(.busy) }
        let stream = MediaEncodeHelperStream(format, stream: id, budget: budget)
        guard streams.insert(stream, for: id) else {
            admission.release()
            return MediaDecodeAnswer(.rejected)
        }
        let answer = stream.open { !isCancelled() && self.streams.stream(id) === stream }
        if answer.reply.status != .encoded || isCancelled() { close(id, matching: stream) }
        return answer
    }

    func with(_ id: Int64, _ body: (MediaEncodeHelperStream) -> MediaDecodeAnswer) -> MediaDecodeAnswer { streams.with(id, body) }

    func close(_ id: Int64, matching expected: MediaEncodeHelperStream? = nil) {
        guard let stream = streams.remove(id, matching: expected) else { return }
        stream.close()
        admission.release()
    }
}

final class MediaEncodeHelperStream: MediaDecodeManagedStream {
    private let format: MediaEncodeFormat
    private let budget: MediaDecodeSurfaceBudget
    private let owner: UUID
    private let lock = NSLock()
    private var encoder: OpaquePointer?

    init(_ format: MediaEncodeFormat, stream: Int64, budget: MediaDecodeSurfaceBudget) {
        owner = .mediaDecodeOwner(UInt64(bitPattern: stream), encoder: true)
        (self.format, self.budget) = (format, budget)
    }

    func open(if allowed: () -> Bool = { true }) -> MediaDecodeAnswer {
        lock.withLock {
            guard allowed() else { return .init(.rejected) }
            switch format {
            case let .pictures(format):
                let pixels = Int64(format.width) * Int64(format.height), threaded = MDEncoderThreadedBytes(pixels, Int64(budget.maximumBytes))
                let choices = (threaded > 0 ? [(4, Int(threaded))] : []) + [(1, Int(MDEncoderLeastBytes(pixels)))]
                guard let (threads, _) = choices.first(where: { budget.reserveWorking(owner: owner, bytes: $0.1) }) else {
                    return .init(MediaDecodeReply(.busy, values: budget.requestRoom(forExport: true) ? [] : [1]))
                }
                var settings = MDPictureEncoding(width: format.width, height: format.height, frameRate: format.thousandthsOfFrameRate, frameRateBase: 1000, keyFrameInterval: format.keyFrameInterval,
                                                 timescale: format.timescale, bitRate: format.bitRate, threads: Int32(threads), isBT601: format.isBT601, isFullRange: format.isFullRange)
                encoder = MDEncoderOpenPictures(&settings)
            case let .sounds(format):
                guard budget.reserveWorking(owner: owner, bytes: 3 << 20) else { return .init(.busy) }
                var settings = MDSoundEncoding(inputRate: format.inputRate, inputChannels: format.inputChannels, rate: format.rate, channels: format.channels, bitRate: format.bitRate)
                encoder = MDEncoderOpenSounds(&settings)
            }
            guard let encoder else { return .init(.rejected) }
            budget.materializeWorking(owner: owner)
            guard case .pictures = format else { return .init(MediaDecodeReply(packets: [])) }
            let header = bytes(MDEncoderHeaderSize(encoder)) { MDEncoderCopyHeader(encoder, &$0, $0.count) }
            guard !header.isEmpty, let configuration = telegram_h264_configuration(0, header, header.count).bytes else {
                return .init(.rejected)
            }
            return .init(MediaDecodeReply(packets: [MediaEncodePacket(data: Data(configuration))]))
        }
    }

    func write(_ bytes: Data, time: Int64) -> MediaDecodeAnswer {
        lock.withLock {
            guard let encoder else { return .init(.rejected) }
            switch format {
            case let .pictures(format): guard bytes.count == format.byteCount, MDEncoderWritePicture(encoder, Array(bytes), Int64(bytes.count), time) else { return .init(.rejected) }
            case let .sounds(format):
                let frame = Int(format.inputChannels) * MemoryLayout<Float>.size
                guard bytes.count % frame == 0, MDEncoderWriteSound(encoder, Array(bytes), Int32(bytes.count / frame)) else { return .init(.rejected) }
            }
            return packets(encoder)
        }
    }

    func finish() -> MediaDecodeAnswer {
        lock.withLock {
            guard let encoder, MDEncoderFinish(encoder) else { return .init(.rejected) }
            return packets(encoder)
        }
    }

    func close() {
        lock.withLock {
            MDEncoderClose(encoder)
            encoder = nil
            budget.releaseWorking(owner: owner)
        }
    }

    private func bytes(_ count: Int32, _ copy: (inout [UInt8]) -> Bool) -> [UInt8] {
        guard count > 0 else { return [] }
        var bytes = [UInt8](repeating: 0, count: Int(count))
        return copy(&bytes) ? bytes : []
    }

    private func packets(_ encoder: OpaquePointer) -> MediaDecodeAnswer {
        var packets: [MediaEncodePacket] = [], time: Int64 = 0, isKeyFrame = false
        while true {
            let count = MDEncoderRead(encoder, &time, &isKeyFrame)
            guard count >= 0 else { return .init(.rejected) }
            guard count > 0 else { return .init(MediaDecodeReply(packets: packets)) }
            var packet = bytes(count) { MDEncoderCopyPacket(encoder, &$0, $0.count) }
            if case .pictures = format {
                if !packet.isEmpty {
                    guard let sample = telegram_h264_sample(0, packet, packet.count).bytes else { return .init(.rejected) }
                    packet = sample
                }
                packets.append(MediaEncodePacket(data: Data(packet), time: time, isKeyFrame: isKeyFrame))
            } else {
                packets.append(MediaEncodePacket(data: Data(packet), time: time))
            }
        }
    }
}
