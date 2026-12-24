import Foundation
import LoomAudioPayload

extension PortableAudioDecoder {
    static func decodeCompressed(_ data: Data, _ container: LoomAudioContainer, limits: LoomAudioLimits) throws -> LoomAudioPayload {
        try AudioContainerFacts.read(data, as: container)?.check(limits: limits)
        let decoded: LoomAudioPayload
        do {
            decoded = try LoomAudioPayload.decodeFile(data, limits: limits)
        } catch LoomAudioPayloadError.limitExceeded {
            throw AudioDecodeFailure.tooLong
        } catch {
            throw AudioDecodeFailure.malformed
        }
        var planes = (0..<decoded.channels).map { Array(decoded.channel($0)) }
        return try AudioDecodePolicy.payload(sampleRate: decoded.sampleRate, frames: decoded.frames, planes: &planes, limits: limits)
    }
}
