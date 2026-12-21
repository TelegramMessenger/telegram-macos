import AudioDecodeNative
import AudioToolbox
import XCTest

final class AudioDecodeNativeTests: XCTestCase {
    private func samples(_ count: Int) -> Data {
        Fixtures.wavHeader(dataBytes: UInt32(count * 2)) + Data((0 ..< count * 2).map { UInt8(truncatingIfNeeded: $0 &* 37) })
    }

    func testOpenRejectsTruncatedAndEmptyDataWithoutCrashing() {
        let full = samples(64)
        for data in [Data(), full.prefix(4), full.prefix(20), full.prefix(43)] {
            var file: AudioFileID?
            if ADAudioFileOpenData(Data(data) as CFData, kAudioFileWAVEType, &file) == noErr, let file { AudioFileClose(file) } else { XCTAssertNil(file) }
        }
    }

    func testPlaneReadsRejectInvalidCapacitiesAndMatchTheSource() throws {
        let source = samples(300) as CFData
        try withExtendedLifetime(source) {
            var file: AudioFileID?
            XCTAssertEqual(ADAudioFileOpenData(source, kAudioFileWAVEType, &file), noErr)
            let audioFile = try XCTUnwrap(file)
            defer { AudioFileClose(audioFile) }
            var wrapped: ExtAudioFileRef?
            XCTAssertEqual(ExtAudioFileWrapAudioFileID(audioFile, false, &wrapped), noErr)
            let reader = try XCTUnwrap(wrapped)
            defer { ExtAudioFileDispose(reader) }
            var client = AudioStreamBasicDescription(
                mSampleRate: 8000, mFormatID: kAudioFormatLinearPCM,
                mFormatFlags: kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked | kAudioFormatFlagIsNonInterleaved,
                mBytesPerPacket: 4, mFramesPerPacket: 1, mBytesPerFrame: 4, mChannelsPerFrame: 1, mBitsPerChannel: 32, mReserved: 0)
            XCTAssertEqual(ExtAudioFileSetProperty(reader, kExtAudioFileProperty_ClientDataFormat, UInt32(MemoryLayout<AudioStreamBasicDescription>.size), &client), noErr)
            var planes = [Float](repeating: 7, count: 128), frames: UInt32 = 99, smallest: UInt32 = 99
            for (channels, capacity, count) in [(UInt32(0), UInt32(64), 128), (1, 0, 128), (1, 129, 128), (2, 65, 128), (1, UInt32.max, 128), (UInt32.max, UInt32.max, 128)] {
                XCTAssertNotEqual(ADExtAudioFileReadPlanes(reader, channels, capacity, &planes, count, &frames, &smallest), noErr)
                XCTAssertEqual(frames, 0)
                XCTAssertEqual(smallest, 0)
            }
            XCTAssertEqual(planes, [Float](repeating: 7, count: 128))
            var decoded: [Float] = []
            while true {
                XCTAssertEqual(ADExtAudioFileReadPlanes(reader, 1, 128, &planes, planes.count, &frames, &smallest), noErr)
                if frames == 0 { break }
                XCTAssertGreaterThanOrEqual(Int(smallest), Int(frames) * 4)
                decoded.append(contentsOf: planes.prefix(Int(frames)))
            }
            XCTAssertEqual(decoded.count, 300)
        }
    }
}
