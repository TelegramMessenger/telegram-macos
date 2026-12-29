import Foundation
import LoomAudioPayload
import TelegramRust

enum WAVBridgeError: Error { case invalidReply }

enum WAVBridge {
    static func encoded(_ data: Data, limits: LoomAudioLimits) throws -> Data {
        let answer = try request(data, limits: limits)
        guard answer.state == TELEGRAM_RUST_DONE, answer.id != 0 else { throw WAVBridgeError.invalidReply }
        guard answer.length == 1 || (answer.length >= 16 && answer.length <= limits.maxPayloadBytes) else {
            _ = loom_bridge_free(answer.id)
            throw WAVBridgeError.invalidReply
        }
        let length = answer.length, whole = length <= 2 << 20
        var dataBuffer = Data(capacity: whole ? 0 : length), offset = 0
        var buffer = [UInt8](repeating: 0, count: whole ? length : 64 << 10)
        while offset < length {
            let count = min(buffer.count, length - offset)
            let word = (0..<8).map { UInt8(truncatingIfNeeded: UInt64(offset) >> ($0 * 8)) }
            guard telegram_wav_pcm_copy(answer.id, word, word.count, &buffer, count) == TELEGRAM_RUST_DONE else {
                _ = loom_bridge_free(answer.id)
                throw WAVBridgeError.invalidReply
            }
            if whole { break }
            dataBuffer.append(contentsOf: buffer.prefix(count))
            offset += count
        }
        _ = loom_bridge_free(answer.id)
        let result = whole ? Data(buffer) : dataBuffer
        if result.count == 1 {
            switch result[result.startIndex] {
            case 1: throw AudioDecodeFailure.unsupported
            case 2: throw AudioDecodeFailure.malformed
            case 3: throw AudioDecodeFailure.tooLarge
            case 4: throw AudioDecodeFailure.tooLong
            default: throw WAVBridgeError.invalidReply
            }
        }
        guard result.starts(with: [84, 71, 65, 49]) else { throw WAVBridgeError.invalidReply }
        return result
    }
    private static func request(_ data: Data, limits: LoomAudioLimits) throws -> TelegramRustAnswer {
        let mode: UInt64 = limits == .plugin ? 0 : 1
        var input: [UInt8] = mode == 0 ? Array(data) : []
        if mode == 1 {
            guard data.count <= Int.max - 48 else { throw AudioDecodeFailure.tooLarge }
            input.reserveCapacity(48 + data.count)
            for value in [UInt64(bitPattern: Int64(limits.maxFileBytes)), limits.maxSeconds.bitPattern, UInt64(bitPattern: Int64(limits.maxPayloadBytes)), UInt64(bitPattern: Int64(limits.minSampleRate)), UInt64(bitPattern: Int64(limits.maxSampleRate)), UInt64(bitPattern: Int64(limits.maxChannels))] {
                for shift in stride(from: 0, to: 64, by: 8) { input.append(UInt8(truncatingIfNeeded: value >> shift)) }
            }
            input.append(contentsOf: data)
        }
        let count = input.count
        if input.isEmpty { input.append(0) }
        return telegram_wav_pcm_decode(mode, input, count)
    }
}
