import Foundation
import IsolatedProcess
import IsolatedServiceChecks
import MediaDecodeValidation
import PlatformServices
import XCTest
@testable import MediaDecodeXPC

final class MediaEncodeTests: MediaDecodeHelperTestCase {
    private lazy var helper = Self.service()
    private lazy var url = output("mp4")
    private let lock = NSLock()
    private var outputs: [PlatformH264Output] = []
    private var received: [PlatformH264Output] { lock.withLock { outputs } }

    private static func planes(_ index: Int, _ width: Int, _ height: Int) -> [UInt8] {
        let phase = Double(index) * 2.5
        func shade(_ x: Int, _ y: Int, _ across: Double, _ down: Double, _ depth: Double) -> UInt8 { UInt8(128 + depth * sin((Double(x) + phase) * across) * cos((Double(y) - phase) * down)) }
        var result: [UInt8] = []
        for y in 0 ..< height { for x in 0 ..< width { result.append(shade(x, y, 0.04, 0.05, 90)) } }
        for depth in [60.0, -45.0] { for y in 0 ..< height / 2 { for x in 0 ..< width / 2 { result.append(shade(x * 2, y * 2, 0.02, 0.03, depth)) } } }
        return result
    }

    private static func tone(rate: Int, count: Int, channels: Int) -> [Float] {
        let angle = 2 * Double.pi * 440 / Double(rate)
        return (0 ..< count).flatMap { index in (0 ..< channels).map { channel in Float(0.4 * sin(angle * Double((channel + 1) * index))) } }
    }

    private static func power(_ samples: [Float], at frequency: Double, rate: Int) -> Double {
        let angle = 2 * Double.pi * frequency / Double(rate)
        let sums = samples.enumerated().reduce(into: (0.0, 0.0)) { sum, sample in
            sum.0 += Double(sample.element) * cos(angle * Double(sample.offset))
            sum.1 += Double(sample.element) * sin(angle * Double(sample.offset))
        }
        return 2 * (sums.0 * sums.0 + sums.1 * sums.1).squareRoot() / Double(samples.count)
    }

    private func configuration(_ width: Int = 64, _ height: Int = 48, interval: Int = 5, bitRate: Int = 200_000, timescale: Int32 = 90_000) -> PlatformH264EncoderConfiguration {
        PlatformH264EncoderConfiguration(width: width, height: height, frameRate: 30, keyFrameInterval: interval, bitRate: bitRate, timescale: timescale)
    }

    private func sample(_ index: Int, _ width: Int = 64, _ height: Int = 48, look: PlatformVideoFrame.Look = .init()) throws -> MediaEncodeSample {
        MediaEncodeSample(frame: try XCTUnwrap(PlatformVideoFrame(width: width, height: height, look: look, planes: Self.planes(index, width, height))), time: try XCTUnwrap(PlatformVideoTime(ticks: Int64(index * 1001), timescale: 30_000)))
    }

    private func encode(_ sample: PlatformVideoBuffer, _ encoder: MediaEncodePictures) -> Bool { encoder.encode(sample) { output in self.lock.withLock { self.outputs.append(output) } } }

    func testEveryPictureGivesOneFrameInOrder() throws {
        let encoder = try XCTUnwrap(MediaEncodePictures(configuration(), service: helper))
        for index in 0 ..< 23 { XCTAssertTrue(encode(try sample(index), encoder)) }
        encoder.finish()
        let frames = received.compactMap { output -> PlatformH264Frame? in if case let .frame(frame) = output { return frame } else { return nil } }
        XCTAssertEqual(frames.map(\.presentationTime), (0 ..< 23).map { Int64($0 * 3003) })
        XCTAssertEqual(frames.map(\.isKeyFrame), (0 ..< 23).map { $0 % 5 == 0 })
        let header = try XCTUnwrap(frames.first?.decoderConfiguration)
        XCTAssertEqual([header[0], header[1], header[4], header[5]], [1, 100, 0xFF, 0xE1])
        for frame in frames {
            XCTAssertEqual(frame.decoderConfiguration, header)
            var bytes = [UInt8](frame.data)[...], kinds: [UInt8] = []
            while bytes.count > 4 {
                let count = bytes.prefix(4).reduce(0) { $0 << 8 | Int($1) }
                kinds.append(bytes[bytes.startIndex + 4] & 0x1F)
                bytes = bytes.dropFirst(4 + count)
            }
            XCTAssertTrue(bytes.isEmpty)
            XCTAssertEqual(kinds.filter { $0 != 6 }, [frame.isKeyFrame ? 5 : 1])
        }
        XCTAssertFalse(encode(try sample(30), encoder))
    }

    func testOnlyPicturesThatFitAreTaken() throws {
        let encoder = try XCTUnwrap(MediaEncodePictures(configuration(), service: helper)), look = PlatformVideoFrame.Look(matrix: .bt601)
        XCTAssertNil(encoder.prepareBuffer(from: helper))
        XCTAssertNil(encoder.prepareBuffer(from: try sample(0, 48)))
        XCTAssertNil(encoder.prepareBuffer(from: try sample(0, look: .init(turn: .quarter))))
        XCTAssertTrue(encode(try sample(3, look: look), encoder))
        XCTAssertFalse(encode(try sample(3, look: look), encoder))
        XCTAssertFalse(encode(try sample(2, look: look), encoder))
        XCTAssertFalse(encode(try sample(4), encoder))
        XCTAssertTrue(encode(try sample(4, look: look), encoder))
        encoder.finish()
        encoder.finish()
        XCTAssertEqual(received.count, 2)
        for output in received { if case .frame = output {} else { XCTFail("\(output)") } }
        for bad in [configuration(65), configuration(64, 0), configuration(14), configuration(3842), configuration(2162, 2162), configuration(interval: 0), configuration(bitRate: 0), configuration(timescale: 0), configuration(interval: .max)] {
            XCTAssertNil(MediaEncodePictures(bad, service: helper), "\(bad)")
        }
        for (width, height) in [(16, 16), (3840, 2160), (2160, 3840), (1920, 1080)] { XCTAssertNotNil(MediaEncodePictures(configuration(width, height), service: helper)) }
    }

    func testAnEncoderThatIsInvalidatedOrLosesItsHelperStops() throws {
        let encoder = try XCTUnwrap(MediaEncodePictures(configuration(1280, 720), service: helper)), pictures = try (0 ..< 4).map { try sample($0, 1280, 720) }
        for picture in pictures { XCTAssertTrue(encode(picture, encoder)) }
        encoder.invalidate()
        XCTAssertFalse(encode(try sample(9, 1280, 720), encoder))
        encoder.finish()
        XCTAssertEqual(received.count, 4)
        XCTAssertEqual(received.last, .dropped)
        let other = try XCTUnwrap(MediaEncodePictures(configuration(), service: helper))
        XCTAssertTrue(encode(try sample(0), other))
        while received.count < 5 { Thread.sleep(forTimeInterval: 0.01) }
        for process in HelperProcesses.running(IsolatedHelper.mediaDecode.name) { XCTAssertTrue(HelperProcesses.end(process)) }
        _ = encode(try sample(1), other)
        other.finish()
        XCTAssertEqual(received.last, .failed)
        XCTAssertNotNil(MediaEncodePictures(configuration(), service: helper))
    }

    func testSeveralEncodersWorkSideBySideInOneHelper() throws {
        let helper = helper, encoders = (0 ..< 4).compactMap { _ in MediaEncodePictures(configuration(640, 360), service: helper) }
        XCTAssertEqual(encoders.count, 4)
        for index in 0 ..< 3 { for encoder in encoders { XCTAssertTrue(encode(try sample(index, 640, 360), encoder)) } }
        encoders.forEach { $0.finish() }
        XCTAssertEqual(received.count, 12)
        for output in received { if case .frame = output {} else { XCTFail("\(output)") } }
    }

    func testOnlyTheEncoderOfAnExportWaitsForRoomAndNotWhenItIsRefused() {
        let opened = MediaDecodeReply(packets: [MediaEncodePacket(data: Data([1]))]), busy = MediaDecodeReply(.busy), wanted = DispatchSemaphore(value: 0)
        let observer = NotificationCenter.default.addObserver(forName: MediaDecodeClient.roomWanted, object: nil, queue: nil) { _ in wanted.signal() }
        defer { NotificationCenter.default.removeObserver(observer) }
        for (answers, count, opens, isCancelled) in [([busy, busy, opened], 3, true, false), ([MediaDecodeReply(.rejected), opened], 1, false, false), ([busy, opened], 0, false, true), ([busy, opened], 1, false, nil)] as [([MediaDecodeReply], Int, Bool, Bool?)] {
            let helpers = Self.helpers(answering: answers), service = Platform.headless(isolatedHelpers: helpers).isolatedService(.mediaDecode)
            XCTAssertEqual(MediaEncodePictures(configuration(), service: service, isCancelled: isCancelled.map { value in { value } }) != nil, opens)
            XCTAssertEqual(helpers.receivedPayloads(of: IsolatedHelper.mediaDecode.name).filter { MediaDecodeCommand(.encode, $0) != nil }.count, count)
            let asked = answers.prefix(count).filter { $0.status == .busy }.count
            XCTAssertEqual((0 ..< asked).filter { _ in wanted.wait(timeout: .now() + 1) == .success }.count, asked)
            XCTAssertEqual(wanted.wait(timeout: .now()), .timedOut)
        }
    }

    func testCancellingDuringOpenClosesTheEncoderAfterItOpens() throws {
        try checkCancelledOpen(.encode, reply: MediaDecodeReply(packets: [MediaEncodePacket(data: Data([1]))])) { service, cancelled in
            XCTAssertNil(MediaEncodePictures(configuration(), service: service, isCancelled: cancelled))
        }
    }

    func testCancellingAnExportStopsWaitingBehindAFrameCallback() throws {
        let started = DispatchSemaphore(value: 0), resume = DispatchSemaphore(value: 0)
        let cancelled = DispatchGroup()
        cancelled.enter()
        let encoder = try XCTUnwrap(MediaEncodePictures(configuration(), service: helper, isCancelled: { cancelled.wait(timeout: .now()) == .success }))
        XCTAssertTrue(encoder.encode(try sample(0)) { _ in
            started.signal()
            _ = resume.wait(timeout: .now() + 5)
        })
        defer { resume.signal() }
        XCTAssertEqual(started.wait(timeout: .now() + 3), .success)
        for index in 1 ... 4 { XCTAssertTrue(encode(try sample(index), encoder)) }
        let stopped = DispatchSemaphore(value: 0), next = try sample(5)
        DispatchQueue.global().async {
            XCTAssertFalse(self.encode(next, encoder))
            stopped.signal()
            encoder.finish()
            stopped.signal()
        }
        XCTAssertEqual(stopped.wait(timeout: .now() + 0.1), .timedOut)
        cancelled.leave()
        for _ in 0 ..< 2 { XCTAssertEqual(stopped.wait(timeout: .now() + 1), .success) }
    }

    func testACancelledExportDoesNotSupplyMoreBytesAfterOpen() throws {
        let url = try file(MediaDecodeProcessTests.film, "webm")
        for kind in [MediaDecodeCommand.Kind.open, .timing, .metadata] {
            try checkCancelledOpen(kind, reply: MediaDecodeReply(.waiting, need: MediaDecodeNeed(offset: 0, count: 1))) { service, cancelled in
                let source = MediaDecodeEditingSource(client: MediaDecodeClient { service }).exporting(to: .zero, isCancelled: cancelled)
                if kind == .open { XCTAssertNil(source.openPictures(of: url)) }
                else { XCTAssertNil(source.contents(of: url)) }
            }
        }
    }

    private func checkCancelledOpen(_ kind: MediaDecodeCommand.Kind, reply: MediaDecodeReply, start: (IsolatedService, @escaping () -> Bool) -> Void) throws {
        let helpers = HeadlessIsolatedHelpers(), name = IsolatedHelper.mediaDecode.name
        let lock = NSLock(), closed = DispatchSemaphore(value: 0)
        var respond: (() -> Void)?
        helpers.handle(name) { request, answer in
            let operation = MediaDecodeCommand.Kind(request.operation)
            if operation == kind {
                lock.withLock { respond = { answer(.message(IsolatedInlineBulk.message(head: reply.data, bulk: Data()))) } }
            } else if operation == .timing {
                let timing = MediaDecodeReply(.facts, values: [0, 0, 0, 1, 0, MediaDecodeWire.word(1), 2])
                answer(.message(IsolatedInlineBulk.message(head: timing.data, bulk: Data())))
            } else {
                XCTAssertNotEqual(operation, .supply)
                if operation == .close { closed.signal() }
                answer(.failure(.cancelled))
            }
        }
        let service = Platform.headless(isolatedHelpers: helpers).isolatedService(.mediaDecode)
        start(service) { lock.withLock { respond != nil } }
        XCTAssertEqual(closed.wait(timeout: .now() + 0.2), .timedOut)
        let opened = try XCTUnwrap(lock.withLock { respond })
        opened()
        XCTAssertEqual(closed.wait(timeout: .now() + 3), .success)
    }

    func testAnExportCanWaitForSoundAndStopBetweenPackets() throws {
        let busy = MediaDecodeReply(.busy), ok = MediaDecodeReply(packets: []), packet = Data([1, 2, 3])
        let written = MediaDecodeReply(packets: [MediaEncodePacket(data: packet)])
        for cancel in [false, true] {
            let helpers = Self.helpers(answering: [busy, ok, busy, written, busy, written])
            let service = Platform.headless(isolatedHelpers: helpers).isolatedService(.mediaDecode)
            let encoders = MediaEncoders.movies(service: { service }, isCancelled: { cancel && helpers.receivedPayloads(of: IsolatedHelper.mediaDecode.name).count >= 3 })
            let sound = try XCTUnwrap(encoders.sound(.init(outputSampleRate: 48_000, outputChannels: 2, bitRate: 96_000)))
            let input = PlatformAudioSample(samples: [0, 0.5], channels: 2, sampleRate: 48_000, time: try XCTUnwrap(PlatformVideoTime(ticks: 0, timescale: 1)))
            XCTAssertEqual(sound.encode(try XCTUnwrap(sound.prepareBuffer(from: input))), cancel ? nil : [packet])
            XCTAssertEqual(sound.finish(), cancel ? nil : [packet])
        }
    }

    func testASoundKeepsItsLengthAndItsFormat() throws {
        for (input, output, inputChannels, channels) in [(48_000, 48_000, 2, 2), (44_100, 48_000, 1, 2), (96_000, 44_100, 2, 1), (8000, 32_000, 1, 1)] {
            let encoder = try XCTUnwrap(MediaEncodeSounds(PlatformAACEncoderConfiguration(outputSampleRate: output, outputChannels: channels, bitRate: 96_000), service: helper))
            let samples = Self.tone(rate: input, count: input, channels: inputChannels), piece = 700 * inputChannels
            var packets = 0
            for start in stride(from: 0, to: samples.count, by: piece) {
                let part = PlatformAudioSample(samples: Array(samples[start ..< min(start + piece, samples.count)]), channels: inputChannels, sampleRate: input, time: try XCTUnwrap(PlatformVideoTime(ticks: 0, timescale: 1)))
                packets += try XCTUnwrap(encoder.encode(try XCTUnwrap(encoder.prepareBuffer(from: part)))).count
            }
            packets += try XCTUnwrap(encoder.finish()).count
            XCTAssertEqual(Double(packets), (Double(output + 1024) / 1024).rounded(.up), accuracy: 1, "\(input) to \(output)")
            XCTAssertEqual(encoder.finish(), [])
        }
        for (rate, channels, bitRate) in [(0, 2, 96_000), (48_000, 3, 96_000), (48_000, 0, 96_000), (48_000, 2, 0)] {
            XCTAssertNil(MediaEncodeSounds(PlatformAACEncoderConfiguration(outputSampleRate: rate, outputChannels: channels, bitRate: bitRate), service: helper))
        }
        let encoder = try XCTUnwrap(MediaEncodeSounds(PlatformAACEncoderConfiguration(outputSampleRate: 48_000, outputChannels: 2, bitRate: 96_000), service: helper))
        func buffer(_ rate: Int) throws -> PlatformAudioBuffer {
            try XCTUnwrap(encoder.prepareBuffer(from: PlatformAudioSample(samples: [0, 0.5], channels: 1, sampleRate: rate, time: try XCTUnwrap(PlatformVideoTime(ticks: 0, timescale: 1)))))
        }
        XCTAssertEqual(encoder.encode(try buffer(48_000)), [])
        XCTAssertNil(encoder.encode(try buffer(44_100)))
        XCTAssertNil(encoder.finish())
    }

    private func append(_ body: () -> PlatformMovieAnswer) -> Bool {
        while true {
            switch body() {
            case .written: return true
            case .skipped: Thread.sleep(forTimeInterval: 0.001)
            case .failed: return false
            }
        }
    }

    private func write(_ width: Int, _ height: Int, look: PlatformVideoFrame.Look, count: Int, sound: (rate: Int, channels: Int)? = nil) throws -> Data {
        let format = PlatformMovieFormat(width: width, height: height, look: look, soundRate: sound?.rate, soundChannels: sound?.channels ?? 1), helper = helper
        let writer = try XCTUnwrap(PortableMovieWriter(url, format, MediaEncoders.movies { helper }))
        for index in 0 ..< count {
            let frame = try XCTUnwrap(PlatformVideoFrame(width: width, height: height, look: look, planes: Self.planes(index, width, height)))
            XCTAssertTrue(append { writer.append(frame, at: PlatformVideoTime(ticks: Int64(index), timescale: 30)!) })
            guard let sound else { continue }
            let samples = Self.tone(rate: sound.rate, count: count * sound.rate / 30, channels: sound.channels), step = sound.rate / 30 * sound.channels
            let bytes = samples[index * step ..< (index + 1) * step].flatMap { sample -> [UInt8] in
                let value = UInt16(bitPattern: Int16(sample * 32767))
                return [UInt8(truncatingIfNeeded: value), UInt8(value >> 8)]
            }
            XCTAssertTrue(append { writer.append(sound: bytes) })
        }
        let done = expectation(description: "written")
        writer.finish(at: try XCTUnwrap(PlatformVideoTime(ticks: Int64(count), timescale: 30))) {
            XCTAssertTrue($0)
            done.fulfill()
        }
        wait(for: [done], timeout: 60)
        let movie = try Data(contentsOf: url)
        try FileManager.default.removeItem(at: url)
        return movie
    }

    func testAWrittenFilmIsReadBackWithItsPicturesTimesAndColors() throws {
        for (width, height, look, color) in [(322, 242, .init(matrix: .bt709), 2), (322, 242, .init(matrix: .bt601), 1), (800, 450, .init(matrix: .bt709, isFullRange: true), 2)] as [(Int, Int, PlatformVideoFrame.Look, Int64)] {
            let stream = try open(write(width, height, look: look, count: 40), in: client())
            for index in 0 ..< 40 {
                let frame = try XCTUnwrap(try picture(stream)), pixels = try XCTUnwrap(frame.pixels.native), expected = Self.planes(index, width, height)
                XCTAssertEqual(frame.pts.seconds, Double(index) / 30, accuracy: 0.0001)
                XCTAssertEqual([pixels.width, pixels.height], [width, height])
                XCTAssertEqual(pixels.format, look.isFullRange ? .fullRange : .videoRange)
                XCTAssertEqual(pixels.color.matrix, color)
                let error = zip(pixels.bytes, expected).prefix(width * height).reduce(0) { $0 + (Int($1.0) - Int($1.1)) * (Int($1.0) - Int($1.1)) }
                XCTAssertGreaterThan(10 * log10(255 * 255 * Double(width * height) / Double(max(error, 1))), 36, "\(index)")
            }
            XCTAssertNil(try picture(stream))
            stream.close()
        }
    }

    func testAWrittenSoundIsReadBackWithItsTones() throws {
        for (rate, channels) in [(48_000, 2), (44_100, 1), (16_000, 1)] {
            let film = try write(180, 320, look: .init(), count: 45, sound: (rate, channels)), stream = try open(film, audio: true, in: client())
            var samples: [Float] = []
            while case let .audio(frame)? = try value({ stream.read(completion: $0) }).get() {
                let bytes = Array(frame.data)
                samples += stride(from: 0, to: bytes.count, by: 2).map { Float(Int16(truncatingIfNeeded: Int(bytes[$0]) | Int(bytes[$0 + 1]) << 8)) / 32768 }
            }
            stream.close()
            XCTAssertEqual(Double(samples.count / 2) / 44_100, 1.5, accuracy: 0.03)
            for channel in 0 ..< 2 {
                let heard = stride(from: channel, to: samples.count, by: 2).map { samples[$0] }, middle = Array(heard[11_025 ..< 11_025 + 44_100])
                let level = channels == 1 ? 0.4 / 2.0.squareRoot() : 0.4
                XCTAssertEqual(Self.power(middle, at: 440 * Double(channels == 1 ? 1 : channel + 1), rate: 44_100), channels == 1 ? max(level, 0.4) : level, accuracy: 0.12)
                XCTAssertLessThan(Self.power(middle, at: 1320, rate: 44_100), 0.005)
            }
        }
    }

    func testPicturesOfAnAvatarBecomeAFilm() throws {
        let helper = helper, configuration = try XCTUnwrap(PlatformVideoEncoderConfiguration(output: url, width: 64, height: 64, codec: .h264, bitRate: 500_000, keyFrameInterval: 3))
        let encoder = try XCTUnwrap(MediaEncodeVideo(configuration, encoders: MediaEncoders.movies { helper })), done = expectation(description: "written")
        var index = 0
        encoder.start(on: DispatchQueue(label: "avatar"), cancelled: { false }, next: {
            defer { index += 1 }
            guard index < 12 else { return .finished(PlatformVideoTime(ticks: 12, timescale: 30)!) }
            let pixels = Data((0 ..< 64 * 64).flatMap { _ in [UInt8(index * 20), 128, 40, 255] })
            return .image(PlatformImage(width: 64, height: 64, pixels: PlatformPixels(premultipliedRGBA: pixels))!, PlatformVideoTime(ticks: Int64(index), timescale: 30)!)
        }, completed: {
            XCTAssertTrue($0)
            done.fulfill()
        })
        wait(for: [done], timeout: 20)
        let stream = try open(Data(contentsOf: url), in: client())
        var count = 0
        while let frame = try picture(stream) {
            XCTAssertEqual(frame.pts.seconds, Double(count) / 30, accuracy: 0.0001)
            let color = try XCTUnwrap(frame.pixels.native).bgra()
            for (value, expected) in zip(color[(32 * 64 + 32) * 4 ..< (32 * 64 + 32) * 4 + 3], [40, 128, count * 20]) { XCTAssertEqual(Int(value), expected, accuracy: 6) }
            count += 1
        }
        XCTAssertEqual(count, 12)
        let stopped = try XCTUnwrap(PlatformVideoEncoderConfiguration(output: url.appendingPathExtension("mp4"), width: 64, height: 64, codec: .h264, bitRate: 500_000, keyFrameInterval: 3)), ended = expectation(description: "cancelled")
        let other = try XCTUnwrap(MediaEncodeVideo(stopped, encoders: MediaEncoders.movies { helper }))
        other.start(on: DispatchQueue(label: "avatar"), cancelled: { false }, next: {
            Thread.sleep(forTimeInterval: 0.05)
            return .failed
        }, completed: {
            XCTAssertFalse($0)
            ended.fulfill()
        })
        other.cancel()
        wait(for: [ended], timeout: 20)
        XCTAssertFalse(FileManager.default.fileExists(atPath: stopped.output.path))
    }

    #if os(Linux)
    func testAvatarsNeverUseTheEncoderOfTheHost() throws {
        let previous = Platform.current
        defer { Platform.install(previous) }
        Platform.install(Platform.headless(isolatedHelpers: ProcessIsolatedBackend(directory: Self.programs), videoEncoder: { _ in
            XCTFail("the host was asked")
            return nil
        }))
        let configuration = try XCTUnwrap(PlatformVideoEncoderConfiguration(output: url, width: 64, height: 64, codec: .h264, bitRate: 500_000, keyFrameInterval: 3))
        XCTAssertTrue(MediaEncoders.video(configuration) is MediaEncodeVideo)
    }
    #endif
}
