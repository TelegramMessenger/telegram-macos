import Foundation
import PlatformTestSupport
import XCTest
@testable import PlatformServices

final class PortableMovieWriterTests: FolderTestCase {
    private final class Shot: PlatformVideoBuffer {
        let frame: PlatformVideoFrame
        let time: PlatformVideoTime
        var presentationTime: Double { time.seconds }

        init(_ frame: PlatformVideoFrame, _ time: PlatformVideoTime) { (self.frame, self.time) = (frame, time) }
    }

    private final class Encoder: PlatformH264Encoder {
        let configuration: PlatformH264EncoderConfiguration
        var frames: [PlatformVideoFrame] = []
        var isInvalidated = false
        var holds = 0, holdsAfter = 0
        var profile: UInt8 = 0x64
        var isStuck = false
        var failsAt = Int.max
        var drops: Set<Int> = []
        var onFinish: (() -> Void)?
        private var held: [(index: Int, time: Int64, completion: (PlatformH264Output) -> Void)] = []

        init(_ configuration: PlatformH264EncoderConfiguration) { self.configuration = configuration }

        func prepareBuffer(from sampleBuffer: AnyObject) -> PlatformVideoBuffer? { sampleBuffer as? Shot }

        func encode(_ buffer: PlatformVideoBuffer, completion: @escaping (PlatformH264Output) -> Void) -> Bool {
            guard let shot = buffer as? Shot, let time = shot.time.ticks(in: configuration.timescale) else { return false }
            held.append((frames.count, time, completion))
            frames.append(shot.frame)
            if !isStuck, held.count > (frames.count > holdsAfter ? holds : 0) { release() }
            return true
        }

        func finish() { if !isStuck { release() }; onFinish?() }
        func invalidate() { isInvalidated = true }

        func release(_ count: Int = .max) {
            let first = Array(held.prefix(count)), group = first.count > 2 ? [first[0], first[first.count - 1]] + first[1 ..< first.count - 1] : first
            held.removeFirst(first.count)
            var configuration = VideoExportFileTests.videoConfiguration
            configuration[1] = profile
            for frame in group {
                if frame.index >= failsAt { frame.completion(.failed); continue }
                if drops.contains(frame.index) { frame.completion(.dropped); continue }
                frame.completion(.frame(PlatformH264Frame(data: Data([0, 0, 0, 1, UInt8(truncatingIfNeeded: frame.index)] + [UInt8](repeating: 7, count: frame.index % 2)), decoderConfiguration: configuration,
                                                          presentationTime: frame.time, duration: nil, isKeyFrame: frame.index == 0)))
            }
        }
    }

    private final class Sounds: PlatformAACEncoder {
        let primingFrames: Int64 = 1024
        var onEncode: (() -> Void)?
        var dropsPackets = false
        private let rate: Double
        private var frames = 0.0
        private var packets: Int64 = 0

        init(_ configuration: PlatformAACEncoderConfiguration) { rate = Double(configuration.outputSampleRate) }

        func prepareBuffer(from sampleBuffer: AnyObject) -> PlatformAudioBuffer? { PlatformAudioSampleBuffer(sampleBuffer) }

        func encode(_ buffer: PlatformAudioBuffer) -> [Data]? {
            onEncode?()
            frames += Double(buffer.frameCount) * rate / buffer.sampleRate
            return take(Int64(frames / 1024))
        }

        func finish() -> [Data]? { frames > 0 ? take(Int64((frames / 1024).rounded(.up)) + 1) : [] }

        private func take(_ count: Int64) -> [Data] {
            if dropsPackets { return [] }
            defer { packets = max(packets, count) }
            return (packets ..< max(packets, count)).map { Data(repeating: 0x21, count: 2 + Int($0 % 3)) }
        }
    }

    private static let standardFormat = PlatformMovieFormat(width: 64, height: 48, look: .init())
    private var url: URL { root.appendingPathComponent("movie.mp4") }
    private var encoder: Encoder?
    private weak var soundEncoder: Sounds?
    private var asked: PlatformAACEncoderConfiguration?
    private var prepareSound: (Sounds) -> Void = { _ in }
    private var prepare: (Encoder) -> Void = { _ in }

    private func writer(_ format: PlatformMovieFormat = PortableMovieWriterTests.standardFormat, growth: ((Int64, Int64) -> Void)? = nil) -> PortableMovieWriter? {
        PortableMovieWriter(url, format, PlatformMovieEncoders(
            picture: { let encoder = Encoder($0); self.prepare(encoder); self.encoder = encoder; return encoder },
            sound: { settings in
                self.asked = settings
                let encoder = Sounds(settings)
                self.soundEncoder = encoder
                self.prepareSound(encoder)
                return encoder
            },
            sample: { Shot($0, $1) }), growth: growth)
    }

    private func frame(_ width: Int = 64, _ height: Int = 48, turn: PlatformVideoFrame.Turn = .none) throws -> PlatformVideoFrame {
        var planes = [UInt8](repeating: 16, count: PlatformVideoFrame.bytes(width: width, height: height))
        planes[0] = 235
        return try XCTUnwrap(PlatformVideoFrame(width: width, height: height, look: .init(turn: turn), planes: planes))
    }

    private func time(_ ticks: Int64, _ scale: Int32 = 600) throws -> PlatformVideoTime { try XCTUnwrap(PlatformVideoTime(ticks: ticks, timescale: scale)) }

    private func finish(_ writer: PortableMovieWriter, at end: PlatformVideoTime) -> Bool {
        movieFinished {
            writer.finish(at: end, completed: $0)
            return nil
        }
    }

    private func append(_ body: () throws -> PlatformMovieAnswer) rethrows -> PlatformMovieAnswer {
        for _ in 0 ..< 2000 {
            let answer = try body()
            guard case .skipped = answer else { return answer }
            Thread.sleep(forTimeInterval: 0.002)
        }
        return .skipped
    }

    private func tone(_ frames: Int, channels: Int) -> [UInt8] {
        (0 ..< frames).flatMap { index in (0 ..< channels).flatMap { channel -> [UInt8] in
            let sample = UInt16(bitPattern: Int16(sin(Double(index) * (channel == 0 ? 0.06 : 0.12)) * 9000))
            return [UInt8(truncatingIfNeeded: sample), UInt8(sample >> 8)]
        } }
    }

    private func movie() throws -> Boxes { Boxes([UInt8](try Data(contentsOf: url))) }

    private func write(_ times: [Int64], until end: Int64, format: PlatformMovieFormat = standardFormat, scale: Int32 = 600,
                       samples: Int = 0, streaming: Bool = false, line: UInt = #line) throws -> Boxes {
        let writer = try XCTUnwrap(self.writer(format, growth: streaming ? { _, _ in } : nil), line: line)
        for ticks in times {
            XCTAssertEqual(try append { writer.append(try frame(), at: try time(ticks, scale)) }, .written, line: line)
            if samples > 0 { XCTAssertEqual(append { writer.append(sound: tone(samples, channels: format.soundChannels)) }, .written, line: line) }
        }
        XCTAssertTrue(finish(writer, at: try time(end)), line: line)
        return try movie()
    }

    private func reordered(_ count: Int, streaming: Bool = false, line: UInt = #line) throws -> (track: Boxes, shown: [Int64]) {
        let file = try write((0 ..< count).map { Int64($0 * 20) }, until: Int64(count * 20), streaming: streaming, line: line)
        let track = try XCTUnwrap(file.tracks.first, line: line), samples = try track.samples()
        XCTAssertEqual(samples.count, count, line: line)
        XCTAssertTrue(samples.contains { $0.delay > 0 }, line: line)
        let shown = samples.sorted { $0.decoded + $0.delay < $1.decoded + $1.delay }
        XCTAssertEqual(shown.map { file.bytes[$0.position + 4] }, (0 ..< count).map(UInt8.init), line: line)
        return (track, shown.map { $0.decoded + $0.delay })
    }

    private func length(_ track: Boxes) -> Int { track.table("elst", width: 3).reduce(0) { $0 + $1[0] } }

    private func lengthForFFmpeg(_ track: Boxes) throws -> Int {
        let header = try XCTUnwrap(track.range("mdhd"))
        return min(track.number(header.lowerBound + 16), track.table("stts", width: 2).reduce(0) { $0 + $1[0] * $1[1] })
    }

    func testUnevenFramesKeepTheirTimesAndTheLastOneLastsUntilTheEnd() throws {
        let format = PlatformMovieFormat(width: 64, height: 48, look: .init(), videoKilobits: 700), times: [Int64] = [0, 20, 25, 300, 310]
        prepare = { $0.profile = 66 }
        let file = try write(times, until: 900, format: format), track = try XCTUnwrap(file.tracks.first)
        XCTAssertEqual(file.tracks.count, 1)
        XCTAssertEqual(try track.samples().map { $0.decoded + $0.delay }, times.map { $0 * 150 })
        XCTAssertEqual(length(track), 1500)
        XCTAssertEqual(encoder?.configuration.bitRate, 700_000)
    }

    func testReorderedFramesAreShownInOrder() throws {
        prepare = { $0.holds = 4 }
        let (track, shown) = try reordered(43), first = try XCTUnwrap(shown.first)
        XCTAssertEqual(shown.map { $0 - first }, (0 ..< 43).map { $0 * 3000 })
        XCTAssertEqual(length(track), 1434, accuracy: 1)
    }

    func testUnevenReorderedFramesLastUntilTheEndWithAndWithoutSound() throws {
        let times = (0 ..< 15).map { Int64($0) * 58 + [0, 17, 4, 25][$0 % 4] }
        for soundRate in [nil, 48_000] as [Int?] {
            prepare = { $0.holds = 4 }
            let format = PlatformMovieFormat(width: 64, height: 48, look: .init(), soundRate: soundRate)
            let file = try write(times, until: 900, format: format, samples: soundRate == nil ? 0 : 4800)
            let track = try XCTUnwrap(file.tracks.first), samples = try track.samples()
            XCTAssertEqual(file.tracks.count, soundRate == nil ? 1 : 2)
            let shown = samples.map { $0.decoded + $0.delay }.sorted(), first = try XCTUnwrap(shown.first), last = try XCTUnwrap(shown.last)
            XCTAssertEqual(shown.map { $0 - first }, times.map { $0 * 150 })
            XCTAssertEqual(try lengthForFFmpeg(track), 135_000)
            XCTAssertLessThan(last - first, Int64(try lengthForFFmpeg(track)))
            XCTAssertEqual(length(track), 1500)
            try FileManager.default.removeItem(at: url)
        }
    }

    func testAnEncoderThatStartsToReorderLateIsWritten() throws {
        prepare = { ($0.holds, $0.holdsAfter) = (4, 20) }
        for streaming in [false, true] {
            XCTAssertEqual(length(try reordered(40, streaming: streaming).track), 1334, accuracy: 1)
            try FileManager.default.removeItem(at: url)
        }
    }

    func testAFrameAtTheTimeOfTheLastOneIsLeftOut() throws {
        prepare = { $0.profile = 66 }
        let file = try write([0, 235, 23_520_000, 23_520_100, 47_040_000], until: 60, scale: 705_600_000)
        XCTAssertEqual(encoder?.frames.count, 3)
        XCTAssertEqual(try XCTUnwrap(file.tracks.first).samples().map { $0.decoded + $0.delay }, [0, 3000, 6000])
    }

    func testStereoSoundKeepsItsChannelsBitRateAndLength() throws {
        let format = PlatformMovieFormat(width: 64, height: 48, look: .init(), soundRate: 44_100, audioKilobits: 128, soundChannels: 2, expectedSeconds: 2)
        let file = try write((0 ..< 60).map { Int64($0 * 20) }, until: 1200, format: format, samples: 1470)
        XCTAssertEqual(asked, PlatformAACEncoderConfiguration(outputSampleRate: 44_100, outputChannels: 2, bitRate: 128_000))
        XCTAssertEqual(file.tracks.count, 2)
        XCTAssertEqual(file.names, ["ftyp", "moov", "free", "free", "mdat"])
        for track in file.tracks { XCTAssertEqual(length(track), 2000) }
        XCTAssertEqual(try file.tracks[1].samples().count, 88)
    }

    func testARateWithoutAnEncoderIsConverted() throws {
        let writer = try XCTUnwrap(self.writer(PlatformMovieFormat(width: 64, height: 48, look: .init(), soundRate: 16_000)))
        XCTAssertEqual(append { writer.append(try! frame(), at: try! time(0)) }, .written)
        for _ in 0 ..< 10 { XCTAssertEqual(append { writer.append(sound: tone(1600, channels: 1)) }, .written) }
        XCTAssertTrue(finish(writer, at: try time(600)))
        XCTAssertEqual(asked?.outputSampleRate, 48_000)
        for track in try movie().tracks { XCTAssertEqual(length(track), 1000) }
    }

    func testSoundThatIsLongerThanThePicturesEndsWithThem() throws {
        let writer = try XCTUnwrap(self.writer(PlatformMovieFormat(width: 64, height: 48, look: .init(), soundRate: 48_000)))
        XCTAssertEqual(append { writer.append(try! frame(), at: try! time(0)) }, .written)
        for _ in 0 ..< 10 { XCTAssertEqual(append { writer.append(sound: tone(9600, channels: 1)) }, .written) }
        XCTAssertTrue(finish(writer, at: try time(300)))
        for track in try movie().tracks { XCTAssertEqual(length(track), 500) }
    }

    func testAFilmWithoutSoundInASoundFormatHasOneTrack() throws {
        XCTAssertEqual(try write([0], until: 300, format: PlatformMovieFormat(width: 64, height: 48, look: .init(), soundRate: 48_000)).tracks.count, 1)
    }

    func testAReaderThatPromisesSoundHasToSupplyIt() throws {
        let shot = try Shot(frame(), time(0))
        let reader = StandInClip(count: 1, frameRate: 30, hasAudio: true) { _ in shot }
        let writer = try XCTUnwrap(self.writer(PlatformMovieFormat(width: 64, height: 48, look: .init(), soundRate: 48_000)))
        XCTAssertTrue(reader.start())
        XCTAssertFalse(writer.appendSamples(from: reader))
        XCTAssertEqual(reader.position, 1)
        writer.cancel()
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
    }

    func testTheEncoderCannotDropAllSoundPackets() throws {
        prepareSound = { $0.dropsPackets = true }
        let writer = try XCTUnwrap(self.writer(PlatformMovieFormat(width: 64, height: 48, look: .init(), soundRate: 48_000)))
        XCTAssertEqual(writer.append(try frame(), at: try time(0)), .written)
        XCTAssertEqual(writer.append(sound: tone(2400, channels: 1)), .written)
        XCTAssertFalse(finish(writer, at: try time(30)))
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
    }

    func testALongRecordingPutsItsHeaderAtTheEnd() throws {
        let writer = try XCTUnwrap(self.writer()), shown = try frame()
        for index in 0 ..< 9000 { XCTAssertEqual(append { writer.append(shown, at: try! time(Int64(index) * 20 + Int64(index % 2))) }, .written) }
        XCTAssertTrue(finish(writer, at: try time(180_000)))
        let file = try movie()
        XCTAssertEqual(file.names.last, "moov")
        XCTAssertEqual(try XCTUnwrap(file.tracks.first).samples().count, 9000)
        XCTAssertEqual(length(try XCTUnwrap(file.tracks.first)), 300_000)
    }

    func testTurnedCameraFramesAreStoredUpright() throws {
        for (turn, size, corner) in [(PlatformVideoFrame.Turn.quarter, (48, 64), 47), (.half, (64, 48), 64 * 48 - 1), (.threeQuarters, (48, 64), 48 * 63)] {
            let source = try frame(turn: turn), writer = try XCTUnwrap(self.writer(PlatformMovieFormat(source)))
            XCTAssertEqual(append { writer.append(source, at: try! time(0)) }, .written)
            let stored = try XCTUnwrap(encoder?.frames.first)
            XCTAssertEqual([stored.width, stored.height, stored.planes.firstIndex(of: 235)], [size.0, size.1, corner])
            XCTAssertEqual(stored.look, PlatformVideoFrame.Look())
            writer.cancel()
        }
    }

    func testDroppedFramesLeaveTheOthersInPlace() throws {
        prepare = { ($0.drops, $0.profile) = ([2, 3], 66) }
        let file = try write([0, 20, 40, 60, 80, 100], until: 120)
        XCTAssertEqual(try XCTUnwrap(file.tracks.first).samples().map { $0.decoded + $0.delay }, [0, 1, 4, 5].map { $0 * 3000 })
    }

    func testABusyEncoderIsNotFloodedAndASlowStartIsWaitedFor() throws {
        prepare = { $0.isStuck = true }
        let stuck = try XCTUnwrap(self.writer()), shown = try frame()
        for index in 0 ..< 4 { XCTAssertEqual(stuck.append(shown, at: try time(Int64(index))), .written) }
        XCTAssertEqual(stuck.append(shown, at: try time(4)), .skipped)
        encoder?.release(1)
        XCTAssertEqual(stuck.append(shown, at: try time(4)), .written)
        for _ in 0 ..< 100 { XCTAssertEqual(stuck.append(shown, at: try time(5)), .skipped); Thread.sleep(forTimeInterval: 0.002) }
        stuck.cancel()
        prepare = { $0.holds = 20 }
        let slow = try XCTUnwrap(self.writer())
        for index in 0 ..< 30 { XCTAssertEqual(append { slow.append(shown, at: try! time(Int64(index) * 20)) }, .written) }
        XCTAssertTrue(finish(slow, at: try time(600)))
        XCTAssertEqual(try XCTUnwrap(try movie().tracks.first).samples().count, 30)
    }

    func testDuplicateFinishDoesNotCancelInFlightExport() throws {
        let inFinish = DispatchSemaphore(value: 0), allowClose = DispatchSemaphore(value: 0)
        prepare = { $0.isStuck = true; $0.onFinish = { inFinish.signal(); _ = allowClose.wait(timeout: .now() + 5) } }
        defer { encoder?.onFinish = nil; allowClose.signal() }
        let writer = try XCTUnwrap(self.writer()), shown = try frame()
        for index in 0 ..< 4 { XCTAssertEqual(writer.append(shown, at: try time(Int64(index) * 20)), .written) }
        let first = expectation(description: "first"); var firstResult = false
        writer.finish(at: try time(80)) { firstResult = $0; first.fulfill() }
        XCTAssertEqual(inFinish.wait(timeout: .now() + 5), .success)
        XCTAssertFalse(finish(writer, at: try time(80)))
        XCTAssertEqual(encoder?.isInvalidated, false)
        encoder?.release(); allowClose.signal()
        wait(for: [first], timeout: 5); XCTAssertTrue(firstResult)
        XCTAssertEqual(try XCTUnwrap(try movie().tracks.first).samples().count, 4)
    }

    func testFinishTimesOutWhileAnEncoderIsStuck() throws {
        let started = DispatchSemaphore(value: 0), resume = DispatchSemaphore(value: 0)
        prepare = { $0.onFinish = { started.signal(); _ = resume.wait(timeout: .now() + 5) } }
        defer { resume.signal() }
        let writer = try XCTUnwrap(self.writer()), shown = try frame()
        for index in 0 ..< 20 { XCTAssertEqual(writer.append(shown, at: try time(Int64(index) * 20)), .written) }
        let done = expectation(description: "timed out")
        done.assertForOverFulfill = true
        writer.finish(at: try time(400), timeout: 0.25) { XCTAssertFalse($0); done.fulfill() }
        XCTAssertEqual(started.wait(timeout: .now() + 2), .success)
        wait(for: [done], timeout: 2)
        XCTAssertEqual(encoder?.isInvalidated, true)
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
    }

    func testAFailedOrCancelledFilmLeavesNoFile() throws {
        prepare = { $0.failsAt = 30 }
        let shown = try frame(), failing = try XCTUnwrap(self.writer())
        for index in 0 ..< 31 { _ = append { failing.append(shown, at: try! time(Int64(index) * 20)) } }
        XCTAssertEqual(append { failing.append(shown, at: try! time(620)) }, .failed)
        XCTAssertFalse(finish(failing, at: try time(700)))
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
        prepare = { _ in }
        let cancelled = try XCTUnwrap(self.writer())
        for index in 0 ..< 40 { XCTAssertEqual(append { cancelled.append(shown, at: try! time(Int64(index) * 20)) }, .written) }
        cancelled.cancel()
        XCTAssertEqual(encoder?.isInvalidated, true)
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
        XCTAssertEqual(cancelled.append(shown, at: try time(900)), .failed)
        XCTAssertFalse(finish(cancelled, at: try time(900)))
        var forgotten = self.writer()
        for index in 0 ..< 40 { XCTAssertEqual(append { forgotten!.append(shown, at: try! time(Int64(index) * 20)) }, .written) }
        forgotten = nil
        for _ in 0 ..< 200 where FileManager.default.fileExists(atPath: url.path) { Thread.sleep(forTimeInterval: 0.01) }
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
    }

    func testACancelledFilmDoesNotRemoveAFileThatItNeverOpened() throws {
        try Data([1, 2, 3]).write(to: url)
        let writer = try XCTUnwrap(self.writer(.init(width: 64, height: 48, look: .init(), soundRate: 48_000)))
        XCTAssertNotNil(soundEncoder)
        writer.cancel()
        withExtendedLifetime(writer) { XCTAssertNil(soundEncoder) }
        let occupied = try XCTUnwrap(self.writer())
        XCTAssertEqual(occupied.append(try frame(), at: try time(0)), .written)
        XCTAssertFalse(finish(occupied, at: try time(20)))
        XCTAssertEqual(try Data(contentsOf: url), Data([1, 2, 3]))
    }

    func testAStreamingWriterLeavesAnotherFileAtTheSamePathAlone() throws {
        let other = Data([1, 2, 3]), moved = url.appendingPathExtension("old")
        for replace in [false, true] {
            let writer = try XCTUnwrap(self.writer(growth: { [url] size, header in
                if replace, size == header {
                    XCTAssertNotNil(try? FileManager.default.moveItem(at: url, to: moved))
                    XCTAssertNotNil(try? other.write(to: url, options: .withoutOverwriting))
                }
            }))
            if !replace { try other.write(to: url) }
            XCTAssertEqual(writer.append(try frame(), at: try time(0)), .written)
            XCTAssertFalse(finish(writer, at: try time(20)))
            XCTAssertEqual(try Data(contentsOf: url), other)
            try FileManager.default.removeItem(at: url)
        }
    }

    func testCancellationReleasesTheFileWhileTheSoundEncoderIsStuck() throws {
        let started = DispatchSemaphore(value: 0), resume = DispatchSemaphore(value: 0)
        prepareSound = { $0.onEncode = { started.signal(); _ = resume.wait(timeout: .now() + 5) } }
        defer { resume.signal() }
        let writer = try XCTUnwrap(self.writer(.init(width: 64, height: 48, look: .init(), soundRate: 48_000)))
        let picture = try frame()
        for index in 0 ..< 20 { XCTAssertEqual(writer.append(picture, at: try time(Int64(index) * 20)), .written) }
        XCTAssertEqual(writer.append(sound: tone(1024, channels: 1)), .written)
        XCTAssertEqual(started.wait(timeout: .now() + 5), .success)
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))
        let start = PlatformClock.now
        writer.cancel()
        XCTAssertLessThan(PlatformClock.now - start, 1)
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
        try Data([7]).write(to: url)
        resume.signal()
        XCTAssertFalse(finish(writer, at: try time(400)))
        XCTAssertEqual(try Data(contentsOf: url), Data([7]))
    }

    func testAFilmOfAnySizeGetsOneThatCanBeEncoded() throws {
        for (shown, turn, film) in [((33, 21), .none, (34, 22)), ((33, 21), .quarter, (22, 34)), ((6, 3), .none, (32, 16)), ((3850, 20), .none, (3840, 20)), ((64, 48), .none, (64, 48))] as [((Int, Int), PlatformVideoFrame.Turn, (Int, Int))] {
            let first = try frame(shown.0, shown.1, turn: turn), writer = try XCTUnwrap(self.writer(PlatformMovieFormat(first)))
            XCTAssertEqual(append { writer.append(first, at: try! time(0)) }, .written)
            XCTAssertTrue(finish(writer, at: try time(20)))
            let encoder = try XCTUnwrap(encoder)
            XCTAssertEqual([encoder.configuration.width, encoder.configuration.height], [film.0, film.1])
            XCTAssertEqual(encoder.frames.map { [$0.width, $0.height] }, [[film.0, film.1]])
            try FileManager.default.removeItem(at: url)
        }
        for (shown, film) in [((1, 40), (16, 640)), ((853, 480), (854, 480)), ((3456, 2234), (3342, 2160)), ((4096, 2160), (3840, 2026)), ((3840, 2160), (3840, 2160))] {
            XCTAssertTrue(PlatformH264EncoderConfiguration.size(nearest: shown.0, shown.1) == film, "\(shown)")
        }
    }

    func testFormatsThatNoEncoderTakesAreRefused() throws {
        XCTAssertNil(writer(PlatformMovieFormat(width: 0, height: 48, look: .init())))
        XCTAssertNil(writer(PlatformMovieFormat(width: 64, height: 48, look: .init(), soundRate: 48_000, soundChannels: 3)))
        XCTAssertNil(writer(PlatformMovieFormat(width: 64, height: 48, look: .init(), soundRate: 0)))
        XCTAssertNil(PortableMovieWriter(url, Self.standardFormat, PlatformMovieEncoders(picture: { _ in nil }, sound: { _ in nil }, sample: { Shot($0, $1) })))
        XCTAssertNotNil(writer(PlatformMovieFormat(width: 64, height: 48, look: .init(), videoKilobits: .max)))
        XCTAssertEqual(encoder?.configuration.bitRate, 50_000_000)
        let writer = try XCTUnwrap(self.writer())
        XCTAssertEqual(writer.append(try frame(128, 48), at: try time(0)), .failed)
        XCTAssertFalse(finish(writer, at: try time(20)))
    }

    func testAnEditedFilmIsExportedToAFile() throws {
        let movies = FixtureMovies()
        let encoders = PlatformMovieEncoders(picture: { Encoder($0) }, sound: { Sounds($0) }, sample: { Shot($0, $1) })
        let editing = PortableMediaEditing.fixture(movies) { PortableMovieWriter($0, $1, encoders) }
        movies.movies["clip"] = FixtureMovies.Movie(frames: 10, size: (64, 48), sounds: [(48_000, 2, 1, { index, channel in Float(sin(Double(index) * 0.05)) * (channel == 0 ? 0.5 : 0.25) })])
        let clip = try XCTUnwrap(editing.trimmedVideo(url: FixtureMovies.url("clip"), start: 0.2, end: 0.7, includeAudio: true))
        XCTAssertTrue(movieFinished { editing.transcode(clip, to: url, videoBitRate: 500_000, audio: PlatformAACEncoderConfiguration(outputSampleRate: 44_100, outputChannels: 2, bitRate: 128_000), completion: $0) })
        let tracks = try movie().tracks
        XCTAssertEqual(tracks.count, 2)
        for track in tracks { XCTAssertEqual(length(track), 500, accuracy: 1) }
    }
}
