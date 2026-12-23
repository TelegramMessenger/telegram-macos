import AVFoundation
import PlatformServices
import XCTest
@testable import PlatformMac

final class MacMicrophoneTests: XCTestCase {
    private func sampleBuffer(_ chunks: [[UInt8]]) throws -> CMSampleBuffer {
        var whole: CMBlockBuffer?
        XCTAssertEqual(CMBlockBufferCreateEmpty(allocator: nil, capacity: 0, flags: 0, blockBufferOut: &whole), noErr)
        let block = try XCTUnwrap(whole)
        for chunk in chunks {
            var part: CMBlockBuffer?
            XCTAssertEqual(CMBlockBufferCreateWithMemoryBlock(allocator: nil, memoryBlock: nil, blockLength: chunk.count, blockAllocator: nil, customBlockSource: nil, offsetToData: 0, dataLength: chunk.count, flags: kCMBlockBufferAssureMemoryNowFlag, blockBufferOut: &part), noErr)
            let filled = try XCTUnwrap(part)
            XCTAssertEqual(CMBlockBufferReplaceDataBytes(with: chunk, blockBuffer: filled, offsetIntoDestination: 0, dataLength: chunk.count), noErr)
            XCTAssertEqual(CMBlockBufferAppendBufferReference(block, targetBBuf: filled, offsetToData: 0, dataLength: chunk.count, flags: 0), noErr)
        }
        let format = try CMAudioFormatDescription(audioStreamBasicDescription: XCTUnwrap(AVAudioFormat(settings: MacMicrophone.format)).streamDescription.pointee)
        return try CMSampleBuffer(dataBuffer: block, formatDescription: format, numSamples: chunks.joined().count / 2, sampleTimings: [.invalid], sampleSizes: [2])
    }

    func testTheSoundIsMono16BitAt48Kilohertz() throws {
        let format = try XCTUnwrap(AVAudioFormat(settings: MacMicrophone.format))
        XCTAssertEqual(format.sampleRate, 48000)
        XCTAssertEqual(format.channelCount, 1)
        XCTAssertEqual(format.commonFormat, .pcmFormatInt16)
        XCTAssertEqual(format.streamDescription.pointee.mFormatFlags & kAudioFormatFlagIsBigEndian, 0)
    }

    func testEveryPartOfASampleBufferIsCopiedInOrder() throws {
        XCTAssertEqual(MacMicrophone.bytes(of: try sampleBuffer([[1, 2, 3, 4], [5, 6]])), [1, 2, 3, 4, 5, 6])
        XCTAssertEqual(MacMicrophone.bytes(of: try CMSampleBuffer(dataBuffer: nil, formatDescription: nil, numSamples: 0, sampleTimings: [], sampleSizes: [])), [])
    }

    func testAnUnknownMicrophoneDoesNotOpen() {
        XCTAssertNil(MacCaptureDevices().startMicrophone(uniqueID: "missing-\(UUID().uuidString)", on: .main) { _ in XCTFail() })
    }
}
