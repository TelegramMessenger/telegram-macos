@testable import MacVideoPixels
import AVFoundation
import CoreMedia
import CoreVideo
import XCTest
@testable import MediaDecodeServer
@testable import MediaDecodeXPC
@testable import PlatformServices

final class MediaDecodeHelperTests: XCTestCase {
    private func fixture(_ name: String) throws -> Data { try Data(contentsOf: fixtureURL("tools/tests/video-playback/fixtures/\(name).mp4")) }

    private func client(_ core: MediaDecodeHelperCore = MediaDecodeHelperCore()) -> MediaDecodeClient {
        let service = HeadlessIsolatedHelpers.service(.mediaDecode, messageWork: core.answer)
        return MediaDecodeClient { service }
    }

    private func drive(_ core: MediaDecodeHelperCore, _ id: Int64, _ data: Data, _ first: MediaDecodeCommand) -> MediaDecodeAnswer {
        var answer = core.perform(first, file: nil)
        while answer.reply.status == .waiting, let need = answer.reply.need {
            answer = core.perform(.supply(stream: id, offset: need.offset, bytes: data.dropFirst(Int(need.offset)).prefix(need.count)), file: nil)
        }
        return answer
    }

    private func open(_ id: Int64, size: Int, audio: Bool = false) -> MediaDecodeCommand { .open(stream: id, size: Int64(size), audio: audio, hardware: false, ignoreEditList: false) }

    private func timestamps(_ url: URL, _ type: AVMediaType) throws -> [Double] {
        let asset = AVURLAsset(url: url), reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: try XCTUnwrap(asset.tracks(withMediaType: type).first), outputSettings: nil)
        reader.add(output)
        XCTAssertTrue(reader.startReading())
        var times: [Double] = []
        while let sample = output.copyNextSampleBuffer() { if CMSampleBufferGetNumSamples(sample) > 0 { times.append(CMSampleBufferGetPresentationTimeStamp(sample).seconds) } }
        times.sort()
        return times.map { $0 - times[0] }
    }

    func testRealVideosPlayAndSeekThroughTheTransport() throws {
        let client = client()
        for name in ["h264", "hevc", "av1"] {
            for prefetchVideo in [false, true] {
                let data = try fixture(name), input = MediaInput(data)
                let stream = try openStream(client, input, size: Int64(data.count), identity: name, hardware: false, prefetchVideo: prefetchVideo)
                defer { stream.close() }
                var times: [Double] = []
                while let frame = try readVideo(stream) {
                    XCTAssertEqual(CVPixelBufferGetWidth(frame.nativeBuffer), stream.info.width); XCTAssertEqual(CVPixelBufferGetHeight(frame.nativeBuffer), stream.info.height)
                    times.append(frame.pts.seconds)
                }
                let expected = try timestamps(fixtureURL("tools/tests/video-playback/fixtures/\(name).mp4"), .video)
                XCTAssertEqual(times.count, expected.count, name)
                for (time, reference) in zip(times, expected) { XCTAssertEqual(time, reference, accuracy: 0.001, name) }
                XCTAssertNil(try readVideo(stream))
                XCTAssertTrue(try seekStream(stream, to: MediaTime(value: 1, timescale: 1)))
                let sought = try XCTUnwrap(readVideo(stream))
                XCTAssertGreaterThan((sought.pts + sought.duration).seconds, 1); XCTAssertLessThanOrEqual(sought.pts.seconds, 1.001)
            }
        }
    }

    func testRealAudioDecodesTheWholeTrackThroughTheTransport() throws {
        let client = client()
        for name in ["artist-only", "artist-and-album-artist"] {
            let url = fixtureURL("packages/PlatformMac/Tests/PlatformMacTests/AudioFixtures/\(name).m4a"), data = try Data(contentsOf: url)
            let stream = try openStream(client, MediaInput(data), size: Int64(data.count), identity: name, audio: true)
            defer { stream.close() }
            var samples = 0, end = MediaTime.zero
            while let frame = try readAudio(stream) {
                XCTAssertEqual(frame.sampleRate, stream.info.sampleRate); XCTAssertEqual(frame.data.count, frame.sampleCount * frame.channels * 2)
                samples += frame.sampleCount; end = frame.pts + frame.duration
            }
            let duration = AVURLAsset(url: url).duration.seconds
            XCTAssertEqual(end.seconds, duration, accuracy: 0.05); XCTAssertEqual(Double(samples) / Double(stream.info.sampleRate), duration, accuracy: 0.1)
        }
    }

    func testRealPicturesAndProbesThroughTheTransport() throws {
        let installed = Platform.current
        Platform.install(Platform.headless())
        defer { Platform.install(installed) }
        let client = client()
        for name in ["h264", "hevc", "h264-rotated"] {
            let url = fixtureURL("tools/tests/video-playback/fixtures/\(name).mp4"), data = try fixture(name)
            let picture: Result<MediaDecodeFirstFrame, MediaDecodeError> = try awaitValue {
                client.firstFrame(input: MediaInput(data), size: Int64(data.count), identity: name, maximumSize: CGSize(width: 800, height: 800), completion: $0)
            }
            let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
            generator.appliesPreferredTrackTransform = true
            generator.maximumSize = CGSize(width: 800, height: 800)
            let reference = try generator.copyCGImage(at: .zero, actualTime: nil), image = try XCTUnwrap(picture.get().image.cgImage)
            XCTAssertEqual(image.width, reference.width); XCTAssertEqual(image.height, reference.height)
            func raster(_ image: CGImage) throws -> [UInt8] {
                let context = try XCTUnwrap(CGContext(data: nil, width: 16, height: 16, bitsPerComponent: 8, bytesPerRow: 64, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
                context.interpolationQuality = .high
                context.draw(image, in: CGRect(x: 0, y: 0, width: 16, height: 16))
                return [UInt8](try XCTUnwrap(context.makeImage()?.dataProvider?.data) as Data)
            }
            let differences = zip(try raster(image), try raster(reference)).map { abs(Int($0) - Int($1)) }
            XCTAssertLessThan(differences.reduce(0, +) / differences.count, 4, name); XCTAssertLessThan(differences.max() ?? 0, 24, name)
            let timing: Result<MediaDecodeTiming, MediaDecodeError> = try awaitValue { client.timing(path: url.path, completion: $0) }
            XCTAssertEqual(try timing.get().video?.duration ?? 0, 3, accuracy: 0.001)
            let metadata: Result<MediaDecodeMetadata, MediaDecodeError> = try awaitValue { client.metadata(path: url.path, completion: $0) }
            XCTAssertTrue(try metadata.get().hasVideo); XCTAssertEqual(try metadata.get().duration, AVURLAsset(url: url).duration.seconds)
        }
    }

    func testRealAudioMetadataTagsThroughTheTransport() throws {
        let client = client()
        for name in ["artist-only", "artist-and-album-artist"] {
            let url = fixtureURL("packages/PlatformMac/Tests/PlatformMacTests/AudioFixtures/\(name).m4a")
            let reference = AVURLAsset(url: url)
            let metadata: MediaDecodeMetadata = try awaitValue { client.metadata(path: url.path, completion: $0) }.get()
            XCTAssertFalse(metadata.hasVideo)
            XCTAssertEqual(metadata.duration, reference.duration.seconds, accuracy: 0.001)
            XCTAssertEqual(metadata.title, "Metadata Test")
            XCTAssertEqual(metadata.performer, "Test Artist")
            for snapshot in [true, false] {
                let file = try FileHandle(forReadingFrom: url)
                defer { file.closeFile() }
                let probed = try XCTUnwrap(MediaDecodeMetadataProbe.read(file: file, fileExtension: "m4a", snapshot: snapshot))
                let parsed = try XCTUnwrap(MediaDecodeMetadata(values: probed.values, title: probed.title, performer: probed.performer))
                XCTAssertEqual(parsed.title, "Metadata Test")
                XCTAssertEqual(parsed.performer, "Test Artist")
                XCTAssertEqual(parsed.duration, reference.duration.seconds, accuracy: 0.001)
            }
        }
    }

    func testDamagedMediaIsRejectedAndLeavesTheHelperUsable() throws {
        let core = MediaDecodeHelperCore(), client = client(core), data = try fixture("h264")
        for hostile in [Data(repeating: 0xff, count: 4096), data.prefix(100), Data(count: 1)] {
            guard case let .failure(error) = try openResult(client, MediaInput(hostile), size: Int64(hostile.count), identity: "\(hostile.count)") else { return XCTFail("opened") }
            XCTAssertTrue([.rejected, .missingTrack].contains(error))
        }
        let refusing = MediaInput(Data())
        guard case .failure = try openResult(client, refusing, size: Int64(data.count), identity: "empty") else { return XCTFail("opened without bytes") }
        try openStream(client, MediaInput(data), size: Int64(data.count), identity: "healthy").close()
    }

    func testUnknownDuplicateAndMisorderedStepsAreRefused() throws {
        let core = MediaDecodeHelperCore(), data = try fixture("h264")
        for command: MediaDecodeCommand in [.read(stream: 5, released: []), .supply(stream: 5, offset: 0, bytes: nil), .seek(stream: 5, value: 0, timescale: 1, released: [])] {
            XCTAssertEqual(core.perform(command, file: nil).reply.status, .unknownStream)
        }
        XCTAssertEqual(core.perform(.close(stream: 5), file: nil).reply.status, .done)
        let need = try XCTUnwrap(core.perform(open(1, size: data.count), file: nil).reply.need)
        XCTAssertEqual(core.perform(open(1, size: data.count), file: nil).reply.status, .rejected)
        XCTAssertEqual(core.perform(.read(stream: 1, released: []), file: nil).reply.status, .rejected)
        XCTAssertEqual(drive(core, 1, data, .supply(stream: 1, offset: need.offset, bytes: data.dropFirst(Int(need.offset)).prefix(need.count))).reply.status, .opened)
        XCTAssertEqual(drive(core, 2, data, open(2, size: data.count)).reply.status, .opened)
        XCTAssertEqual(core.perform(.supply(stream: 2, offset: 0, bytes: Data([1])), file: nil).reply.status, .rejected)
        XCTAssertEqual(drive(core, 2, data, .read(stream: 2, released: [77])).reply.status, .frame)
        for file in [FileHandle(fileDescriptor: -1), nil] {
            XCTAssertEqual(core.perform(.timing(fragment: false), file: file).reply.status, .rejected)
            XCTAssertEqual(core.perform(.metadata(fileExtension: "mp4"), file: file).reply.status, .rejected)
        }
    }

    func testUnreleasedFramesHoldTheDecoderBack() throws {
        let core = MediaDecodeHelperCore(), data = try fixture("h264")
        var answers = [drive(core, 1, data, open(1, size: data.count))]
        while answers.last?.surface != nil { answers.append(drive(core, 1, data, .read(stream: 1, released: []))) }
        XCTAssertEqual(answers.last?.reply.status, .busy); XCTAssertEqual(answers.last?.reply.needsRoom, false); XCTAssertEqual(answers.count, 17)
        let next = drive(core, 1, data, .read(stream: 1, released: [answers[0].reply.values[3]]))
        XCTAssertEqual(next.reply.status, .frame); XCTAssertEqual(next.reply.values[3], 17)
        XCTAssertEqual(core.perform(.close(stream: 1), file: nil).reply.status, .done)
        XCTAssertEqual(core.perform(.read(stream: 1, released: []), file: nil).reply.status, .unknownStream)
    }

    func testParkedStreamsHoldNoRequestAndCloseReturnsTheirPlaces() {
        let core = MediaDecodeHelperCore(residentBytes: { 0 })
        for _ in 0 ..< 3 {
            for id in 1 ... Int64(60) { XCTAssertEqual(core.perform(open(id, size: 1000), file: nil).reply.status, .waiting) }
            XCTAssertEqual(core.perform(open(61, size: 1000), file: nil).reply.status, .busy)
            for id in 61 ... Int64(64) { XCTAssertEqual(core.perform(open(id, size: 1000, audio: true), file: nil).reply.status, .waiting) }
            for id in 101 ... Int64(108) { XCTAssertEqual(core.perform(.firstFrame(stream: id, size: 1000, width: 64, height: 64), file: nil).reply.status, .waiting) }
            XCTAssertEqual(core.perform(.firstFrame(stream: 109, size: 1000, width: 64, height: 64), file: nil).reply.status, .busy)
            for id in Array(1 ... Int64(64)) + Array(101 ... 108) { XCTAssertEqual(core.perform(.close(stream: id), file: nil).reply.status, .done) }
        }
    }

    func testTheParkingLaneHandsBytesOverAndCancelsWaiters() {
        let lane = MediaDecodeParkingLane<Int>(), need = MediaDecodeNeed(offset: 4, count: 2)
        guard case .parked(need, partial: 7)? = lane.start({ lane.input(need, partial: 7)?.count ?? -1 }) else { return XCTFail("did not park") }
        XCTAssertNil(lane.start { 0 }); XCTAssertNil(lane.supply(offset: 5, bytes: nil)); XCTAssertNil(lane.supply(offset: 4, bytes: Data(count: 3)))
        guard case .finished(2)? = lane.supply(offset: 4, bytes: Data(count: 2)) else { return XCTFail("did not resume") }
        XCTAssertNil(lane.supply(offset: 4, bytes: nil))
        let result = Locked<Int?>(nil)
        guard case .parked? = lane.start({ () -> Int in
            let value = lane.input(need, partial: nil)?.count ?? -1
            result.withLock { $0 = value }
            return value
        }) else { return XCTFail("did not park") }
        lane.cancel()
        XCTAssertEqual(result.current, -1); XCTAssertTrue(lane.isCancelled); XCTAssertNil(lane.start { 0 }); XCTAssertNil(lane.input(need, partial: nil))
    }
}
