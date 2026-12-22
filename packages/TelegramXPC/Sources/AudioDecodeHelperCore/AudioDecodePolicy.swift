import AudioDecodeCore
import Foundation
import LoomAudioPayload

public enum AudioDecodePolicy {
    static let maxInputChannels: UInt32 = 8
    static let inputRates: ClosedRange<Double> = 8000...192_000

    public static func container(_ data: Data, fileExtension: String, limits: LoomAudioLimits) throws -> LoomAudioContainer {
        guard fileExtension.utf8.count <= 8, let container = LoomAudioContainer(fileExtension: fileExtension) else { throw AudioDecodeFailure.unsupported }
        guard !data.isEmpty, data.count <= limits.maxFileBytes else { throw AudioDecodeFailure.tooLarge }
        guard LoomAudioContainer.matches(data, fileExtension: fileExtension) else { throw AudioDecodeFailure.unsupported }
        return container
    }

    public static func checkInput(sampleRate: Double, channels: UInt32) throws {
        guard sampleRate.isFinite, inputRates.contains(sampleRate), (1...maxInputChannels).contains(channels) else { throw AudioDecodeFailure.malformed }
    }

    public static func checkPCM(bits: UInt32) throws {
        guard [8, 16, 24, 32, 64].contains(bits) else { throw AudioDecodeFailure.unsupported }
    }

    public static func maxFrames(sampleRate: Int, channels: Int, limits: LoomAudioLimits) -> Int {
        min(limits.maxFrames(sampleRate: sampleRate), (limits.maxPayloadBytes - LoomAudioPayload.headerSize) / (4 * channels))
    }

    public static func payload(sampleRate: Int, frames: Int, planes: inout [[Float]], limits: LoomAudioLimits) throws -> LoomAudioPayload {
        let channels = planes.count
        guard frames > 0, planes.allSatisfy({ $0.count == frames }) else { throw AudioDecodeFailure.malformed }
        let limit = LoomAudioPayload.maxAmplitude
        var samples: [Float]
        if channels == 1 {
            samples = planes.removeFirst()
            for i in 0..<samples.count {
                let s = samples[i]
                samples[i] = s.isFinite ? min(limit, max(-limit, s)) : 0
            }
        } else {
            samples = []
            samples.reserveCapacity(frames * channels)
            for c in 0..<channels {
                let plane = planes[c]
                planes[c] = []
                for s in plane { samples.append(s.isFinite ? min(limit, max(-limit, s)) : 0) }
            }
        }
        let payload = LoomAudioPayload(sampleRate: sampleRate, channels: channels, frames: frames, samples: samples)
        do {
            try payload.validate(limits: limits)
        } catch LoomAudioPayloadError.limitExceeded {
            throw AudioDecodeFailure.tooLong
        } catch {
            throw AudioDecodeFailure.malformed
        }
        return payload
    }
}
