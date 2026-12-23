import Foundation
import OpusBinding
import SwiftSignalKit
import OnDeviceSpeech
@testable import MediaRecorder
import XCTest

final class RecorderTrimAndDataItemTests: XCTestCase {
    private var paths: [String] = []

    override func tearDown() {
        for path in self.paths {
            try? FileManager.default.removeItem(atPath: path)
        }
        self.paths = []
        super.tearDown()
    }

    private func temporaryPath(_ name: String) -> String {
        let path = NSTemporaryDirectory() + "\(name)-\(UUID().uuidString).ogg"
        self.paths.append(path)
        return path
    }

    private func encodedSource(seconds: Double) throws -> String {
        let path = self.temporaryPath("trim-source")
        let item = DataItem(path: path)
        let writer = TGOggOpusWriter()
        XCTAssertTrue(writer.begin(with: item))
        var frame = [UInt8](repeating: 0, count: 1920)
        for index in 0 ..< Int(seconds * 50) {
            for sample in 0 ..< 960 {
                let value = UInt16(bitPattern: Int16(8000 * sin(Double(index * 960 + sample) * 0.05)))
                frame[2 * sample] = UInt8(value & 0xff)
                frame[2 * sample + 1] = UInt8(value >> 8)
            }
            XCTAssertTrue(writer.writeFrame(&frame, frameByteCount: UInt(frame.count)))
        }
        XCTAssertTrue(writer.writeFrame(nil, frameByteCount: 0))
        return path
    }

    private func decodedSampleCount(_ path: String) -> Int? {
        guard let reader = OggOpusReader(path: path) else {
            return nil
        }
        var buffer = [Int16](repeating: 0, count: 960 * 8)
        var total = 0
        while true {
            let count = reader.read(&buffer, bufSize: Int32(buffer.count))
            guard count >= 0 else { return nil }
            if count == 0 { break }
            total += Int(count)
        }
        return total
    }

    private func makeContext(_ path: String) -> ManagedAudioRecorderContext {
        ManagedAudioRecorderContext(queue: Queue.mainQueue(), micLevel: ValuePromise<Float>(0), recordingState: ValuePromise<AudioRecordingState>(.paused(duration: 0)), liveUploading: nil, dataItem: DataItem(path: path))
    }

    func testFinalCaptureIncludesUnpaddedPCMExactlyOnce() throws {
        for samples in [1, 959, 960, 961, 1919, 1920, 1921] {
            let path = temporaryPath("recorder-tail")
            let recorder = makeContext(path)
            var tapped = Data()
            let id = UUID()
            _ = recorder.beginPCMTap(id: id) { tapped.append($0) }
            let bytes = [UInt8](repeating: 3, count: samples * 2)
            recorder.consumePCM(Array(bytes.prefix(2)))
            recorder.consumePCM(Array(bytes.dropFirst(2)))
            let finished = try XCTUnwrap(recorder.takeData())
            XCTAssertEqual(finished.path, path)
            XCTAssertEqual(finished.duration, Double(samples) / 48000, accuracy: 1e-8)
            XCTAssertEqual(try XCTUnwrap(decodedSampleCount(path)), samples)
            XCTAssertEqual(tapped, Data(bytes))
            XCTAssertTrue(recorder.endPCMTap(id: id).isEmpty)
            _ = try XCTUnwrap(recorder.takeData())
            XCTAssertEqual(try XCTUnwrap(decodedSampleCount(path)), samples)
        }
    }

    func testEndedTapDoesNotConsumeTheWritersTail() throws {
        let path = temporaryPath("recorder-tap-tail")
        let recorder = makeContext(path)
        let id = UUID()
        var delivered = Data()
        _ = recorder.beginPCMTap(id: id) { delivered.append($0) }
        let bytes = [UInt8](repeating: 3, count: 1000 * 2)
        recorder.consumePCM(bytes)
        XCTAssertEqual(delivered, Data(bytes.prefix(1920)))
        XCTAssertEqual(recorder.endPCMTap(id: id), Data(bytes.dropFirst(1920)))
        recorder.consumePCM([9, 0])
        _ = try XCTUnwrap(recorder.takeData())
        XCTAssertEqual(try XCTUnwrap(decodedSampleCount(path)), 1001)
        XCTAssertEqual(delivered.count, 1920)
    }

    func testOnlySuccessfulReplacementDropsTheOldCaptureTail() throws {
        for (range, accepted, expected) in [(0..<1.0, false, 5000), (0..<0.1, true, 5000), (0..<0.04, true, 1920)] {
            let path = temporaryPath("recorder-trim-tail")
            let recorder = makeContext(path)
            recorder.consumePCM([UInt8](repeating: 3, count: 5000 * 2))
            XCTAssertEqual(recorder.applyTrim(range), accepted)
            _ = try XCTUnwrap(recorder.takeData())
            XCTAssertEqual(try XCTUnwrap(decodedSampleCount(path)), expected)
        }
    }

    func testTrimKeepsOnlyTheSelectedRange() throws {
        let source = try self.encodedSource(seconds: 1)
        let output = self.temporaryPath("trim-output")
        XCTAssertTrue(trimOpusFile(source, to: output, start: 0.2, end: 0.7))
        XCTAssertEqual(try XCTUnwrap(self.decodedSampleCount(output)), 24000, accuracy: 960)
    }

    func testTrimRejectsEmptyReversedAndOutOfFileRanges() throws {
        let source = try self.encodedSource(seconds: 0.5)
        for (start, end) in [(0.3, 0.3), (0.4, 0.1), (-0.1, 0.2), (0.1, 5.0), (Double.nan, 0.2)] {
            let output = self.temporaryPath("trim-rejected")
            XCTAssertFalse(trimOpusFile(source, to: output, start: start, end: end), "\(start)-\(end)")
            XCTAssertFalse(FileManager.default.fileExists(atPath: output))
        }
    }

    func testTrimDoesNotOverwriteAnExistingFile() throws {
        let source = try self.encodedSource(seconds: 0.5)
        let output = self.temporaryPath("trim-existing")
        try Data([1, 2, 3]).write(to: URL(fileURLWithPath: output))
        XCTAssertFalse(trimOpusFile(source, to: output, start: 0.1, end: 0.2))
        XCTAssertEqual(try Data(contentsOf: URL(fileURLWithPath: output)), Data([1, 2, 3]))
    }

    func testTrimOfAMissingSourceFails() {
        XCTAssertFalse(trimOpusFile(self.temporaryPath("missing"), to: self.temporaryPath("trim-output"), start: 0, end: 0.1))
    }

    func testAppendWritesEveryChunkToTheFile() throws {
        let path = self.temporaryPath("data-item")
        let item = DataItem(path: path)
        var expected = Data()
        for size in [0, 1, 7, 4096, 65537, 0, 3] {
            let chunk = Data((0 ..< size).map { UInt8(truncatingIfNeeded: $0 &* 131 &+ size) })
            item.appendData(chunk)
            expected.append(chunk)
        }
        XCTAssertEqual(try Data(contentsOf: URL(fileURLWithPath: path)), expected)
        XCTAssertEqual(item.data(), expected)
    }
}
