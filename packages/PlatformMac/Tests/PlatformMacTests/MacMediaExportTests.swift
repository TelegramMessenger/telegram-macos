import AVFoundation
import PlatformMac
import PlatformServices
import XCTest

final class MacMediaExportTests: XCTestCase {
    private let clip = URL(fileURLWithPath: #filePath).appendingPathComponent("../../../../../tools/tests/video-playback/fixtures/h264.mp4").standardizedFileURL
    private let audio = PlatformAACEncoderConfiguration(outputSampleRate: 44100, outputChannels: 1, bitRate: 32000)
    private var folder = URL(fileURLWithPath: "/")

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try FileManager.default.removeItem(at: folder) }

    private func media() throws -> PlatformMediaEditing { try XCTUnwrap(MacPlatform().mediaEditing) }

    private func trimmed(_ start: Double = 0.5, _ end: Double = 2.5, sound: Bool = true) throws -> PlatformVideoComposition {
        try XCTUnwrap(try media().trimmedVideo(url: clip, start: start, end: end, includeAudio: sound))
    }

    private func rendered(_ composition: PlatformVideoComposition) throws -> PlatformVideoComposition {
        try media().makePictureComposition(of: .composition(composition), renderSize: nil, frameDuration: nil, renderer: nil) { picture, _ in picture }
    }

    private func times(of samples: [AnyObject]) -> [Double] {
        samples.map { CMSampleBufferGetPresentationTimeStamp($0 as! CMSampleBuffer).seconds }
    }

    func testTheReaderGivesTheTrimmedPictureAndSound() throws {
        for sound in [true, false] {
            let composition = try trimmed(sound: sound)
            XCTAssertEqual(composition.duration, 2, accuracy: 0.001)
            XCTAssertEqual(composition.hasAudio, sound)
            let reader = try XCTUnwrap(try media().makeSampleReader(for: try rendered(composition), audioChannels: 2))
            XCTAssertEqual(reader.frameRate, 10, accuracy: 0.01)
            XCTAssertEqual(reader.hasAudio, sound)
            XCTAssertNil(reader.nextSample(.video))
            XCTAssertTrue(reader.start())
            var video: [AnyObject] = [], frames = 0
            while let sample = reader.nextSample(.video) { video.append(sample) }
            while let sample = reader.nextSample(.audio) { frames += CMSampleBufferGetNumSamples(sample as! CMSampleBuffer) }
            let shown = times(of: video)
            XCTAssertEqual(shown.count, 20)
            XCTAssertEqual(shown, shown.sorted())
            XCTAssertEqual(try XCTUnwrap(shown.last), 1.9, accuracy: 0.11)
            XCTAssertEqual(frames > 0, sound)
            XCTAssertFalse(reader.failed)
        }
    }

    func testTheRangeStaysInsideTheClip() throws {
        XCTAssertEqual(try trimmed(-1, 60).duration, 3, accuracy: 0.05)
        for (start, end) in [(1.0, 1.0), (2, 1), (5, 6), (.nan, 1), (0, .nan)] {
            XCTAssertNil(try media().trimmedVideo(url: clip, start: start, end: end, includeAudio: true), "\(start) \(end)")
        }
        XCTAssertNil(try media().trimmedVideo(url: folder.appendingPathComponent("missing.mp4"), start: 0, end: 1, includeAudio: true))
    }

    func testTheTrimKeepsItsLastTick() throws {
        for (start, end) in [(0.4, 1.7), (0.8, 2.9), (0.13, 1.135)] {
            XCTAssertEqual(try trimmed(start, end).duration, end - start, accuracy: 0.0001, "\(start) \(end)")
        }
    }

    func testSoundThatStartsLateKeepsItsPlace() throws {
        let builder = try media().makeCompositionBuilder()
        XCTAssertNotNil(builder.insertVideo(from: clip, range: PlatformMediaRange(start: 0, end: 3), at: 0, intoTrack: nil))
        XCTAssertNotNil(builder.insertAudio(from: clip, range: PlatformMediaRange(start: 0, end: 1.5), at: 1, intoTrack: nil))
        let movie = folder.appendingPathComponent("late.mp4"), done = expectation(description: "written")
        let export = try media().passthrough(builder.build(), to: movie) { XCTAssertEqual($0, movie); done.fulfill() }
        wait(for: [done], timeout: 30)
        export.cancel()
        let composition = try XCTUnwrap(try media().trimmedVideo(url: movie, start: 0.5, end: 2, includeAudio: true))
        let url = folder.appendingPathComponent("trimmed.mp4"), rewritten = expectation(description: "rewritten")
        let second = try media().transcode(try rendered(composition), to: url, videoBitRate: 400_000, audio: audio) { XCTAssertTrue($0); rewritten.fulfill() }
        wait(for: [rewritten], timeout: 30)
        second.cancel()
        var start: Double?
        try media().readMonoPCM16(url: url, sampleRate: 8000) { bytes, seconds in
            guard start == nil else { return }
            let loud = stride(from: 0, to: bytes.count - 1, by: 2).first { abs(Int(Int16(bitPattern: UInt16(bytes[$0]) | UInt16(bytes[$0 + 1]) << 8))) > 1000 }
            start = loud.map { seconds + Double($0 / 2) / 8000 }
        }
        XCTAssertEqual(try XCTUnwrap(start), 0.5, accuracy: 0.05)
    }

    func testACancelledReaderGivesNoMoreSamples() throws {
        let reader = try XCTUnwrap(try media().makeSampleReader(for: try rendered(try trimmed()), audioChannels: 1))
        XCTAssertTrue(reader.start())
        XCTAssertNotNil(reader.nextSample(.video))
        XCTAssertFalse(reader.failed)
        reader.cancel()
        XCTAssertTrue(reader.failed)
        XCTAssertNil(reader.nextSample(.video))
        XCTAssertNil(reader.nextSample(.audio))
    }

    func testCancelDuringAReadIsSafe() throws {
        for round in 0 ..< 200 {
            let reader = try XCTUnwrap(try media().makeSampleReader(for: try rendered(try trimmed()), audioChannels: 1)), done = expectation(description: "\(round)")
            XCTAssertTrue(reader.start())
            DispatchQueue.global().async {
                while reader.nextSample(.video) != nil {}
                done.fulfill()
            }
            usleep(UInt32(round % 20) * 250)
            reader.cancel()
            wait(for: [done], timeout: 30)
            XCTAssertTrue(reader.failed)
        }
    }

    func testTranscodeAndPassthroughWriteTheWholeFile() throws {
        for render in [true, false] {
            for sound in [true, false] {
                let composition = try trimmed(sound: sound), url = folder.appendingPathComponent("\(render)-\(sound).mp4")
                let done = expectation(description: url.lastPathComponent)
                var written = false
                let export = render ? try media().transcode(try rendered(composition), to: url, videoBitRate: 400_000, audio: audio) { written = $0; done.fulfill() }
                    : try media().passthrough(composition, to: url) { written = $0 == url; done.fulfill() }
                wait(for: [done], timeout: 60)
                export.cancel()
                XCTAssertTrue(written)
                let info = try XCTUnwrap(try media().inspect(url: url))
                XCTAssertEqual(info.duration, 2, accuracy: 0.1)
                XCTAssertEqual(info.orientedSize, CGSize(width: 128, height: 96))
                XCTAssertEqual(info.hasAudio, sound)
            }
        }
    }

    func testACancelledTranscodeAnswersOnceAndLeavesNoFile() throws {
        for (release, occupied) in [(false, false), (true, false), (false, true), (true, true)] {
            let url = folder.appendingPathComponent("cancelled-\(release)-\(occupied).mp4"), done = expectation(description: "cancelled")
            let gate = DispatchSemaphore(value: 0), entered = expectation(description: "rendering")
            entered.assertForOverFulfill = false
            let slow = try media().makePictureComposition(of: .composition(try trimmed()), renderSize: nil, frameDuration: nil, renderer: nil) { picture, _ in
                entered.fulfill()
                gate.wait()
                gate.signal()
                return picture
            }
            var export: PlatformCancellable? = try media().transcode(slow, to: url, videoBitRate: 400_000, audio: audio) { XCTAssertFalse($0); done.fulfill() }
            wait(for: [entered], timeout: 30)
            if occupied { try Data([9, 1]).write(to: url, options: .atomic) }
            if !release { export?.cancel() }
            export = nil
            gate.signal()
            wait(for: [done], timeout: 30)
            if occupied { XCTAssertEqual(try Data(contentsOf: url), Data([9, 1])) }
            else { XCTAssertFalse(FileManager.default.fileExists(atPath: url.path)) }
        }
    }

    func testAnExistingFileIsNotReplaced() throws {
        let url = folder.appendingPathComponent("taken.mp4"), bytes = Data([1, 2, 3])
        try bytes.write(to: url)
        var answers: [URL?] = []
        _ = try media().passthrough(try trimmed(), to: url) { answers.append($0) }
        XCTAssertEqual(answers, [nil])
        var written: [Bool] = []
        _ = try media().transcode(try rendered(try trimmed()), to: url, videoBitRate: 400_000, audio: audio) { written.append($0) }
        XCTAssertEqual(written, [false])
        XCTAssertEqual(try Data(contentsOf: url), bytes)
    }
}
