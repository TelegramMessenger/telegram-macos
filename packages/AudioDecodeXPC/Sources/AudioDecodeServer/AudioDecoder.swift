import AudioDecodeCore
import AudioToolbox
import Foundation
import LoomAudioPayload

public enum AudioDecoder {
    public static let allowedFormats: Set<AudioFormatID> = [
        kAudioFormatLinearPCM, kAudioFormatMPEG4AAC, kAudioFormatMPEG4AAC_HE, kAudioFormatMPEG4AAC_HE_V2, kAudioFormatAppleLossless,
    ]
    static let chunkFrames = 4096
    static let maxInputChannels: UInt32 = 8
    static let inputRates: ClosedRange<Double> = 8000...192_000

    final class Source {
        let bytes: UnsafeMutableRawBufferPointer

        init(_ data: Data) {
            bytes = .allocate(byteCount: max(1, data.count), alignment: 16)
            _ = data.copyBytes(to: bytes)
        }

        var count: Int64 { Int64(bytes.count) }

        deinit { bytes.deallocate() }
    }

    static let read: AudioFile_ReadProc = { client, position, requested, buffer, actual in
        let source = Unmanaged<Source>.fromOpaque(client).takeUnretainedValue()
        guard position >= 0, position < source.count else {
            actual.pointee = 0
            return kAudioFileEndOfFileError
        }
        let available = Int(source.count - position)
        let n = min(Int(requested), available)
        memcpy(buffer, source.bytes.baseAddress!.advanced(by: Int(position)), n)
        actual.pointee = UInt32(n)
        return noErr
    }

    static let size: AudioFile_GetSizeProc = { client in
        Unmanaged<Source>.fromOpaque(client).takeUnretainedValue().count
    }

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
        let source = Source(data)
        return try withExtendedLifetime(source) {
            var file: AudioFileID?
            let status = AudioFileOpenWithCallbacks(Unmanaged.passUnretained(source).toOpaque(), read, nil, size, nil, typeHint(container), &file)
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
        if let packets = property(file, kAudioFilePropertyAudioDataPacketCount, UInt64(0)), format.mFramesPerPacket > 0 {
            let seconds = Double(packets) * Double(format.mFramesPerPacket) / format.mSampleRate
            guard seconds <= limits.maxSeconds + 1 else { throw AudioDecodeFailure.tooLong }
        } else if let estimate = property(file, kAudioFilePropertyEstimatedDuration, Float64(0)), estimate.isFinite {
            guard estimate <= limits.maxSeconds + 1 else { throw AudioDecodeFailure.tooLong }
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
        var planes = [[Float]](repeating: [], count: channels)
        let scratch = UnsafeMutablePointer<Float>.allocate(capacity: chunkFrames * channels)
        defer { scratch.deallocate() }
        let list = AudioBufferList.allocate(maximumBuffers: channels)
        defer { free(list.unsafeMutablePointer) }
        var total = 0
        while true {
            for c in 0..<channels {
                list[c] = AudioBuffer(mNumberChannels: 1, mDataByteSize: UInt32(chunkFrames * 4), mData: UnsafeMutableRawPointer(scratch + c * chunkFrames))
            }
            var frames = UInt32(chunkFrames)
            let status = ExtAudioFileRead(reader, &frames, list.unsafeMutablePointer)
            guard status == noErr else { throw AudioDecodeFailure.malformed }
            if frames == 0 { break }
            guard Int(frames) <= chunkFrames else { throw AudioDecodeFailure.malformed }
            total += Int(frames)
            guard total <= maxFrames else { throw AudioDecodeFailure.tooLong }
            for c in 0..<channels {
                guard Int(list[c].mDataByteSize) >= Int(frames) * 4 else { throw AudioDecodeFailure.malformed }
                planes[c].append(contentsOf: UnsafeBufferPointer(start: scratch + c * chunkFrames, count: Int(frames)))
            }
        }
        guard total > 0, planes.allSatisfy({ $0.count == total }) else { throw AudioDecodeFailure.malformed }
        var samples = [Float]()
        samples.reserveCapacity(total * channels)
        let limit = LoomAudioPayload.maxAmplitude
        for plane in planes {
            for s in plane { samples.append(s.isFinite ? min(limit, max(-limit, s)) : 0) }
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
