import AVFoundation
import XCTest
@testable import TelegramMedia

final class VideoSeekTests: XCTestCase {
    func testSeekPrerollBoundariesAndRequirements() throws {
        let start = CMTime(value: 7, timescale: 1)
        for rate: Int32 in [24, 30, 60] {
            let dur = CMTime(value: 1, timescale: rate), end = CMTimeAdd(start, dur).seconds
            let sample = try makeTestVideoSampleBuffer(start: start, duration: dur)
            for (before, video, exp) in [(nil, true, false), (start.seconds, true, false), (start.seconds + 0.001, true, false), (end.nextDown, true, false), (end, true, true), (end + 0.001, true, true), (start.seconds + 0.001, false, true)] as [(Double?, Bool, Bool)] {
                XCTAssertEqual(ChunkMediaPlayerV2.isPreroll(sample, before: before, seekingVideo: video), exp)
            }
        }
        XCTAssertTrue(ChunkMediaPlayerV2.isPreroll(try makeTestVideoSampleBuffer(duration: .invalid), before: 0.001, seekingVideo: true))
        var timing = CMSampleTimingInfo(duration: CMTime(value: 1, timescale: 30), presentationTimeStamp: .zero, decodeTimeStamp: .invalid)
        var empty: CMSampleBuffer?
        XCTAssertEqual(CMSampleBufferCreate(allocator: nil, dataBuffer: nil, dataReady: true, makeDataReadyCallback: nil, refcon: nil, formatDescription: nil, sampleCount: 1, sampleTimingEntryCount: 1, sampleTimingArray: &timing, sampleSizeEntryCount: 0, sampleSizeArray: nil, sampleBufferOut: &empty), noErr)
        XCTAssertTrue(ChunkMediaPlayerV2.isPreroll(try XCTUnwrap(empty), before: 0.001, seekingVideo: true))
    }

    func testAudioSeekKeepsTheUnplayedSamplesOfTheFirstPacket() throws {
        let start: Int64 = 7 * 44100, count = 1024
        var spec = AudioStreamBasicDescription(mSampleRate: 44100, mFormatID: kAudioFormatLinearPCM, mFormatFlags: kAudioFormatFlagIsSignedInteger | kAudioFormatFlagIsPacked, mBytesPerPacket: 4, mFramesPerPacket: 1, mBytesPerFrame: 4, mChannelsPerFrame: 2, mBitsPerChannel: 16, mReserved: 0)
        var format: CMAudioFormatDescription?, block: CMBlockBuffer?, sample: CMSampleBuffer?
        XCTAssertEqual(CMAudioFormatDescriptionCreate(allocator: nil, asbd: &spec, layoutSize: 0, layout: nil, magicCookieSize: 0, magicCookie: nil, extensions: nil, formatDescriptionOut: &format), noErr)
        XCTAssertEqual(CMBlockBufferCreateWithMemoryBlock(allocator: nil, memoryBlock: nil, blockLength: count * 4, blockAllocator: nil, customBlockSource: nil, offsetToData: 0, dataLength: count * 4, flags: 0, blockBufferOut: &block), noErr)
        let data = try XCTUnwrap(block)
        XCTAssertEqual(CMBlockBufferFillDataBytes(with: 0, blockBuffer: data, offsetIntoDestination: 0, dataLength: count * 4), noErr)
        XCTAssertEqual(CMAudioSampleBufferCreateReadyWithPacketDescriptions(allocator: nil, dataBuffer: data, formatDescription: try XCTUnwrap(format), sampleCount: count, presentationTimeStamp: CMTime(value: start, timescale: 44100), packetDescriptions: nil, sampleBufferOut: &sample), noErr)
        let packet = try XCTUnwrap(sample), end = CMTime(value: start + Int64(count), timescale: 44100)
        for offset: Int64 in [1, 44, 441, 512, 1023] {
            let target = CMTime(value: start + offset, timescale: 44100)
            let rem = try XCTUnwrap(ChunkMediaPlayerV2.audioAfterSeek(packet, from: target.seconds)) as! CMSampleBuffer
            XCTAssertEqual(CMSampleBufferGetPresentationTimeStamp(rem), target)
            XCTAssertEqual(CMSampleBufferGetNumSamples(rem), count - Int(offset))
            XCTAssertEqual(CMTimeAdd(target, CMSampleBufferGetDuration(rem)), end)
            XCTAssertEqual(CMBlockBufferGetDataLength(try XCTUnwrap(CMSampleBufferGetDataBuffer(rem))), 4 * (count - Int(offset)))
        }
        XCTAssertEqual(CMSampleBufferGetPresentationTimeStamp(try XCTUnwrap(ChunkMediaPlayerV2.audioAfterSeek(packet, from: 7.00001)) as! CMSampleBuffer), CMTime(value: start + 1, timescale: 44100))
        XCTAssertEqual(CMSampleBufferGetNumSamples(packet), count)
        XCTAssertTrue(ChunkMediaPlayerV2.audioAfterSeek(packet, from: nil) === packet)
        XCTAssertTrue(ChunkMediaPlayerV2.audioAfterSeek(packet, from: 7) === packet)
        XCTAssertNil(ChunkMediaPlayerV2.audioAfterSeek(packet, from: end.seconds))
        XCTAssertNil(ChunkMediaPlayerV2.audioAfterSeek(packet, from: 8))
    }
}
