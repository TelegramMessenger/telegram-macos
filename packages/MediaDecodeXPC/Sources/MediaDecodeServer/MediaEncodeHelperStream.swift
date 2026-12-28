import Foundation
import MediaDecodeSession
import MediaDecodeValidation
import MediaDecodeXPC

final class MediaEncodeHelperStreams {
    private let admission = MediaDecodeStreamBudget(maximum: 8)
    private let streams = MediaDecodeStreamTable<MediaEncodeHelperStream>()

    func open(_ id: Int64, _ format: MediaEncodeFormat, budget: MediaDecodeSurfaceBudget) -> MediaDecodeAnswer {
        guard admission.reserve() else { return MediaDecodeAnswer(.busy) }
        let stream = MediaEncodeHelperStream(format, stream: id, budget: budget)
        guard streams.insert(stream, for: id) else {
            admission.release()
            return MediaDecodeAnswer(.rejected)
        }
        let answer = stream.open()
        if answer.reply.status != .encoded { close(id) }
        return answer
    }

    func with(_ id: Int64, _ body: (MediaEncodeHelperStream) -> MediaDecodeAnswer) -> MediaDecodeAnswer { streams.with(id, body) }

    func close(_ id: Int64) {
        guard let stream = streams.remove(id) else { return }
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

    func open() -> MediaDecodeAnswer {
        lock.withLock {
            guard budget.reserveWorking(owner: owner, bytes: workingBytes) else { return .init(.busy) }
            switch format {
            case let .pictures(format):
                var settings = MDPictureEncoding(width: format.width, height: format.height, frameRate: format.thousandthsOfFrameRate, frameRateBase: 1000, keyFrameInterval: format.keyFrameInterval,
                                                 timescale: format.timescale, bitRate: format.bitRate, isBT601: format.isBT601, isFullRange: format.isFullRange)
                encoder = MDEncoderOpenPictures(&settings)
            case let .sounds(format):
                var settings = MDSoundEncoding(inputRate: format.inputRate, inputChannels: format.inputChannels, rate: format.rate, channels: format.channels, bitRate: format.bitRate)
                encoder = MDEncoderOpenSounds(&settings)
            }
            guard let encoder else { return .init(.rejected) }
            budget.materializeWorking(owner: owner)
            guard case .pictures = format else { return .init(MediaDecodeReply(packets: [])) }
            guard let header = H264Units(bytes(MDEncoderHeaderSize(encoder)) { MDEncoderCopyHeader(encoder, &$0, $0.count) }).decoderConfiguration else { return .init(.rejected) }
            return .init(MediaDecodeReply(packets: [MediaEncodePacket(data: header)]))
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

    private var workingBytes: Int {
        guard case let .pictures(format) = format else { return 8 << 20 }
        return format.byteCount * 16 + (8 << 20)
    }

    private func bytes(_ count: Int32, _ copy: (inout [UInt8]) -> Bool) -> Data {
        guard count > 0 else { return Data() }
        var bytes = [UInt8](repeating: 0, count: Int(count))
        return copy(&bytes) ? Data(bytes) : Data()
    }

    private func packets(_ encoder: OpaquePointer) -> MediaDecodeAnswer {
        var packets: [MediaEncodePacket] = [], time: Int64 = 0, isKeyFrame = false
        while true {
            let count = MDEncoderRead(encoder, &time, &isKeyFrame)
            guard count >= 0 else { return .init(.rejected) }
            guard count > 0 else { return .init(MediaDecodeReply(packets: packets)) }
            let data = bytes(count) { MDEncoderCopyPacket(encoder, &$0, $0.count) }
            if case .pictures = format {
                guard let sample = H264Units(data).sample else { return .init(.rejected) }
                packets.append(MediaEncodePacket(data: sample, time: time, isKeyFrame: isKeyFrame))
            } else { packets.append(MediaEncodePacket(data: data, time: time)) }
        }
    }
}
