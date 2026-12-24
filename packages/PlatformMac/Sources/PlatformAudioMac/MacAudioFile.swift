import AudioDecodeNative
import Foundation

public final class MacAudioFile {
    public enum Kind {
        case wav, caf, m4a, aac

        fileprivate init?(_ type: AudioFileTypeID) {
            switch type {
            case kAudioFileWAVEType: self = .wav
            case kAudioFileCAFType: self = .caf
            case kAudioFileM4AType, kAudioFileMPEG4Type: self = .m4a
            case kAudioFileAAC_ADTSType: self = .aac
            default: return nil
            }
        }

        fileprivate var typeHint: AudioFileTypeID {
            switch self {
            case .wav: return kAudioFileWAVEType
            case .caf: return kAudioFileCAFType
            case .m4a: return kAudioFileM4AType
            case .aac: return kAudioFileAAC_ADTSType
            }
        }
    }

    public enum Codec {
        case linearPCM, aac, appleLossless

        fileprivate init?(_ format: AudioFormatID) {
            switch format {
            case kAudioFormatLinearPCM: self = .linearPCM
            case kAudioFormatMPEG4AAC, kAudioFormatMPEG4AAC_HE, kAudioFormatMPEG4AAC_HE_V2: self = .aac
            case kAudioFormatAppleLossless: self = .appleLossless
            default: return nil
            }
        }
    }

    public struct Format {
        public let codec: Codec?
        public let sampleRate: Double
        public let channels: UInt32
        public let bitsPerChannel: UInt32
        public let framesPerPacket: UInt32
    }

    private let source: CFData
    fileprivate let file: AudioFileID

    public init?(_ data: Data, kind: Kind) {
        let source = data as CFData
        var file: AudioFileID?
        guard ADAudioFileOpenData(source, kind.typeHint, &file) == noErr, let file else { return nil }
        self.source = source
        self.file = file
    }

    deinit { AudioFileClose(file) }

    public var kind: Kind? { property(kAudioFilePropertyFileFormat, AudioFileTypeID(0)).flatMap(Kind.init) }

    public var format: Format? {
        property(kAudioFilePropertyDataFormat, AudioStreamBasicDescription()).map {
            Format(codec: Codec($0.mFormatID), sampleRate: $0.mSampleRate, channels: $0.mChannelsPerFrame, bitsPerChannel: $0.mBitsPerChannel, framesPerPacket: $0.mFramesPerPacket)
        }
    }

    public var packetCount: UInt64? { property(kAudioFilePropertyAudioDataPacketCount, 0) }
    public var estimatedDuration: Double? { property(kAudioFilePropertyEstimatedDuration, 0) }

    private func property<T>(_ id: AudioFilePropertyID, _ initial: T) -> T? {
        var value = initial
        var size = UInt32(MemoryLayout<T>.size)
        guard AudioFileGetProperty(file, id, &size, &value) == noErr, size == UInt32(MemoryLayout<T>.size) else { return nil }
        return value
    }
}

public final class MacAudioReader {
    private let source: MacAudioFile
    private let reader: ExtAudioFileRef

    public init?(_ source: MacAudioFile) {
        var reader: ExtAudioFileRef?
        guard ExtAudioFileWrapAudioFileID(source.file, false, &reader) == noErr, let reader else { return nil }
        self.source = source
        self.reader = reader
    }

    deinit { ExtAudioFileDispose(reader) }

    public func setOutput(sampleRate: Double, channels: Int) -> Bool {
        var client = AudioStreamBasicDescription(
            mSampleRate: sampleRate, mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked | kAudioFormatFlagIsNonInterleaved,
            mBytesPerPacket: 4, mFramesPerPacket: 1, mBytesPerFrame: 4, mChannelsPerFrame: UInt32(channels), mBitsPerChannel: 32, mReserved: 0)
        return ExtAudioFileSetProperty(reader, kExtAudioFileProperty_ClientDataFormat, UInt32(MemoryLayout<AudioStreamBasicDescription>.size), &client) == noErr
    }

    public func read(_ planes: inout [Float], channels: Int, capacity: Int) -> (frames: Int, smallestPlaneBytes: Int)? {
        var frames: UInt32 = 0
        var smallestPlaneBytes: UInt32 = 0
        guard ADExtAudioFileReadPlanes(reader, UInt32(channels), UInt32(capacity), &planes, planes.count, &frames, &smallestPlaneBytes) == noErr else { return nil }
        return (Int(frames), Int(smallestPlaneBytes))
    }
}
