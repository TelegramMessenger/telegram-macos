import Foundation
import PlatformServices
@testable import VoiceRecording
import XCTest

private final class Upload: VoiceUpload {
    let id: Int64 = 7
    private(set) var events: [String] = []

    func fileDidChangedSize(_ complete: Bool) { events.append(complete ? "complete" : "grew") }
    func stopUpdates() { events.append("stopped") }
}

final class VoiceTrimAndFileTests: VoiceRecordingTestCase {
    private func recorder(_ name: String, upload: VoiceUpload? = nil) -> VoiceRecorder {
        VoiceRecorder(path: path(name), queue: .main, codec: codec, devices: HeadlessCaptureDevices(), upload: upload,
                      reportLevel: { self.levels.append($0) }, reportState: { self.states.append($0) })
    }

    private func ramp(_ count: Int) -> [Int16] { (0 ..< count).map { Int16(truncatingIfNeeded: $0) } }
    private func bytes(_ samples: [Int16]) -> [UInt8] { [UInt8](recorderPCM16Data(samples)) }

    func testEverySampleIsWrittenOnceWithoutPadding() throws {
        for count in [1, 959, 960, 961, 1919, 1920, 1921] {
            let voice = recorder("\(count)"), id = UUID()
            var tapped = Data()
            _ = voice.beginPCMTap(id: id) { tapped.append($0) }
            voice.consumePCM(bytes([0]))
            voice.consumePCM(bytes(Array(ramp(count).dropFirst())))
            let recorded = try XCTUnwrap(voice.takeData())
            XCTAssertEqual(recorded.duration, Double(count) / 48000, accuracy: 1e-8)
            XCTAssertEqual(codec.samples(recorded.path), ramp(count))
            XCTAssertEqual(tapped, recorderPCM16Data(ramp(count)))
            XCTAssertTrue(voice.endPCMTap(id: id).isEmpty)
        }
    }

    func testAFileIsNotWrittenThroughALink() throws {
        let target = URL(fileURLWithPath: path("target")), link = path("link")
        try Data([9]).write(to: target)
        try XCTSkipUnless((try? FileManager.default.createSymbolicLink(atPath: link, withDestinationPath: target.path)) != nil)
        XCTAssertFalse(VoiceFile(path: link, data: Data([1, 2, 3])).store())
        XCTAssertEqual(try Data(contentsOf: target), Data([9]))
    }

    func testTrimmingKeepsTheChosenSamplesAndContinuesTheFile() throws {
        let voice = recorder("trim")
        voice.consumePCM(bytes(ramp(4800)))
        XCTAssertTrue(voice.applyTrim(0.01 ..< 0.03))
        XCTAssertEqual(states, [.paused(duration: 0.02)])
        voice.consumePCM(bytes([-5]))
        XCTAssertEqual(codec.samples(try XCTUnwrap(voice.takeData()).path), Array(ramp(4800)[480 ..< 1440]) + [-5])
    }

    func testAKeptRecordingGoesOnWhereItStopped() throws {
        let voice = recorder("left"), next = recorder("next"), kept = path("kept"), stored = { try Data(contentsOf: URL(fileURLWithPath: kept)) }
        voice.consumePCM(bytes([Int16](repeating: 100, count: 4800) + [Int16](repeating: 9000, count: 4800)))
        XCTAssertTrue(voice.keep(nil, at: kept))
        next.restore(try stored())
        XCTAssertEqual(next.takePreviewData()?.displayWaveform, voice.takePreviewData()?.displayWaveform)
        XCTAssertTrue(voice.keep(0.05 ..< 0.2, at: kept))
        voice.discard()
        next.restore(try stored())
        XCTAssertEqual(states.last, .paused(duration: 0.15))
        next.consumePCM(bytes([-5]))
        XCTAssertEqual(codec.samples(try XCTUnwrap(next.takeData()).path), [Int16](repeating: 100, count: 2400) + [Int16](repeating: 9000, count: 4800) + [-5])
        XCTAssertFalse(recorder("empty").keep(nil, at: kept))
    }

    func testARefusedTrimChangesNothing() throws {
        let voice = recorder("refused")
        voice.consumePCM(bytes(ramp(5000)))
        for range in [0 ..< 1.0, -0.01 ..< 0.02, 0 ..< Double.infinity] { XCTAssertFalse(voice.applyTrim(range)) }
        codec.accepts = false
        XCTAssertFalse(voice.applyTrim(0 ..< 0.02))
        XCTAssertEqual(states, [])
        XCTAssertEqual(codec.samples(try XCTUnwrap(voice.takeData()).path), ramp(5000))
    }

    func testTheWaveformFollowsTheTrim() throws {
        let voice = recorder("waveform")
        voice.consumePCM(bytes([Int16](repeating: 100, count: 4800) + [Int16](repeating: 9000, count: 4800)))
        XCTAssertTrue(voice.applyTrim(0.1 ..< 0.2))
        let waveform = try XCTUnwrap(voice.takePreviewData()?.displayWaveform)
        XCTAssertEqual(waveform.samples, recorderPCM16Data([Int16](repeating: 9000, count: 48)))
    }

    func testTrimRejectsEmptyReversedAndOutOfFileRanges() throws {
        let source = path("source")
        XCTAssertTrue(VoiceFile(path: source).replace(with: Data("V".utf8) + recorderPCM16Data(ramp(24000))))
        for (start, end) in [(0.3, 0.3), (0.4, 0.1), (-0.1, 0.2), (0.1, 5.0), (Double.nan, 0.2)] {
            XCTAssertFalse(trimVoice(source, to: path("output"), start: start, end: end, codec: codec))
            XCTAssertFalse(FileManager.default.fileExists(atPath: path("output")))
        }
        XCTAssertFalse(trimVoice(path("missing"), to: path("output"), start: 0, end: 0.1, codec: codec))
        try Data([1, 2, 3]).write(to: URL(fileURLWithPath: path("taken")))
        XCTAssertFalse(trimVoice(source, to: path("taken"), start: 0, end: 0.1, codec: codec))
        XCTAssertEqual(FileManager.default.contents(atPath: path("taken")), Data([1, 2, 3]))
        XCTAssertTrue(trimVoice(source, to: path("output"), start: 0.1, end: 0.35, codec: codec))
        XCTAssertEqual(codec.samples(path("output")), Array(ramp(24000)[4800 ..< 16800]))
    }

    func testTheUploadFollowsTheFileUntilDictationTakesOver() throws {
        let upload = Upload(), voice = recorder("upload", upload: upload)
        voice.consumePCM(bytes(ramp(960)))
        XCTAssertEqual(try XCTUnwrap(voice.takeData()).uploadId, 7)
        XCTAssertEqual(upload.events, ["grew", "complete"])
        _ = voice.beginPCMTap(id: UUID()) { _ in }
        XCTAssertEqual(upload.events, ["grew", "complete", "stopped"])
        XCTAssertNil(try XCTUnwrap(voice.takeData()).uploadId)
    }

    func testAnEncoderThatCannotStartGivesNoVoice() {
        codec.accepts = false
        let voice = recorder("silent")
        voice.consumePCM(bytes(ramp(960)))
        XCTAssertNil(voice.takePreviewData())
        XCTAssertNil(voice.takeData())
        XCTAssertNil(voice.unstoredDuration)
    }

    func testAFileKeepsEveryChunk() {
        let file = VoiceFile(path: path("chunks"))
        var expected = Data()
        for size in [0, 1, 7, 4096, 65537, 0, 3] {
            let chunk = Data((0 ..< size).map { UInt8(truncatingIfNeeded: $0 &* 131 &+ size) })
            file.append(chunk)
            expected.append(chunk)
        }
        XCTAssertEqual(FileManager.default.contents(atPath: file.path), expected)
        XCTAssertEqual(file.data, expected)
        XCTAssertTrue(file.replace(with: Data([9])))
        file.append(Data([8]))
        XCTAssertEqual(FileManager.default.contents(atPath: file.path), Data([9, 8]))
    }

    func testAWriteThatWasCutOffIsMadeUpWithoutAGap() throws {
        let file = VoiceFile(path: path("cut"))
        for (kept, chunk) in [(0, "Voice"), (3, "message"), (0, "recorded"), (12, "!")] {
            if let handle = FileHandle(forWritingAtPath: file.path) {
                try handle.truncate(atOffset: UInt64(kept))
                try handle.close()
            }
            file.append(Data(chunk.utf8))
            XCTAssertEqual(FileManager.default.contents(atPath: file.path), file.data)
        }
        XCTAssertEqual(file.data, Data("Voicemessagerecorded!".utf8))
    }

    func testARecordingThatCannotBeStoredGivesNoVoiceUntilItCan() throws {
        let upload = Upload(), voice = recorder("full", upload: upload)
        voice.consumePCM(bytes(ramp(4800)))
        voice.pause()
        try FileManager.default.removeItem(atPath: path("full"))
        try FileManager.default.createDirectory(atPath: path("full"), withIntermediateDirectories: false)
        XCTAssertNil(voice.takeData())
        XCTAssertEqual(voice.unstoredDuration, 0.1)
        XCTAssertFalse(upload.events.contains("complete"))
        try FileManager.default.removeItem(atPath: path("full"))
        XCTAssertEqual(codec.samples(try XCTUnwrap(voice.takeData()).path), ramp(4800))
        XCTAssertNil(voice.unstoredDuration)
        XCTAssertEqual(upload.events.last, "complete")
    }
}
