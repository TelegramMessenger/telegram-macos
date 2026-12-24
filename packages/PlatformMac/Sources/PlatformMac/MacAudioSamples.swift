import CoreMedia
import AudioToolbox
import PlatformServices

extension MacPlatform: PlatformAudioSamples {
    public func makeAudioSample<Time, Sample: AnyObject>(pcm: Data, sampleCount: Int, position: Time, as type: Sample.Type) -> Sample? {
        guard type == CMSampleBuffer.self, !pcm.isEmpty, sampleCount > 0, pcm.count / 4 == sampleCount, pcm.count % 4 == 0,
              let position = coreMediaTime(position),
              let format = isolatedAudioFormat ?? makeIsolatedAudioFormat() else { return nil }
        var block: CMBlockBuffer?
        guard CMBlockBufferCreateWithMemoryBlock(allocator: nil, memoryBlock: nil, blockLength: pcm.count, blockAllocator: nil, customBlockSource: nil, offsetToData: 0, dataLength: pcm.count, flags: 0, blockBufferOut: &block) == noErr, let block else { return nil }
        let status = pcm.withUnsafeBytes { bytes in
            CMBlockBufferReplaceDataBytes(with: bytes.baseAddress!, blockBuffer: block, offsetIntoDestination: 0, dataLength: bytes.count)
        }
        var sample: CMSampleBuffer?
        guard status == noErr, CMAudioSampleBufferCreateReadyWithPacketDescriptions(allocator: nil, dataBuffer: block, formatDescription: format, sampleCount: sampleCount, presentationTimeStamp: position, packetDescriptions: nil, sampleBufferOut: &sample) == noErr else { return nil }
        return sample as? Sample
    }
}

private let isolatedAudioFormat = makeIsolatedAudioFormat()

private func makeIsolatedAudioFormat() -> CMAudioFormatDescription? {
    var description = AudioStreamBasicDescription(mSampleRate: 44100, mFormatID: kAudioFormatLinearPCM, mFormatFlags: kAudioFormatFlagIsSignedInteger | kAudioFormatFlagIsPacked, mBytesPerPacket: 4, mFramesPerPacket: 1, mBytesPerFrame: 4, mChannelsPerFrame: 2, mBitsPerChannel: 16, mReserved: 0)
    var format: CMAudioFormatDescription?
    guard CMAudioFormatDescriptionCreate(allocator: nil, asbd: &description, layoutSize: 0, layout: nil, magicCookieSize: 0, magicCookie: nil, extensions: nil, formatDescriptionOut: &format) == noErr else { return nil }
    return format
}
