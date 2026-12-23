import Foundation
import CoreMedia
import AudioToolbox
import MediaDecodeXPC
import TelegramMediaPlayer

public extension MediaTrackFrame {
    var positionSeconds: Double { position.seconds }
    var endSeconds: Double { CMTimeAdd(position, duration).seconds }
    var durationSeconds: Double { duration.seconds }

    func positionOrder(to time: CMTime) -> Int32 {
        CMTimeCompare(position, time)
    }
}

private let isolatedAudioFormat = makeIsolatedAudioFormat()

private func makeIsolatedAudioFormat() -> CMAudioFormatDescription? {
    var description = AudioStreamBasicDescription(mSampleRate: 44100, mFormatID: kAudioFormatLinearPCM, mFormatFlags: kAudioFormatFlagIsSignedInteger | kAudioFormatFlagIsPacked, mBytesPerPacket: 4, mFramesPerPacket: 1, mBytesPerFrame: 4, mChannelsPerFrame: 2, mBitsPerChannel: 16, mReserved: 0)
    var format: CMAudioFormatDescription?
    guard CMAudioFormatDescriptionCreate(allocator: nil, asbd: &description, layoutSize: 0, layout: nil, magicCookieSize: 0, magicCookie: nil, extensions: nil, formatDescriptionOut: &format) == noErr else { return nil }
    return format
}

public func isolatedMediaAudioTrackFrame(_ frame: MediaDecodeAudioFrame, reset: Bool) -> MediaTrackFrame? {
    guard !frame.data.isEmpty, frame.sampleCount > 0, frame.sampleRate == 44100, frame.channels == 2, let format = isolatedAudioFormat ?? makeIsolatedAudioFormat() else { return nil }
    var block: CMBlockBuffer?
    guard CMBlockBufferCreateWithMemoryBlock(allocator: nil, memoryBlock: nil, blockLength: frame.data.count, blockAllocator: nil, customBlockSource: nil, offsetToData: 0, dataLength: frame.data.count, flags: 0, blockBufferOut: &block) == noErr, let block else { return nil }
    let status = frame.data.withUnsafeBytes { bytes in
        CMBlockBufferReplaceDataBytes(with: bytes.baseAddress!, blockBuffer: block, offsetIntoDestination: 0, dataLength: bytes.count)
    }
    var sample: CMSampleBuffer?
    guard status == noErr, CMAudioSampleBufferCreateReadyWithPacketDescriptions(allocator: nil, dataBuffer: block, formatDescription: format, sampleCount: frame.sampleCount, presentationTimeStamp: frame.pts, packetDescriptions: nil, sampleBufferOut: &sample) == noErr, let sample else { return nil }
    return MediaTrackFrame(type: .audio, sampleBuffer: sample, resetDecoder: reset, decoded: true)
}
