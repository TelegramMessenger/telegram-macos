import AudioDecodeCore
import AudioDecodeHelperCore
import AudioDecodeNative
import AudioToolbox
import Foundation
import LoomAudioPayload

public enum AudioDecoder {
    static let allowedFormats: Set<AudioFormatID> = [
        kAudioFormatLinearPCM, kAudioFormatMPEG4AAC, kAudioFormatMPEG4AAC_HE, kAudioFormatMPEG4AAC_HE_V2, kAudioFormatAppleLossless,
    ]
    static let chunkFrames = 4096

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
        let container = try AudioDecodePolicy.container(data, fileExtension: fileExtension, limits: limits)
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
        try AudioDecodePolicy.checkInput(sampleRate: format.mSampleRate, channels: format.mChannelsPerFrame)
        if format.mFormatID == kAudioFormatLinearPCM {
            try AudioDecodePolicy.checkPCM(bits: format.mBitsPerChannel)
            guard format.mFramesPerPacket == 1 else { throw AudioDecodeFailure.unsupported }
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
        return try AudioDecodePolicy.payload(sampleRate: Int(outRate), frames: total, planes: &planes, limits: limits)
    }
}
