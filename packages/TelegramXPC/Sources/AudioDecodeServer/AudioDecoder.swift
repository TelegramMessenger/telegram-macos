import AudioDecodeCore
import AudioDecodeNative
import AudioToolbox
import Foundation
import LoomAudioPayload

public enum AudioDecoder {
    static let allowedFormats: Set<AudioFormatID> = [
        kAudioFormatLinearPCM, kAudioFormatMPEG4AAC, kAudioFormatMPEG4AAC_HE, kAudioFormatMPEG4AAC_HE_V2, kAudioFormatAppleLossless,
    ]
    static let chunkFrames = 4096
    static let maxInputChannels: UInt32 = 8
    static let inputRates: ClosedRange<Double> = 8000...192_000

    static func typeHint(_ container: LoomAudioContainer) -> AudioFileTypeID {
        switch container {
        case .wav: return kAudioFileWAVEType
        case .caf: return kAudioFileCAFType
        case .m4a: return kAudioFileM4AType
        case .aac: return kAudioFileAAC_ADTSType
        }
    }

    static func accepts(_ type: AudioFileTypeID, for container: LoomAudioContainer) -> Bool {
        switch container {
        case .wav: return type == kAudioFileWAVEType
        case .caf: return type == kAudioFileCAFType
        case .m4a: return type == kAudioFileM4AType || type == kAudioFileMPEG4Type
        case .aac: return type == kAudioFileAAC_ADTSType
        }
    }

    public static func decode(_ data: Data, fileExtension: String, limits: LoomAudioLimits = AudioDecodeServiceInterface.limits) throws -> LoomAudioPayload {
        guard fileExtension.utf8.count <= 8, let container = LoomAudioContainer(fileExtension: fileExtension) else { throw AudioDecodeFailure.unsupported }
        guard !data.isEmpty, data.count <= limits.maxFileBytes else { throw AudioDecodeFailure.tooLarge }
        guard LoomAudioContainer.matches(data, fileExtension: fileExtension) else { throw AudioDecodeFailure.unsupported }
        let source = data as CFData
        return try withExtendedLifetime(source) {
            var file: AudioFileID?
            let status = ADAudioFileOpenData(source, typeHint(container), &file)
            guard status == noErr, let file else { throw AudioDecodeFailure.malformed }
            defer { AudioFileClose(file) }
            return try decode(file, container: container, limits: limits)
        }
    }

    static func property<T>(_ file: AudioFileID, _ id: AudioFilePropertyID, _ initial: T) -> T? {
        var value = initial
        var size = UInt32(MemoryLayout<T>.size)
        guard AudioFileGetProperty(file, id, &size, &value) == noErr, size == UInt32(MemoryLayout<T>.size) else { return nil }
        return value
    }

    static func decode(_ file: AudioFileID, container: LoomAudioContainer, limits: LoomAudioLimits) throws -> LoomAudioPayload {
        guard let type = property(file, kAudioFilePropertyFileFormat, AudioFileTypeID(0)), accepts(type, for: container) else {
            throw AudioDecodeFailure.unsupported
        }
        guard let format = property(file, kAudioFilePropertyDataFormat, AudioStreamBasicDescription()) else { throw AudioDecodeFailure.malformed }
        guard allowedFormats.contains(format.mFormatID) else { throw AudioDecodeFailure.unsupported }
        guard format.mSampleRate.isFinite, inputRates.contains(format.mSampleRate),
              (1...maxInputChannels).contains(format.mChannelsPerFrame) else { throw AudioDecodeFailure.malformed }
        if format.mFormatID == kAudioFormatLinearPCM {
            guard [8, 16, 24, 32, 64].contains(format.mBitsPerChannel), format.mFramesPerPacket == 1 else { throw AudioDecodeFailure.unsupported }
        }
        var estimatedSeconds: Double?
        if let packets = property(file, kAudioFilePropertyAudioDataPacketCount, UInt64(0)), format.mFramesPerPacket > 0 {
            let seconds = Double(packets) * Double(format.mFramesPerPacket) / format.mSampleRate
            guard seconds <= limits.maxSeconds + 1 else { throw AudioDecodeFailure.tooLong }
            estimatedSeconds = seconds
        } else if let estimate = property(file, kAudioFilePropertyEstimatedDuration, Float64(0)), estimate.isFinite {
            guard estimate <= limits.maxSeconds + 1 else { throw AudioDecodeFailure.tooLong }
            estimatedSeconds = estimate
        }
        let outRate = min(Double(limits.maxSampleRate), max(Double(limits.minSampleRate), format.mSampleRate.rounded()))
        let channels = Int(min(UInt32(limits.maxChannels), format.mChannelsPerFrame))
        var reader: ExtAudioFileRef?
        guard ExtAudioFileWrapAudioFileID(file, false, &reader) == noErr, let reader else { throw AudioDecodeFailure.malformed }
        defer { ExtAudioFileDispose(reader) }
        var client = AudioStreamBasicDescription(
            mSampleRate: outRate, mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked | kAudioFormatFlagIsNonInterleaved,
            mBytesPerPacket: 4, mFramesPerPacket: 1, mBytesPerFrame: 4, mChannelsPerFrame: UInt32(channels), mBitsPerChannel: 32, mReserved: 0)
        guard ExtAudioFileSetProperty(reader, kExtAudioFileProperty_ClientDataFormat, UInt32(MemoryLayout<AudioStreamBasicDescription>.size), &client) == noErr else {
            throw AudioDecodeFailure.unsupported
        }
        let maxFrames = min(limits.maxFrames(sampleRate: Int(outRate)), (limits.maxPayloadBytes - LoomAudioPayload.headerSize) / (4 * channels))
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
            var frames: UInt32 = 0
            var smallestPlaneBytes: UInt32 = 0
            let status = ADExtAudioFileReadPlanes(reader, UInt32(channels), UInt32(chunkFrames), &chunk, chunk.count, &frames, &smallestPlaneBytes)
            guard status == noErr else { throw AudioDecodeFailure.malformed }
            if frames == 0 { break }
            guard Int(frames) <= chunkFrames else { throw AudioDecodeFailure.malformed }
            total += Int(frames)
            guard total <= maxFrames else { throw AudioDecodeFailure.tooLong }
            guard Int(smallestPlaneBytes) >= Int(frames) * MemoryLayout<Float>.stride else { throw AudioDecodeFailure.malformed }
            for c in 0..<channels {
                let start = c * chunkFrames
                planes[c].append(contentsOf: chunk[start ..< start + Int(frames)])
            }
        }
        guard total > 0, planes.allSatisfy({ $0.count == total }) else { throw AudioDecodeFailure.malformed }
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
            samples.reserveCapacity(total * channels)
            for c in 0..<channels {
                let plane = planes[c]
                planes[c] = []
                for s in plane { samples.append(s.isFinite ? min(limit, max(-limit, s)) : 0) }
            }
        }
        let payload = LoomAudioPayload(sampleRate: Int(outRate), channels: channels, frames: total, samples: samples)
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
