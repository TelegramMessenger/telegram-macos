import Foundation
import PlatformTestSupport
import XCTest
@testable import PlatformServices

final class PortableMovieWriterTests: XCTestCase {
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
            var configuration = PortableMovieWriterTests.configuration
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
        private let rate: Double
        private var frames = 0.0
        private var packets: Int64 = 0

        init(_ configuration: PlatformAACEncoderConfiguration) { rate = Double(configuration.outputSampleRate) }

        func prepareBuffer(from sampleBuffer: AnyObject) -> PlatformAudioBuffer? { PlatformAudioSampleBuffer(sampleBuffer) }

        func encode(_ buffer: PlatformAudioBuffer) -> [Data]? {
            frames += Double(buffer.frameCount) * rate / buffer.sampleRate
            return take(Int64(frames / 1024))
        }

        func finish() -> [Data]? { frames > 0 ? take(Int64((frames / 1024).rounded(.up)) + 1) : [] }

        private func take(_ count: Int64) -> [Data] {
            defer { packets = max(packets, count) }
            return (packets ..< max(packets, count)).map { Data(repeating: 0x21, count: 2 + Int($0 % 3)) }
        }
    }

    private static let configuration = Data([1, 0x64, 0, 0x1f, 0xff, 0xe1, 0, 4, 0x67, 0x64, 0, 1, 0xac, 0xb2, 1, 0, 4, 0x68, 0xeb, 0xec, 0xb2])
    private static let standardFormat = PlatformMovieFormat(width: 64, height: 48, look: .init())
    private lazy var url = temporaryFolder("movie-").appendingPathComponent("movie.mp4")
    private var encoder: Encoder?
    private var asked: PlatformAACEncoderConfiguration?
    private var prepare: (Encoder) -> Void = { _ in }

    private func writer(_ format: PlatformMovieFormat = PortableMovieWriterTests.standardFormat, destination: URL? = nil, growth: ((Int64, Int64) -> Void)? = nil) -> PortableMovieWriter? {
        PortableMovieWriter(url, format, PlatformMovieEncoders(
            picture: { let encoder = Encoder($0); self.prepare(encoder); self.encoder = encoder; return encoder },
            sound: { self.asked = $0; return Sounds($0) },
            sample: { Shot($0, $1) }), destination: destination, growth: growth)
    }

    private func frame(_ width: Int = 64, _ height: Int = 48, turn: PlatformVideoFrame.Turn = .none) throws -> PlatformVideoFrame {
        var planes = [UInt8](repeating: 16, count: PlatformVideoFrame.bytes(width: width, height: height))
        planes[0] = 235
        return try XCTUnwrap(PlatformVideoFrame(width: width, height: height, look: .init(turn: turn), planes: planes))
    }

    private func time(_ ticks: Int64, _ scale: Int32 = 600) throws -> PlatformVideoTime { try XCTUnwrap(PlatformVideoTime(ticks: ticks, timescale: scale)) }

    private func finish(_ writer: PortableMovieWriter, at end: PlatformVideoTime) -> Bool {
        let done = expectation(description: "finished")
        var result = false
        writer.finish(at: end) { result = $0; done.fulfill() }
        wait(for: [done], timeout: 20)
        return result
    }

    private func append(_ body: () -> PlatformMovieAnswer) -> PlatformMovieAnswer {
        for _ in 0 ..< 2000 {
            let answer = body()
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

    private func length(_ track: Boxes) -> Int { track.table("elst", width: 3).reduce(0) { $0 + $1[0] } }

    private func lengthForFFmpeg(_ track: Boxes) throws -> Int {
        let header = try XCTUnwrap(track.range("mdhd"))
        return min(track.number(header.lowerBound + 16), track.table("stts", width: 2).reduce(0) { $0 + $1[0] * $1[1] })
    }

    func testUnevenFramesKeepTheirTimesAndTheLastOneLastsUntilTheEnd() throws {
        let format = PlatformMovieFormat(width: 64, height: 48, look: .init(), videoKilobits: 700), times: [Int64] = [0, 20, 25, 300, 310]
        prepare = { $0.profile = 66 }
        let writer = try XCTUnwrap(self.writer(format))
        for ticks in times { XCTAssertEqual(append { writer.append(try! frame(), at: try! time(ticks)) }, .written) }
        XCTAssertTrue(finish(writer, at: try time(900)))
        let track = try XCTUnwrap(try movie().tracks.first)
        XCTAssertEqual(try movie().tracks.count, 1)
        XCTAssertEqual(try track.samples().map { $0.decoded + $0.delay }, times.map { $0 * 150 })
        XCTAssertEqual(length(track), 1500)
        XCTAssertEqual(encoder?.configuration.bitRate, 700_000)
    }

    func testReorderedFramesAreShownInOrder() throws {
        prepare = { $0.holds = 4 }
        let writer = try XCTUnwrap(self.writer())
        for index in 0 ..< 43 { XCTAssertEqual(append { writer.append(try! frame(), at: try! time(Int64(index) * 20)) }, .written) }
        XCTAssertTrue(finish(writer, at: try time(860)))
        let file = try movie(), samples = try XCTUnwrap(file.tracks.first).samples()
        XCTAssertEqual(samples.count, 43)
        XCTAssertTrue(samples.contains { $0.delay > 0 })
        let shown = samples.sorted { $0.decoded + $0.delay < $1.decoded + $1.delay }
        XCTAssertEqual(shown.map { file.bytes[$0.position + 4] }, (0 ..< 43).map(UInt8.init))
        let first = try XCTUnwrap(shown.first)
        XCTAssertEqual(shown.map { $0.decoded + $0.delay - first.decoded - first.delay }, (0 ..< 43).map { $0 * 3000 })
        XCTAssertEqual(length(try XCTUnwrap(file.tracks.first)), 1434, accuracy: 1)
    }

    func testUnevenReorderedFramesLastUntilTheEndWithAndWithoutSound() throws {
        let times = (0 ..< 15).map { Int64($0) * 58 + [0, 17, 4, 25][$0 % 4] }
        for soundRate in [nil, 48_000] as [Int?] {
            prepare = { $0.holds = 4 }
            let writer = try XCTUnwrap(self.writer(PlatformMovieFormat(width: 64, height: 48, look: .init(), soundRate: soundRate)))
            for ticks in times {
                XCTAssertEqual(append { writer.append(try! frame(), at: try! time(ticks)) }, .written)
                if soundRate != nil { XCTAssertEqual(append { writer.append(sound: tone(4800, channels: 1)) }, .written) }
            }
            XCTAssertTrue(finish(writer, at: try time(900)))
            let file = try movie(), track = try XCTUnwrap(file.tracks.first), samples = try track.samples()
            XCTAssertEqual(file.tracks.count, soundRate == nil ? 1 : 2)
            let shown = samples.map { $0.decoded + $0.delay }.sorted(), first = try XCTUnwrap(shown.first), last = try XCTUnwrap(shown.last)
            XCTAssertEqual(shown.map { $0 - first }, times.map { $0 * 150 })
            XCTAssertEqual(try lengthForFFmpeg(track), 135_000)
            XCTAssertLessThan(last - first, Int64(try lengthForFFmpeg(track)))
            XCTAssertEqual(length(track), 1500)
        }
    }

    func testAnEncoderThatStartsToReorderLateIsWritten() throws {
        prepare = { ($0.holds, $0.holdsAfter) = (4, 20) }
        let writer = try XCTUnwrap(self.writer())
        for index in 0 ..< 40 { XCTAssertEqual(append { writer.append(try! frame(), at: try! time(Int64(index) * 20)) }, .written) }
        XCTAssertTrue(finish(writer, at: try time(800)))
        let file = try movie(), shown = try XCTUnwrap(file.tracks.first).samples().sorted { $0.decoded + $0.delay < $1.decoded + $1.delay }
        XCTAssertEqual(shown.map { file.bytes[$0.position + 4] }, (0 ..< 40).map(UInt8.init))
        XCTAssertEqual(length(try XCTUnwrap(file.tracks.first)), 1334, accuracy: 1)
    }

    func testAFrameAtTheTimeOfTheLastOneIsLeftOut() throws {
        prepare = { $0.profile = 66 }
        let writer = try XCTUnwrap(self.writer())
        for ticks: Int64 in [0, 235, 23_520_000, 23_520_100, 47_040_000] { XCTAssertEqual(append { writer.append(try! frame(), at: try! time(ticks, 705_600_000)) }, .written) }
        XCTAssertTrue(finish(writer, at: try time(60)))
        XCTAssertEqual(encoder?.frames.count, 3)
        XCTAssertEqual(try XCTUnwrap(try movie().tracks.first).samples().map { $0.decoded + $0.delay }, [0, 3000, 6000])
    }

    func testStereoSoundKeepsItsChannelsBitRateAndLength() throws {
        let format = PlatformMovieFormat(width: 64, height: 48, look: .init(), soundRate: 44_100, audioKilobits: 128, soundChannels: 2, expectedSeconds: 2, cancellation: PlatformMovieCancellation { false })
        let writer = try XCTUnwrap(self.writer(format))
        for index in 0 ..< 60 {
            XCTAssertEqual(append { writer.append(try! frame(), at: try! time(Int64(index) * 20)) }, .written)
            XCTAssertEqual(append { writer.append(sound: tone(1470, channels: 2)) }, .written)
        }
        XCTAssertTrue(finish(writer, at: try time(1200)))
        XCTAssertEqual(asked, PlatformAACEncoderConfiguration(outputSampleRate: 44_100, outputChannels: 2, bitRate: 128_000, cancellation: format.cancellation))
        XCTAssertEqual(encoder?.configuration.cancellation, format.cancellation)
        let file = try movie()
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
        let writer = try XCTUnwrap(self.writer(PlatformMovieFormat(width: 64, height: 48, look: .init(), soundRate: 48_000)))
        XCTAssertEqual(append { writer.append(try! frame(), at: try! time(0)) }, .written)
        XCTAssertTrue(finish(writer, at: try time(300)))
        XCTAssertEqual(try movie().tracks.count, 1)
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
        let writer = try XCTUnwrap(self.writer())
        for index in 0 ..< 6 { XCTAssertEqual(append { writer.append(try! frame(), at: try! time(Int64(index) * 20)) }, .written) }
        XCTAssertTrue(finish(writer, at: try time(120)))
        XCTAssertEqual(try XCTUnwrap(try movie().tracks.first).samples().map { $0.decoded + $0.delay }, [0, 1, 4, 5].map { $0 * 3000 })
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

    private func clip(_ count: Int, sounds: Int? = nil) throws -> HeadlessClip {
        let shown = try frame(96, 8), times = try (0 ..< count).map { try time(Int64($0) * 20) }
        return HeadlessClip(pictures: times.map { Shot(shown, $0) },
                            sounds: times.prefix(sounds ?? count).map { PlatformAudioSample(samples: [Float](repeating: 0.25, count: 2940), channels: 2, sampleRate: 44_100, time: $0) })
    }

    private static let clipFormat = PlatformMovieFormat(width: 96, height: 8, look: .init(), soundRate: 44_100, soundChannels: 2, expectedSeconds: 2)

    func testAReaderFillsAGrowingFileThatMovesIntoPlace() throws {
        let destination = url.appendingPathExtension("saved"), clip = try clip(60)
        defer { try? FileManager.default.removeItem(at: destination) }
        prepare = { $0.holds = 12 }
        var growth: [(size: Int64, header: Int64)] = [], upload: FileHandle?
        let writer = try XCTUnwrap(self.writer(Self.clipFormat, destination: destination) { [url] in
            growth.append(($0, $1))
            if upload == nil { upload = PlatformRegularFiles().openReadOnlyWithIdentity(url.path, maximumBytes: .max)?.handle }
        })
        XCTAssertTrue(writer.append(from: clip))
        XCTAssertTrue(finish(writer, at: try time(1200)))
        XCTAssertEqual([encoder?.configuration.width, encoder?.configuration.height], [96, 8])
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
        let file = Boxes([UInt8](try Data(contentsOf: destination))), header = try XCTUnwrap(growth.first?.header)
        XCTAssertEqual(try file.tracks.map { try $0.samples().count }, [60, 88])
        for track in file.tracks { XCTAssertEqual(length(track), 2000, accuracy: 1) }
        XCTAssertEqual(growth.first?.size, header)
        XCTAssertEqual(growth.last?.size, Int64(file.bytes.count))
        XCTAssertTrue(growth.allSatisfy { $0.header == header })
        XCTAssertEqual(try XCTUnwrap(upload).readToEnd(), Data(file.bytes))
    }

    func testSoundThatEndsEarlyIsWrittenBesideItsPictures() throws {
        let writer = try XCTUnwrap(self.writer(Self.clipFormat) { _, _ in })
        XCTAssertTrue(writer.append(from: try clip(330, sounds: 15)))
        XCTAssertTrue(finish(writer, at: try time(6600)))
        let samples = try movie().tracks.map { try $0.samples() }
        XCTAssertEqual(samples.map(\.count), [330, 23])
        XCTAssertLessThan(try XCTUnwrap(samples[1].last).position, samples[0][30].position)
    }

    func testAFilmThatStopsWhileAReaderFillsItLeavesNoFile() throws {
        for stops in [{ $0.cancel() }, { _ in self.encoder?.failsAt = 0 }] as [(PortableMovieWriter) -> Void] {
            let clip = try clip(60), isOpen = DispatchSemaphore(value: 0)
            let writer = try XCTUnwrap(self.writer(Self.clipFormat) { _, _ in isOpen.signal() })
            clip.onRead = { [url] in
                guard clip.position == 40, FileManager.default.fileExists(atPath: url.path) || isOpen.wait(timeout: .now() + 10) == .success else { return }
                XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))
                stops(writer)
            }
            XCTAssertFalse(writer.append(from: clip))
            XCTAssertLessThan(clip.position, 60)
            writer.cancel()
            XCTAssertEqual(encoder?.isInvalidated, true)
            XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
        }
    }

    func testAnotherFileAtThePathOfAGrowingOneStays() throws {
        let destination = url.appendingPathExtension("saved"), other = Data([1, 2, 3])
        for finishes in [true, false] {
            let isOpen = expectation(description: "opened")
            isOpen.assertForOverFulfill = false
            let writer = try XCTUnwrap(self.writer(Self.clipFormat, destination: destination) { _, _ in isOpen.fulfill() })
            XCTAssertTrue(writer.append(from: try clip(30)))
            wait(for: [isOpen], timeout: 10)
            try FileManager.default.removeItem(at: url)
            try other.write(to: url)
            if finishes { XCTAssertFalse(finish(writer, at: try time(600))) } else { writer.cancel() }
            XCTAssertEqual(try Data(contentsOf: url), other)
            XCTAssertFalse(FileManager.default.fileExists(atPath: destination.path))
        }
    }

    func testACancelledFilmDoesNotRemoveAFileThatItNeverOpened() throws {
        try Data([1, 2, 3]).write(to: url)
        let writer = try XCTUnwrap(self.writer())
        writer.cancel()
        XCTAssertEqual(try Data(contentsOf: url), Data([1, 2, 3]))
    }

    #if !os(Windows)
    func testAFilmThatDoesNotFitOnTheDiskFails() throws {
        XCTAssertTrue(try isWritten(upTo: .max))
        let full = try Data(contentsOf: url).count, previous = signal(SIGXFSZ, SIG_IGN)
        defer { signal(SIGXFSZ, previous) }
        for limit in [0, 40, 66_000, full - 1, full] {
            XCTAssertEqual(try isWritten(upTo: limit), limit == full, "\(limit) of \(full)")
            XCTAssertEqual(FileManager.default.fileExists(atPath: url.path), limit == full)
        }
    }

    private func isWritten(upTo limit: Int) throws -> Bool {
        var original = rlimit()
        #if canImport(Glibc)
        let resource = __rlimit_resource_t(RLIMIT_FSIZE.rawValue)
        #else
        let resource = RLIMIT_FSIZE
        #endif
        XCTAssertEqual(getrlimit(resource, &original), 0)
        var limited = original
        limited.rlim_cur = min(rlim_t(limit), original.rlim_max)
        XCTAssertEqual(setrlimit(resource, &limited), 0)
        defer { XCTAssertEqual(setrlimit(resource, &original), 0) }
        let writer = try XCTUnwrap(self.writer(Self.clipFormat))
        return writer.append(from: try clip(60)) && finish(writer, at: try time(1200))
    }
    #endif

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
        let movies = FixtureMovies(), done = expectation(description: "exported")
        let encoders = PlatformMovieEncoders(picture: { Encoder($0) }, sound: { Sounds($0) }, sample: { Shot($0, $1) })
        let editing = PortableMediaEditing.fixture(movies) { PortableMovieWriter($0, $1, encoders) }
        movies.movies["clip"] = FixtureMovies.Movie(frames: 10, size: (64, 48), sounds: [(48_000, 2, 1, { index, channel in Float(sin(Double(index) * 0.05)) * (channel == 0 ? 0.5 : 0.25) })])
        let clip = try XCTUnwrap(editing.trimmedVideo(url: FixtureMovies.url("clip"), start: 0.2, end: 0.7, includeAudio: true))
        var written = false
        let export = editing.transcode(clip, to: url, videoBitRate: 500_000, audio: PlatformAACEncoderConfiguration(outputSampleRate: 44_100, outputChannels: 2, bitRate: 128_000)) { written = $0; done.fulfill() }
        withExtendedLifetime(export) { wait(for: [done], timeout: 20) }
        XCTAssertTrue(written)
        let tracks = try movie().tracks
        XCTAssertEqual(tracks.count, 2)
        for track in tracks { XCTAssertEqual(length(track), 500, accuracy: 1) }
    }
}

struct Boxes {
    private static let containers: Set<String> = ["trak", "mdia", "minf", "stbl", "edts"]
    let bytes: [UInt8]
    private(set) var entries: [(name: String, range: Range<Int>)] = []

    init(_ bytes: [UInt8], in range: Range<Int>? = nil) {
        self.bytes = bytes
        read(range ?? 0 ..< bytes.count, deep: range != nil)
    }

    private mutating func read(_ range: Range<Int>, deep: Bool) {
        var start = range.lowerBound
        while start + 8 <= range.upperBound {
            let size = number(start)
            guard size >= 8, start + size <= range.upperBound else { return }
            let name = String(decoding: bytes[start + 4 ..< start + 8], as: UTF8.self)
            entries.append((name, start + 8 ..< start + size))
            if deep, Self.containers.contains(name) { read(start + 8 ..< start + size, deep: true) }
            start += size
        }
    }

    var names: [String] { entries.map(\.name) }
    var tracks: [Boxes] {
        guard let movie = range("moov") else { return [] }
        return Boxes(bytes, in: movie).entries.filter { $0.name == "trak" }.map { Boxes(bytes, in: $0.range) }
    }

    func number(_ start: Int) -> Int { bytes[start ..< start + 4].reduce(0) { $0 << 8 | Int($1) } }
    func range(_ name: String) -> Range<Int>? { entries.first { $0.name == name }?.range }
    func size(_ name: String) -> Int { range(name).map { $0.count + 8 } ?? 0 }
    func body(_ name: String) -> [UInt8] { range(name).map { Array(bytes[$0]) } ?? [] }
    func table(_ name: String, width: Int, headerSize: Int = 8) -> [[Int]] {
        guard let range = range(name) else { return [] }
        return stride(from: range.lowerBound + headerSize, to: range.upperBound, by: width * 4).map { row in (0 ..< width).map { number(row + $0 * 4) } }
    }

    func samples() throws -> [(position: Int, size: Int, decoded: Int64, delay: Int64)] {
        let sizes = table("stsz", width: 1, headerSize: 12).map { $0[0] }
        let durations = table("stts", width: 2).flatMap { Array(repeating: Int64($0[1]), count: $0[0]) }
        let delays = table("ctts", width: 2).flatMap { Array(repeating: Int64($0[1]), count: $0[0]) }
        let offsets = table("stco", width: 1).map { $0[0] }
        let groups = table("stsc", width: 3)
        var samples: [(position: Int, size: Int, decoded: Int64, delay: Int64)] = []
        var decoded: Int64 = 0
        for (chunk, offset) in offsets.enumerated() {
            var position = offset
            for _ in 0 ..< (try XCTUnwrap(groups.last { $0[0] <= chunk + 1 }))[1] {
                let index = samples.count
                samples.append((position, sizes[index], decoded, delays.isEmpty ? 0 : delays[index]))
                position += sizes[index]
                decoded += durations[index]
            }
        }
        XCTAssertEqual(samples.count, sizes.count)
        return samples
    }
}
