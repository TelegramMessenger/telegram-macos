import Foundation
import PlatformServices
@testable import VoiceRecording
import XCTest

private struct PlainPackets: OpusPacketCodec {
    let version = "libopus 1.6.1"

    func makeEncoder() -> OpusPacketEncoder? { PlainPacketEncoder([Int16](repeating: 0, count: 312)) }
    func makeDecoder() -> OpusPacketDecoder? { PlainPacketDecoder() }
}

private final class PlainPacketEncoder: OpusPacketEncoder {
    let lookahead = 312
    private var held: [Int16]

    init(_ held: [Int16]) { self.held = held }

    func encode(_ samples: [Int16]) -> [UInt8]? {
        let all = held + samples
        held = Array(all.suffix(lookahead))
        return [UInt8](recorderPCM16Data(Array(all.prefix(samples.count))))
    }

    func copy() -> OpusPacketEncoder? { PlainPacketEncoder(held) }
}

private final class PlainPacketDecoder: OpusPacketDecoder {
    func decode(_ packet: [UInt8]) -> [Int16]? { packet.count == voiceFrameSamples * 2 ? pcm16Samples(packet) : nil }
}

final class OggOpusVoiceCodecTests: VoiceRecordingTestCase {
    private let ogg = OggOpusVoiceCodec(packets: PlainPackets(), serial: { 1 })

    private func ramp(_ count: Int) -> [Int16] { (0 ..< count).map { Int16(truncatingIfNeeded: $0) } }
    private func bytes(_ samples: [Int16]) -> [UInt8] { [UInt8](recorderPCM16Data(samples)) }

    private func samples(_ data: Data?) -> [Int16]? {
        guard let decoder = OggOpusVoiceDecoder(data ?? Data(), packets: PlainPackets()) else { return nil }
        var samples: [Int16] = []
        while let next = decoder.next() { samples += next }
        return decoder.isAtEnd ? samples : nil
    }

    private func contents(_ name: String) -> Data? { FileManager.default.contents(atPath: path(name)) }

    private func recording(_ count: Int, _ name: String = "voice") throws -> (VoiceFile, VoiceEncoder) {
        let file = VoiceFile(path: path(name)), encoder = try XCTUnwrap(ogg.encoder(into: file))
        XCTAssertTrue(encoder.write(bytes(ramp(count))))
        return (file, encoder)
    }

    func testTheFirstPageIsTheOneOfLibogg() throws {
        let page: [UInt8] = [
            0x4f, 0x67, 0x67, 0x53, 0, 2, 0, 0, 0, 0, 0, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0, 0, 0x1c, 0x9f, 0xf5, 0xd9, 1, 0x13,
            0x4f, 0x70, 0x75, 0x73, 0x48, 0x65, 0x61, 0x64, 1, 1, 0x38, 1, 0x80, 0xbb, 0, 0, 0, 0, 0,
        ]
        XCTAssertEqual([UInt8](try recording(0).0.data.prefix(47)), page)
    }

    func testEveryLengthIsKeptExactly() throws {
        for count in [0, 1, 647, 648, 649, 960, 961, 47999, 200_000] {
            let (file, encoder) = try recording(count, "\(count)")
            XCTAssertEqual(encoder.duration, Double(count) / 48000)
            XCTAssertTrue(encoder.finish())
            XCTAssertTrue(encoder.finish())
            XCTAssertFalse(encoder.write(bytes([1])))
            XCTAssertEqual(samples(file.data), ramp(count))
            XCTAssertEqual(contents("\(count)"), file.data)
        }
    }

    func testPacketsAreSplitBetweenPagesAndEmptyOrRoundOnesAreKept() throws {
        var pages = OggPageWriter(serial: 9), data: [UInt8] = []
        let packets = [0, 1, 254, 255, 256, 510, 70000, 3].map { [UInt8](repeating: UInt8($0 % 251), count: $0) }
        for (index, packet) in packets.enumerated() { pages.add(packet, position: Int64(index), isLast: index == 7) }
        var flags: [UInt8] = [], positions: [Int64] = []
        while !pages.isEmpty {
            let page = pages.nextPage()
            flags.append(page[5])
            positions.append(pages.position)
            data += page
        }
        XCTAssertEqual(flags, [2, 5])
        XCTAssertEqual(positions, [5, 7])
        let read = try XCTUnwrap(OggPackets(data))
        XCTAssertEqual(read.packets, packets)
        XCTAssertEqual(read.end, 7)
    }

    func testADamagedFileIsRefused() throws {
        let (file, encoder) = try recording(3000)
        XCTAssertTrue(encoder.finish())
        let whole = [UInt8](file.data)
        for index in stride(from: 0, to: whole.count, by: 97) {
            var damaged = whole
            damaged[index] ^= 0x10
            XCTAssertNil(OggPackets(damaged), "\(index)")
        }
        for count in [1, 26, 30, 46, 48, 700, whole.count - 1] { XCTAssertNil(samples(Data(whole.prefix(count))), "\(count)") }
        XCTAssertNil(samples(Data(whole + whole)))
    }

    func testALengthBelowZeroIsAnEmptyRecording() throws {
        let packets = try XCTUnwrap(OggPackets([UInt8](try recording(0).0.data))).packets
        for end in [Int64.min, -2, 100] {
            var pages = OggPageWriter(serial: 1), data = Data()
            for packet in packets { pages.add(packet, position: 0) }
            pages.add([UInt8](repeating: 0, count: 1920), position: end, isLast: true)
            while !pages.isEmpty { data += pages.nextPage() }
            XCTAssertEqual(samples(data), [])
        }
    }

    func testAPausedRecordingCanBePlayedAndContinued() throws {
        let (file, encoder) = try recording(5000)
        XCTAssertTrue(encoder.pause())
        let paused = file.data
        XCTAssertTrue(encoder.finishedCopy(at: path("copy")))
        XCTAssertEqual(samples(contents("copy")), ramp(5000))
        XCTAssertEqual(file.data, paused)
        XCTAssertTrue(encoder.resume())
        XCTAssertTrue(encoder.write(bytes([7, 8, 9])))
        XCTAssertTrue(encoder.finish())
        XCTAssertEqual(file.data.prefix(paused.count), paused)
        XCTAssertEqual(samples(file.data), ramp(5000) + [7, 8, 9])
    }

    func testContinuingAFileReplacesItOnlyWithTheNextSound() throws {
        let (file, first) = try recording(4000)
        XCTAssertTrue(first.finish())
        let before = file.data
        let encoder = try XCTUnwrap(ogg.encoder(continuing: file))
        XCTAssertTrue(encoder.pause())
        XCTAssertEqual(contents("voice"), before)
        XCTAssertTrue(encoder.finishedCopy(at: path("copy")))
        XCTAssertEqual(samples(contents("copy")), ramp(4000))
        XCTAssertTrue(encoder.resume())
        XCTAssertTrue(encoder.write(bytes([5])))
        XCTAssertTrue(encoder.finish())
        XCTAssertEqual(samples(contents("voice")), ramp(4000) + [5])
        XCTAssertNil(ogg.encoder(continuing: VoiceFile(path: path("bad"), data: Data([1, 2, 3]))))
    }

    func testTheRecorderTrimsAndContinuesAnOggFile() throws {
        let voice = VoiceRecorder(path: path("trim"), queue: .main, codec: ogg, devices: HeadlessCaptureDevices(), upload: nil,
                                  reportLevel: { _ in }, reportState: { self.states.append($0) })
        voice.consumePCM(bytes(ramp(4800)))
        XCTAssertTrue(voice.applyTrim(0.01 ..< 0.03))
        voice.consumePCM(bytes([-5]))
        let recorded = try XCTUnwrap(voice.takeData())
        XCTAssertEqual(samples(FileManager.default.contents(atPath: recorded.path)), Array(ramp(4800)[480 ..< 1440]) + [-5])
        XCTAssertEqual(states, [.paused(duration: 0.02)])
    }

    private func cutOff(_ name: String) throws {
        let handle = try XCTUnwrap(FileHandle(forWritingAtPath: path(name)))
        try handle.truncate(atOffset: UInt64(XCTUnwrap(contents(name)).count * 2 / 3))
        try handle.close()
    }

    func testTheFileFollowsTheRecordingThroughPauseTrimAndResume() throws {
        let microphone = HeadlessMicrophoneInput(uniqueID: "a")
        let voice = VoiceRecorder(path: path("resumed"), queue: .main, codec: ogg, devices: HeadlessCaptureDevices(microphones: [microphone]),
                                  upload: nil, reportLevel: { _ in }, reportState: { _ in })
        voice.start()
        voice.receive(.sound(bytes(ramp(4800))))
        try cutOff("resumed")
        voice.pause()
        XCTAssertEqual(contents("resumed"), voice.compressedSnapshot())
        XCTAssertTrue(voice.applyTrim(0.01 ..< 0.03))
        XCTAssertEqual(contents("resumed"), voice.compressedSnapshot())
        voice.resume()
        voice.receive(.sound(bytes(ramp(60000))))
        try cutOff("resumed")
        voice.receive(.sound(bytes([-5])))
        XCTAssertEqual(try XCTUnwrap(voice.takeData()).path, path("resumed"))
        XCTAssertEqual(contents("resumed"), voice.compressedSnapshot())
        XCTAssertEqual(samples(contents("resumed")), Array(ramp(4800)[480 ..< 1440]) + ramp(60000) + [-5])
    }

    func testTheStoredPartEndsWithItsLastWholePage() throws {
        let file = VoiceFile(path: path("part")), encoder = try XCTUnwrap(ogg.encoder(into: file))
        for _ in 0 ..< 150 { XCTAssertTrue(encoder.write(bytes(ramp(960)))) }
        XCTAssertTrue(encoder.finish())
        XCTAssertEqual(file.storedDuration, 3, accuracy: 1e-9)
        let whole = [UInt8](file.data), pages = whole.indices.filter { whole[$0...].starts(with: Array("OggS".utf8)) } + [whole.count]
        XCTAssertGreaterThan(pages.count, 4)
        var packets = -2, durations: [Double] = []
        for (start, end) in zip(pages, pages.dropFirst()) {
            for size in [start, start + 20, end - 1] {
                try Data(whole[..<size]).write(to: URL(fileURLWithPath: file.path))
                XCTAssertEqual(file.storedDuration, Double(max(0, packets * voiceFrameSamples - 312)) / Double(voiceSampleRate), "\(size)")
            }
            durations.append(file.storedDuration)
            packets += whole[start + 27 ..< start + 27 + Int(whole[start + 26])].filter { $0 < 255 }.count
        }
        XCTAssertGreaterThan(durations.last ?? 0, 2)
        try FileManager.default.removeItem(atPath: file.path)
        XCTAssertEqual(file.storedDuration, 0)
    }

    func testATrimmedRecordingThatCannotBeFinishedIsNotStored() throws {
        let voice = VoiceRecorder(path: path("full"), queue: .main, codec: ogg, devices: HeadlessCaptureDevices(), upload: nil,
                                  reportLevel: { _ in }, reportState: { _ in })
        voice.consumePCM(bytes(ramp(4800)))
        XCTAssertTrue(voice.applyTrim(0.01 ..< 0.03))
        try FileManager.default.removeItem(atPath: path("full"))
        try FileManager.default.createDirectory(atPath: path("full"), withIntermediateDirectories: false)
        XCTAssertNil(voice.takeData())
        XCTAssertEqual(voice.unstoredDuration, 0.02)
        try FileManager.default.removeItem(atPath: path("full"))
        XCTAssertNotNil(voice.takeData())
        XCTAssertEqual(samples(contents("full")), Array(ramp(4800)[480 ..< 1440]))
        XCTAssertNil(voice.unstoredDuration)
    }
}
