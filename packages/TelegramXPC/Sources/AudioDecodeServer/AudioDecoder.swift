import AudioDecodeHelperCore
import Foundation
import LoomAudioPayload
#if os(macOS)
import PlatformAudioMac
#endif

public enum AudioDecoder {
    #if os(macOS)
    static let chunkFrames = 4096

    static func kind(_ container: LoomAudioContainer) -> MacAudioFile.Kind {
        switch container {
        case .wav: return .wav
        case .caf: return .caf
        case .m4a: return .m4a
        case .aac: return .aac
        }
    }

    public static func decode(_ data: Data, fileExtension: String, limits: LoomAudioLimits = .plugin) throws -> LoomAudioPayload {
        let kind = Self.kind(try AudioDecodePolicy.container(data, fileExtension: fileExtension, limits: limits))
        guard let file = MacAudioFile(data, kind: kind) else { throw AudioDecodeFailure.malformed }
        guard file.kind == kind else { throw AudioDecodeFailure.unsupported }
        guard let format = file.format else { throw AudioDecodeFailure.malformed }
        guard let codec = format.codec else { throw AudioDecodeFailure.unsupported }
        try AudioDecodePolicy.checkInput(sampleRate: format.sampleRate, channels: format.channels)
        if codec == .linearPCM {
            try AudioDecodePolicy.checkPCM(bits: format.bitsPerChannel)
            guard format.framesPerPacket == 1 else { throw AudioDecodeFailure.unsupported }
        }
        var estimatedSeconds: Double?
        if let packets = file.packetCount, format.framesPerPacket > 0 {
            let seconds = Double(packets) * Double(format.framesPerPacket) / format.sampleRate
            guard seconds <= limits.maxSeconds + 1 else { throw AudioDecodeFailure.tooLong }
            estimatedSeconds = seconds
        } else if let estimate = file.estimatedDuration, estimate.isFinite {
            guard estimate <= limits.maxSeconds + 1 else { throw AudioDecodeFailure.tooLong }
            estimatedSeconds = estimate
        }
        let outRate = min(Double(limits.maxSampleRate), max(Double(limits.minSampleRate), format.sampleRate.rounded()))
        let channels = Int(min(UInt32(limits.maxChannels), format.channels))
        guard let reader = MacAudioReader(file) else { throw AudioDecodeFailure.malformed }
        guard reader.setOutput(sampleRate: outRate, channels: channels) else { throw AudioDecodeFailure.unsupported }
        let maxFrames = AudioDecodePolicy.maxFrames(sampleRate: Int(outRate), channels: channels, limits: limits)
        let initialCapacity: Int
        if let seconds = estimatedSeconds, seconds > 0 {
            initialCapacity = min(maxFrames, Int((seconds * outRate).rounded(.up)))
        } else {
            initialCapacity = 0
        }
        var planes = [[Float]](repeating: [], count: channels)
        if initialCapacity > 0 {
            for c in 0..<channels {
                planes[c].reserveCapacity(initialCapacity)
            }
        }
        var chunk = [Float](repeating: 0, count: chunkFrames * channels)
        var total = 0
        while true {
            guard let (frames, smallestPlaneBytes) = reader.read(&chunk, channels: channels, capacity: chunkFrames) else { throw AudioDecodeFailure.malformed }
            if frames == 0 { break }
            guard frames <= chunkFrames else { throw AudioDecodeFailure.malformed }
            total += frames
            guard total <= maxFrames else { throw AudioDecodeFailure.tooLong }
            guard smallestPlaneBytes >= frames * MemoryLayout<Float>.stride else { throw AudioDecodeFailure.malformed }
            for c in 0..<channels {
                let start = c * chunkFrames
                planes[c].append(contentsOf: chunk[start ..< start + frames])
            }
        }
        return try AudioDecodePolicy.payload(sampleRate: Int(outRate), frames: total, planes: &planes, limits: limits)
    }
    #else
    public static func decode(_ data: Data, fileExtension: String, limits: LoomAudioLimits = .plugin) throws -> LoomAudioPayload {
        try PortableAudioDecoder.decode(data, fileExtension: fileExtension, limits: limits)
    }
    #endif
}
