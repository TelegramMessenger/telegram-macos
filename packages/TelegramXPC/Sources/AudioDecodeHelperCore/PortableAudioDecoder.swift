import Foundation
import LoomAudioPayload

public enum PortableAudioDecoder {
    public static func decode(_ data: Data, fileExtension: String, limits: LoomAudioLimits = .plugin) throws -> LoomAudioPayload {
        guard try AudioDecodePolicy.container(data, fileExtension: fileExtension, limits: limits) == .wav else {
            return try decodeCompressed(data, limits: limits)
        }
        let encoded = try WAVBridge.encoded(data, limits: limits)
        do {
            return try LoomAudioPayload.decode(encoded, limits: limits)
        } catch LoomAudioPayloadError.limitExceeded {
            throw AudioDecodeFailure.tooLong
        } catch {
            throw AudioDecodeFailure.malformed
        }
    }

    public static func encoded(_ data: Data, fileExtension: String, limits: LoomAudioLimits = .plugin) throws -> Data {
        guard try AudioDecodePolicy.container(data, fileExtension: fileExtension, limits: limits) == .wav else {
            return try decodeCompressed(data, limits: limits).encoded()
        }
        return try WAVBridge.encoded(data, limits: limits)
    }
}
