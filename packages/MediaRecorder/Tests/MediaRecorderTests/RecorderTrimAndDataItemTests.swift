import Foundation
import OpusBinding
import PlatformServices
import TelegramRust
@testable import MediaRecorder
@testable import VoiceRecording
import XCTest

private struct RecordedPackets: OpusPacketCodec {
    let version: String
    let lookahead: Int
    let packets: [[UInt8]]

    func makeEncoder() -> OpusPacketEncoder? { RecordedEncoder(lookahead, packets[...]) }
    func makeDecoder() -> OpusPacketDecoder? { nil }
}

private final class RecordedEncoder: OpusPacketEncoder {
    let lookahead: Int
    private var packets: ArraySlice<[UInt8]>

    init(_ lookahead: Int, _ packets: ArraySlice<[UInt8]>) { (self.lookahead, self.packets) = (lookahead, packets) }

    func encode(_ samples: [Int16]) -> [UInt8]? { packets.popFirst() }
    func copy() -> OpusPacketEncoder? { RecordedEncoder(lookahead, packets) }
}

final class RecorderTrimAndDataItemTests: MediaRecorderTestCase {
    func testTheSwiftWriterGivesTheSameFileForTheSamePackets() throws {
        for seconds in [0.02, 0.98, 1, 1.02, 5.5, 63] {
            let original = try self.encodedSource(seconds: seconds), bytes = [UInt8](original)
            let raw = try XCTUnwrap(telegram_sound_packets(0, bytes, bytes.count).bytes)
            var reader = TelegramRustReader(raw)
            _ = reader.u64()
            let count = Int(try XCTUnwrap(reader.u64()))
            var list: [[UInt8]] = []
            for _ in 0 ..< count {
                let size = Int(try XCTUnwrap(reader.u64()))
                list.append(Array(raw[reader.offset ..< reader.offset + size]))
                reader.offset += size
            }
            let head = list[0], tags = list[1]
            let version = String(decoding: tags[12 ..< 12 + Int(tags[8])], as: UTF8.self)
            let packets = RecordedPackets(version: version, lookahead: Int(head[10]) | Int(head[11]) << 8, packets: Array(list.dropFirst(2)))
            let serial = (0 ..< 4).reduce(UInt32(0)) { $0 | UInt32(bytes[14 + $1]) << ($1 * 8) }
            let file = VoiceFile(path: self.temporaryPath("swift"))
            let encoder = try XCTUnwrap(OggOpusVoiceCodec(packets: packets, serial: { serial }).encoder(into: file))
            for _ in 0 ..< Int(seconds * 50) { XCTAssertTrue(encoder.write([UInt8](repeating: 0, count: 1920))) }
            XCTAssertTrue(encoder.finish())
            XCTAssertEqual(file.data, original, "\(seconds)")
        }
    }

    private func encodedSource(seconds: Double) throws -> Data {
        let item = TGDataItem()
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
        return try XCTUnwrap(item.data())
    }

    private func makeContext(_ path: String) -> VoiceRecorder {
        VoiceRecorder(path: path, queue: .main, codec: OggOpusVoiceCodec(packets: VoicePackets.codec), devices: HeadlessCaptureDevices(), reportLevel: { _ in }, reportState: { _ in })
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
            XCTAssertEqual(self.samples(in: path).count, samples)
            XCTAssertEqual(tapped, Data(bytes))
            XCTAssertTrue(recorder.endPCMTap(id: id).isEmpty)
            _ = try XCTUnwrap(recorder.takeData())
            XCTAssertEqual(self.samples(in: path).count, samples)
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
        XCTAssertEqual(self.samples(in: path).count, 1001)
        XCTAssertEqual(delivered.count, 1920)
    }

    func testOnlySuccessfulReplacementDropsTheOldCaptureTail() throws {
        for (range, accepted, expected) in [(0..<1.0, false, 5000), (0..<0.1, true, 5000), (0..<0.04, true, 1920)] {
            let path = temporaryPath("recorder-trim-tail")
            let recorder = makeContext(path)
            recorder.consumePCM([UInt8](repeating: 3, count: 5000 * 2))
            XCTAssertEqual(recorder.applyTrim(range), accepted)
            _ = try XCTUnwrap(recorder.takeData())
            XCTAssertEqual(self.samples(in: path).count, expected)
        }
    }
}
