import AudioDecodeHelperCore
import Foundation
#if os(macOS)
import PlatformAudioMac
#endif

public enum AudioDecoder {
    #if os(macOS)
    static let chunkFrames = 4096

    static let maxSeconds = 60.0
    static let kinds: [UInt8: MacAudioFile.Kind] = [5: .wav, 6: .caf, 7: .m4a, 8: .aac]

    public static func decode(_ data: Data, fileExtension: String) throws -> Data {
        guard let kind = kinds[try PortableAudioDecoder.container(data, fileExtension: fileExtension)] else { throw AudioDecodeFailure.noAnswer }
        guard let file = MacAudioFile(data, kind: kind) else { throw AudioDecodeFailure.malformed }
        guard file.kind == kind else { throw AudioDecodeFailure.unsupported }
        guard let format = file.format else { throw AudioDecodeFailure.malformed }
        guard let codec = format.codec else { throw AudioDecodeFailure.unsupported }
        guard format.sampleRate.isFinite, (8000...192_000).contains(format.sampleRate), (1...8).contains(format.channels) else { throw AudioDecodeFailure.malformed }
        if codec == .linearPCM {
            guard [8, 16, 24, 32, 64].contains(format.bitsPerChannel), format.framesPerPacket == 1 else { throw AudioDecodeFailure.unsupported }
        }
        var estimatedSeconds: Double?
        if let packets = file.packetCount, format.framesPerPacket > 0 {
            let seconds = Double(packets) * Double(format.framesPerPacket) / format.sampleRate
            guard seconds <= maxSeconds + 1 else { throw AudioDecodeFailure.tooLong }
            estimatedSeconds = seconds
        } else if let estimate = file.estimatedDuration, estimate.isFinite {
            guard estimate <= maxSeconds + 1 else { throw AudioDecodeFailure.tooLong }
            estimatedSeconds = estimate
        }
        let outRate = min(48000, format.sampleRate.rounded()), channels = Int(min(2, format.channels))
        guard let reader = MacAudioReader(file) else { throw AudioDecodeFailure.malformed }
        guard reader.setOutput(sampleRate: outRate, channels: channels) else { throw AudioDecodeFailure.unsupported }
        let maxFrames = Int(maxSeconds * outRate)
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
        return try PortableAudioDecoder.join(&planes, sampleRate: outRate)
    }
    #else
    public static func decode(_ data: Data, fileExtension: String) throws -> Data {
        try PortableAudioDecoder.decode(data, fileExtension: fileExtension)
    }
    #endif
}
