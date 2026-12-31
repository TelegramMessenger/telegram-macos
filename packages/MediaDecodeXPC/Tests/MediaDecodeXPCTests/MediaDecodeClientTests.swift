@testable import MacVideoPixels
import CoreMedia
import CoreVideo
import IOSurface
import PlatformMac
import XCTest
@testable import MediaDecodeXPC
@testable import PlatformServices

final class MediaDecodeClientTests: XCTestCase {
    private let half = MediaTime(value: 1, timescale: 2)

    private func opened(_ reply: MediaDecodeReply, _ surface: IOSurface? = nil) -> FakeMediaHelper {
        FakeMediaHelper { command, _, answer in
            guard case .open = command else { return false }
            answer(FakeMediaHelper.message(reply, surface))
            return true
        }
    }

    private func reading(_ reply: MediaDecodeReply, _ surface: IOSurface? = nil) -> FakeMediaHelper {
        FakeMediaHelper { command, _, answer in
            guard case .read = command else { return false }
            answer(FakeMediaHelper.message(reply, surface))
            return true
        }
    }

    private func firstFrame(_ client: MediaDecodeClient, _ input: MediaDecodeInputSource = MediaInput(), size: Int64 = 1, identity: String = "picture", resource: String? = nil) throws -> Result<MediaDecodeFirstFrame, MediaDecodeError> {
        try awaitValue { client.firstFrame(input: input, size: size, identity: identity, resourceIdentity: resource, maximumSize: CGSize(width: 800, height: 800), completion: $0) }
    }

    func testStreamDurationAsMediaTime() {
        let maxValue = Int64(Int32.max) * 1000
        XCTAssertEqual(MediaDecodeInfo(wire: MediaDecodeWire.encode([1920, 1080, 0, 0, maxValue, 1000, 0, 1]))?.duration, MediaTime(value: maxValue, timescale: 1000))
        XCTAssertEqual(MediaDecodeInfo(wire: MediaDecodeWire.encode([1920, 1080, 0, 0, 9009, 30000, 0, 1]))?.duration, MediaTime(value: 9009, timescale: 30000))
    }

    func testTimestampSeekPreservesWireValues() throws {
        let helper = opened(MediaDecodeReply(.opened, info: infoWords(frameRate: 30)))
        let stream = try openStream(helper.client(), hardware: false)
        defer { stream.close() }
        let timestamp = try XCTUnwrap(MediaDecodeTimestamp(value: 9_007_199_254_740_993, timescale: 1_000_000_000))
        let accepted: Bool = try awaitValue { stream.seek(toTimestamp: timestamp, completion: $0) }
        XCTAssertTrue(accepted)
        guard case let .seek(_, value, timescale, _)? = helper.commands.last(where: { $0.kind == .seek }) else {
            return XCTFail("seek missing")
        }
        XCTAssertEqual(value, timestamp.value)
        XCTAssertEqual(timescale, timestamp.timescale)
    }

    func testDisplaySampleUsesFilteredBufferAndExactTiming() throws {
        let previous = Platform.current
        defer { Platform.install(previous) }
        MacPlatform.install()
        let later = try XCTUnwrap(MediaDecodeTimestamp(value: 12, timescale: 30, epoch: 7))
        XCTAssertEqual(later.adding(.zero)?.epoch, 7)
        let original = try makePixelBuffer(width: 4, height: 4, format: kCVPixelFormatType_32BGRA)
        let filtered = try makePixelBuffer(width: 8, height: 6, format: kCVPixelFormatType_32BGRA)
        let frame = MediaDecodeVideoFrame(pixels: MacVideoPixels(original), pts: MediaTime(value: 1_001, timescale: 30_000), duration: MediaTime(value: 1, timescale: 30_000))
        let offset = try XCTUnwrap(MediaDecodeTimestamp(value: 48_001, timescale: 48_000))
        let rawSample = try XCTUnwrap(frame.displaySample(pixelBuffer: filtered, offset: offset))
        XCTAssertEqual(CFGetTypeID(rawSample), CMSampleBufferGetTypeID())
        let sample = rawSample as! CMSampleBuffer
        let timing = MediaDecodeVideoSampleTiming(sample)
        XCTAssertTrue(CMSampleBufferGetImageBuffer(sample) === filtered)
        XCTAssertTrue(CMSampleBufferDataIsReady(sample))
        XCTAssertFalse(CMSampleBufferGetDecodeTimeStamp(sample).isValid)
        let expected = frame.pts + MediaTime(value: offset.value, timescale: offset.timescale)
        XCTAssertEqual(timing.position?.value, expected.value)
        XCTAssertEqual(timing.position?.timescale, expected.timescale)
        XCTAssertEqual(timing.position, MediaDecodeTimestamp(value: 248_013, timescale: 240_000))
        XCTAssertEqual(timing.duration, MediaDecodeTimestamp(frame.duration))
        XCTAssertEqual(timing.endSeconds, expected.seconds + frame.duration.seconds)
        XCTAssertNil(frame.displaySample(pixelBuffer: sample, offset: .zero))
    }

    func testFirstVideoAndAudioArriveWithOpenAndSeekDiscardsThem() throws {
        let record = packet(7, samples: 10)
        let video = opened(MediaDecodeReply(.opened, info: infoWords(frameRate: 30), values: frameWords()), try surface())
        let audio = opened(try audioReply([record], info: infoWords(audio: true)))
        for seekFirst in [false, true] {
            let picture = try openStream(video.client(), hardware: false, ignoreEditList: true)
            XCTAssertEqual(picture.info.frameRate, 30)
            guard case let .open(_, size, isAudio, hardware, ignoreEditList, _)? = video.commands.last(where: { $0.kind == .open }) else { return XCTFail("open missing") }
            XCTAssertEqual(size, 1); XCTAssertFalse(isAudio); XCTAssertFalse(hardware); XCTAssertTrue(ignoreEditList)
            let sound = try openStream(audio.client(), size: 1 << 20, audio: true)
            if seekFirst {
                XCTAssertTrue(try seekStream(picture, to: half)); XCTAssertTrue(try seekStream(sound, to: half))
                XCTAssertNil(try readVideo(picture)); XCTAssertNil(try readAudio(sound))
            } else {
                let frame = try XCTUnwrap(readVideo(picture)), pcm = try XCTUnwrap(readAudio(sound))
                XCTAssertEqual(frame.pts, .zero); XCTAssertEqual(frame.duration, MediaTime(value: 1, timescale: 30))
                XCTAssertEqual(pcm.data, record.data); XCTAssertEqual(pcm.pts, record.pts); XCTAssertEqual(audio.count(.read), 0)
            }
            picture.close(); sound.close()
        }
    }

    func testServiceColorMetadataOnTheSurfaceIsNeverRead() throws {
        let surface = try surface(), hostile = Data(repeating: 0x41, count: 4096) as CFData
        for (key, value) in [(kIOSurfaceICCProfile, hostile as CFTypeRef), (kIOSurfaceColorSpace, hostile), ("IOSurfaceTransferFunction" as CFString, kCVImageBufferTransferFunction_ITU_R_709_2),
                             ("IOSurfaceYCbCrMatrix" as CFString, kCVImageBufferYCbCrMatrix_ITU_R_601_4), ("IOSurfaceColorPrimaries" as CFString, kCVImageBufferColorPrimaries_P3_D65), ("IOSurfaceGammaLevel" as CFString, 4.0 as CFNumber)] {
            IOSurfaceSetValue(surface, key, value)
        }
        let stream = try openStream(opened(MediaDecodeReply(.opened, info: infoWords(frameRate: 30), values: [0, 1, 30, 1, 2, 1, 1, 0, 1]), surface).client())
        defer { stream.close() }
        let frame = try XCTUnwrap(readVideo(stream))
        XCTAssertNil(IOSurfaceCopyValue(surface, kIOSurfaceICCProfile))
        XCTAssertNil(IOSurfaceCopyValue(surface, "IOSurfaceGammaLevel" as CFString))
        XCTAssertFalse((IOSurfaceCopyValue(surface, kIOSurfaceColorSpace) as? Data) == (hostile as Data))
        XCTAssertEqual(IOSurfaceCopyValue(surface, "IOSurfaceYCbCrMatrix" as CFString) as? String, kCVImageBufferYCbCrMatrix_ITU_R_709_2 as String)
        XCTAssertEqual(IOSurfaceCopyValue(surface, "IOSurfaceColorPrimaries" as CFString) as? String, kCVImageBufferColorPrimaries_ITU_R_709_2 as String)
        let attachments = try XCTUnwrap(CVBufferGetAttachments(frame.nativeBuffer, .shouldPropagate) as? [String: Any])
        XCTAssertNil(attachments[kCVImageBufferICCProfileKey as String])
        XCTAssertNil(attachments[kCVImageBufferGammaLevelKey as String])
        XCTAssertEqual(attachments[kCVImageBufferTransferFunctionKey as String] as? String, kCVImageBufferTransferFunction_sRGB as String)
        XCTAssertEqual(attachments[kCVImageBufferYCbCrMatrixKey as String] as? String, kCVImageBufferYCbCrMatrix_ITU_R_709_2 as String)
        XCTAssertEqual(attachments[kCVImageBufferColorPrimariesKey as String] as? String, kCVImageBufferColorPrimaries_ITU_R_709_2 as String)
        XCTAssertEqual(attachments[kCVImageBufferChromaLocationTopFieldKey as String] as? String, kCVImageBufferChromaLocation_Left as String)
        XCTAssertEqual(MacVideoImages.videoColorSpaceIndex(attachments[kCVImageBufferCGColorSpaceKey as String] as! CGColorSpace)?.transfer, 1)
        if #available(macOS 10.15, *) {
            XCTAssertEqual(attachments[kCVImageBufferAlphaChannelModeKey as String] as? String, kCVImageBufferAlphaChannelMode_StraightAlpha as String)
        }
    }

    func testHostileFramesFailTheStreamAndCloseTheirDecoder() throws {
        let picture = try surface()
        var hostile: [(MediaDecodeReply, IOSurface?)] = (0 ..< MediaDecodeReply.frameWords).flatMap { index in
            [Int64.max, .min].map { value in
                var words = frameWords()
                words[index] = value
                return (MediaDecodeReply(.frame, values: words), picture)
            }
        }
        let padded = try XCTUnwrap(IOSurface(properties: [.width: 1920, .height: 1080, .bytesPerElement: 4, .bytesPerRow: 7680, .pixelFormat: kCVPixelFormatType_422YpCbCr8]))
        let sound = try audioReply([packet()])
        hostile += [(MediaDecodeReply(.frame, values: frameWords(frame: 0)), picture), (MediaDecodeReply(.frame, values: frameWords(duration: -1)), picture), (MediaDecodeReply(.frame, values: frameWords()), padded),
                    (MediaDecodeReply(.frame, values: frameWords()), nil), (MediaDecodeReply(.ended), picture), (sound, nil), (MediaDecodeReply(.sought), nil), (MediaDecodeReply(.done), nil)]
        for (reply, surface) in hostile {
            let helper = reading(reply, surface), stream = try openStream(helper.client())
            try expectReadFailure(stream, .invalidReply)
            try expectReadFailure(stream, .invalidReply)
            stream.close()
        }
        for values: [Int64] in [[2, 0], [0, 0], [65, 0], [1, 2], [-1, 0]] {
            let helper = reading(MediaDecodeReply(.audio, values: values, bytes: sound.bytes)), stream = try openStream(helper.client(), size: 1 << 20, audio: true)
            try expectReadFailure(stream, .invalidReply)
            awaitTrue("the decoder is closed") { helper.closed == helper.opened }
            stream.close()
        }
    }

    func testHostileOpenRepliesAreRefused() throws {
        let picture = try surface()
        let cases: [(MediaDecodeReply, IOSurface?, MediaDecodeError)] = [
            (MediaDecodeReply(.missingTrack), nil, .missingTrack), (MediaDecodeReply(.rejected), nil, .rejected), (MediaDecodeReply(.busy), nil, .busy),
            (MediaDecodeReply(.opened, info: infoWords(duration: .max)), nil, .rejected), (MediaDecodeReply(.opened, info: infoWords(width: 16385)), nil, .rejected),
            (MediaDecodeReply(.opened, info: infoWords(audio: true)), nil, .rejected), (MediaDecodeReply(.opened, info: [1, 2]), nil, .invalidReply),
            (MediaDecodeReply(.opened, info: infoWords(), values: frameWords(timescale: 0)), picture, .invalidReply), (MediaDecodeReply(.opened, info: infoWords(), values: frameWords()), nil, .invalidReply),
            (MediaDecodeReply(.frame, values: frameWords()), picture, .invalidReply), (MediaDecodeReply(.unknownStream), nil, .invalidReply),
        ]
        for (reply, surface, expected) in cases { try expectOpenFailure(opened(reply, surface).client(), expected) }
        let garbage = FakeMediaHelper { command, _, answer in
            if case .open = command { answer(.unchecked(Data([1, 2, 3]))); return true } else { return false }
        }
        try expectOpenFailure(garbage.client(), .invalidReply)
    }

    func testAStaleStreamHandleInterruptsTheStream() throws {
        let stream = try openStream(reading(MediaDecodeReply(.unknownStream)).client())
        try expectReadFailure(stream, .interrupted)
        stream.close()
    }

    func testRecoveryBudgetBoundsDeadlineReplayAndRenewal() {
        var bounded = MediaDecodeRecoveryBudget()
        XCTAssertTrue(bounded.interrupted(at: 10)); XCTAssertTrue(bounded.interrupted(at: 11)); XCTAssertTrue(bounded.interrupted(at: 12)); XCTAssertFalse(bounded.interrupted(at: 13))
        var timed = MediaDecodeRecoveryBudget()
        XCTAssertTrue(timed.interrupted(at: 10)); XCTAssertFalse(timed.expired(at: 24.9)); XCTAssertTrue(timed.expired(at: 25)); XCTAssertFalse(timed.interrupted(at: 26))
        var replayed = MediaDecodeRecoveryBudget()
        for attempt in 0 ..< 3 {
            XCTAssertTrue(replayed.interrupted(at: Double(attempt)))
            replayed.progressed(from: .zero, to: .zero); replayed.progressed(from: .zero, to: .invalid)
        }
        XCTAssertFalse(replayed.interrupted(at: 4))
        var renewed = MediaDecodeRecoveryBudget()
        for _ in 0 ..< 20 { XCTAssertTrue(renewed.interrupted(at: 10)); renewed.progressed(from: .zero, to: MediaTime(value: 1, timescale: 30)) }
        XCTAssertFalse(renewed.expired(at: 100)); XCTAssertTrue(renewed.interrupted(at: 100)); XCTAssertTrue(renewed.expired(at: 115))
    }

    func testRepeatedCrashesStopRestartingAndAnAttributedOneIsQuarantined() throws {
        for (crash, expected, opens) in [(FakeMediaHelper.Answer.crash, MediaDecodeError.unavailable, 4), (.blamedCrash, .poisoned, 1)] {
            try withTempFile(data: Data()) { journal in
                let helper = FakeMediaHelper { command, _, answer in
                    if case .read = command { answer(crash); return true } else { return false }
                }
                let client = helper.client(poisonFile: journal), stream = try openStream(client)
                defer { stream.close() }
                try expectReadFailure(stream, expected)
                XCTAssertEqual(helper.count(.open), opens)
                guard expected == .poisoned else { return }
                for owner in [client, helper.client(poisonFile: journal)] { try expectOpenFailure(owner, .poisoned) }
                XCTAssertEqual(helper.count(.open), 1)
            }
        }
    }

    func testAnAttributedThumbnailCrashIsTerminalAcrossResourcesAndRestarts() throws {
        try withTempFile(data: Data()) { journal in
            let helper = FakeMediaHelper { command, call, answer in
                if case .firstFrame = command, call == 1 { answer(.blamedCrash); return true } else { return false }
            }
            let first = helper.client(poisonFile: journal)
            let requests = [("a", "original"), ("a", "redownload"), ("a-growth", "original"), ("a", "restart"), ("a-more", "redownload"), ("b", "healthy")]
            for (index, request) in requests.enumerated() {
                let owner = index == 3 ? helper.client(poisonFile: journal) : first
                guard case let .failure(error) = try firstFrame(owner, size: Int64(index + 1), identity: request.0, resource: request.1) else { return XCTFail("unexpected pixels") }
                XCTAssertEqual(error, index == 5 ? .rejected : .poisoned)
            }
            XCTAssertEqual(helper.count(.firstFrame), 2)
        }
    }

    func testAKilledHelperFailsOnlyThePictureInFlightAndTheNextSucceeds() throws {
        let picture = try surface()
        let helper = FakeMediaHelper { command, call, answer in
            guard case .firstFrame = command else { return false }
            answer(call == 1 ? .crash : FakeMediaHelper.message(MediaDecodeReply(.picture, values: [0, MediaDecodeWire.word(4), MediaDecodeWire.word(4)]), picture))
            return true
        }
        let client = helper.client()
        guard case .failure(.interrupted) = try firstFrame(client) else { return XCTFail("the lost request must fail") }
        XCTAssertEqual(try firstFrame(client).get().image.width, 2)
        XCTAssertEqual(helper.launches, 2)
    }

    func testHostilePicturesAreRefused() throws {
        let size = MediaDecodeWire.word(4), planar = try surface(width: 4, height: 4, format: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange)
        for (values, surface) in [([99, size, size], try surface()), ([0, MediaDecodeWire.word(.nan), size], try surface()), ([0, size, MediaDecodeWire.word(-1)], try surface()),
                                  ([0, size, size], try surface(width: 801)), ([0, size, size], planar)] {
            let helper = FakeMediaHelper { command, _, answer in
                if case .firstFrame = command { answer(FakeMediaHelper.message(MediaDecodeReply(.picture, values: values), surface)); return true } else { return false }
            }
            guard case .failure(.invalidReply) = try firstFrame(helper.client()) else { return XCTFail("\(values) accepted") }
        }
    }

    func testAnIdleStreamReopensAtItsPositionAfterAnInterruption() throws {
        let helper = FakeMediaHelper(), input = MediaInput()
        let stream = try openStream(helper.client(), input, hardware: false, ignoreEditList: true)
        defer { stream.close() }
        let states = Locked<[String]>([])
        stream.setStateHandler { state in states.withLock { $0.append("\(state)") } }
        XCTAssertTrue(try seekStream(stream, to: MediaTime(value: 15015, timescale: 30000)))
        helper.crash()
        awaitTrue("recovered") { states.current == ["ready", "recovering", "ready"] }
        XCTAssertEqual(helper.sought, [MediaTime(value: 15015, timescale: 30000), MediaTime(value: 15015, timescale: 30000)])
        guard case let .open(_, _, _, hardware, ignoreEditList, _)? = helper.commands.last(where: { $0.kind == .open }) else { return XCTFail("open missing") }
        XCTAssertFalse(hardware); XCTAssertTrue(ignoreEditList)
        XCTAssertEqual(Set(helper.opened).count, 2); XCTAssertEqual(input.cancels, 1)
        XCTAssertNil(try readVideo(stream))
    }

    func testAChangedFileIsNotResumedAfterAnInterruption() throws {
        let helper = FakeMediaHelper { command, call, answer in
            guard case .open = command else { return false }
            answer(FakeMediaHelper.message(MediaDecodeReply(.opened, info: infoWords(width: call == 1 ? 2 : 4))))
            return true
        }
        let stream = try openStream(helper.client())
        defer { stream.close() }
        helper.crash()
        awaitTrue("reopened") { helper.count(.open) == 2 }
        try expectReadFailure(stream, .rejected)
    }

    func testAStreamThatFindsNoMemoryAfterAnInterruptionWaitsForIt() throws {
        let helper = FakeMediaHelper { command, call, answer in
            guard case .open = command, call == 2 || call == 3 else { return false }
            answer(FakeMediaHelper.message(MediaDecodeReply(.busy)))
            return true
        }
        let client = helper.client(), stream = try openStream(client)
        defer { stream.close() }
        helper.crash()
        awaitTrue("opened again") { helper.count(.open) == 4 }
        XCTAssertNil(try readVideo(stream))
        helper.answer { command, _, answer in
            if case .open = command { answer(FakeMediaHelper.message(MediaDecodeReply(.busy))); return true } else { return false }
        }
        helper.crash()
        awaitTrue("asked again") { helper.count(.open) == 5 }
        stream.close()
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.25))
        XCTAssertEqual(helper.count(.open), 5)
    }

    func testTheStandbyTakesOverHealthyStreamsAndTheCulpritStaysPoisoned() throws {
        let primary = FakeMediaHelper(), standby = FakeMediaHelper(.mediaDecodeStandby)
        let client = primary.client(standby: standby)
        XCTAssertTrue(try awaitValue { client.prewarm(completion: $0) })
        let streams = try [openStream(client, identity: "healthy"), openStream(client, identity: "healthy")], culprit = try openStream(client, identity: "culprit")
        defer { (streams + [culprit]).forEach { $0.close() } }
        for stream in streams { XCTAssertTrue(try seekStream(stream, to: half)) }
        primary.answer { command, _, answer in
            if case .seek = command { answer(.blamedCrash); return true } else { return false }
        }
        XCTAssertFalse(try seekStream(culprit, to: half))
        awaitTrue("standby restores the position") { standby.sought == [self.half, self.half] }
        for stream in streams { XCTAssertNil(try readVideo(stream)) }
        try expectReadFailure(culprit, .poisoned)
        try expectOpenFailure(client, identity: "culprit", .poisoned)
        XCTAssertEqual(standby.count(.open), 2)
    }

    func testAnUnavailableHelperFailsRequestsAndTheStandbyServesTheNextOnes() throws {
        let primary = FakeMediaHelper()
        primary.disappear()
        try expectOpenFailure(primary.client(), .unavailable)
        XCTAssertFalse(try awaitValue { primary.client().prewarm(completion: $0) })
        guard case .failure(.unavailable) = try firstFrame(primary.client()) else { return XCTFail("a dead helper answered") }
        let first = FakeMediaHelper(), second = FakeMediaHelper(.mediaDecodeStandby), client = first.client(standby: second)
        XCTAssertTrue(try awaitValue { client.prewarm(completion: $0) })
        first.disappear()
        awaitTrue("the standby serves") { (try? self.openResult(client).get()) != nil }
    }

    func testAttributedCrashesDuringRecoveryAreTerminal() throws {
        for (duringSeek, prefetchVideo) in [(false, false), (true, false), (false, true), (true, true)] {
            let helper = FakeMediaHelper { command, call, answer in
                guard call == 2, command.kind == (duringSeek ? .seek : .open) else { return false }
                answer(.blamedCrash)
                return true
            }
            let stream = try openStream(helper.client(), prefetchVideo: prefetchVideo), failures = Locked<[MediaDecodeError]>([])
            defer { stream.close() }
            stream.setStateHandler { state in if case let .failed(error) = state { failures.withLock { $0.append(error) } } }
            if duringSeek { XCTAssertTrue(try seekStream(stream, to: half)) }
            helper.crash()
            awaitTrue("poisoned") { !failures.current.isEmpty }
            try expectReadFailure(stream, .poisoned)
            RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.05))
            XCTAssertEqual(failures.current, [.poisoned]); XCTAssertEqual(helper.count(.open), 2)
        }
    }

    func testAnAttributedInputAlsoStopsItsDuplicateFromRecovering() throws {
        let helper = FakeMediaHelper(), client = helper.client()
        let streams = try [openStream(client), openStream(client)], reading = Locked<FakeMediaHelper.Reply?>(nil)
        defer { streams.forEach { $0.close() } }
        helper.answer { command, _, answer in
            guard case .seek = command else { return false }
            reading.withLock { $0 = answer }
            return true
        }
        let failed = Locked(0)
        streams.forEach { $0.setStateHandler { if case .failed(.poisoned) = $0 { failed.withLock { $0 += 1 } } } }
        streams[1].seek(to: half) { XCTAssertFalse($0) }
        awaitTrue("in flight") { reading.current != nil }
        reading.current?(.blamedCrash)
        awaitTrue("both fail") { failed.current == 2 }
        XCTAssertEqual(helper.count(.open), 2)
    }

    func testResolutionChangesPreserveFramesAndTiming() throws {
        let sizes = [(2, 2), (4, 6), (2, 2)], surfaces = try sizes.map { try surface(width: $0.0, height: $0.1) }
        for prefetchVideo in [false, true] {
            let helper = FakeMediaHelper { command, call, answer in
                guard case .read = command, call <= surfaces.count else { return false }
                answer(FakeMediaHelper.message(MediaDecodeReply(.frame, values: frameWords(pts: Int64(call - 1), frame: Int64(call))), surfaces[call - 1]))
                return true
            }
            let stream = try openStream(helper.client(), prefetchVideo: prefetchVideo)
            defer { stream.close() }
            for (index, size) in sizes.enumerated() {
                let frame = try XCTUnwrap(readVideo(stream))
                XCTAssertEqual(CVPixelBufferGetWidth(frame.nativeBuffer), size.0); XCTAssertEqual(CVPixelBufferGetHeight(frame.nativeBuffer), size.1)
                XCTAssertEqual(frame.pts, MediaTime(value: Int64(index), timescale: 30)); XCTAssertEqual(frame.duration, MediaTime(value: 1, timescale: 30))
            }
            XCTAssertNil(try readVideo(stream))
        }
    }

    private func waitingForInput() -> FakeMediaHelper {
        FakeMediaHelper { command, _, answer in
            switch command {
            case .open, .firstFrame: answer(FakeMediaHelper.message(MediaDecodeReply(.waiting, need: MediaDecodeNeed(offset: 1, count: 2))))
            case let .supply(_, offset, bytes): answer(FakeMediaHelper.message(offset == 1 && bytes == Data([2, 3]) ? MediaDecodeReply(.opened, info: infoWords()) : MediaDecodeReply(.rejected)))
            default: return false
            }
            return true
        }
    }

    func testInputIsSuppliedOnDemandAndRemoteDownloadsHaveNoDeadline() throws {
        let helper = waitingForInput(), client = helper.client(), input = MediaInput(Data([1, 2, 3, 4]), isHeld: true)
        client.localInputTimeout = 0.03
        let result = Locked<Result<MediaDecodeStream, MediaDecodeError>?>(nil)
        client.open(input: input, size: 4, identity: "remote", audio: false) { value in result.withLock { $0 = value } }
        awaitTrue("asked for bytes") { input.reads == [1] }
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.08))
        XCTAssertNil(result.current)
        input.releaseReads()
        awaitTrue("opened") { result.current != nil }
        try XCTUnwrap(result.current).get().close()
    }

    func testAStalledDownloadGivesUpItsDecoderWhenRoomIsWantedAndResumesAtTheNextFrame() throws {
        let picture = try surface(), input = MediaInput(Data([1, 2, 3, 4]), isHeld: true)
        let helper = FakeMediaHelper { command, call, answer in
            guard case .read = command else { return false }
            if call == 2 {
                answer(FakeMediaHelper.message(MediaDecodeReply(.waiting, need: MediaDecodeNeed(offset: 1, count: 2))))
            } else {
                let words = frameWords(pts: call == 1 ? 0 : 1, frame: Int64(call))
                answer(FakeMediaHelper.message(MediaDecodeReply(.frame, values: words), picture))
            }
            return true
        }
        let stream = try openStream(helper.client(), input, size: 4)
        defer { stream.close() }
        XCTAssertEqual(try readVideo(stream)?.pts, .zero)
        awaitTrue("the next frame waits for its bytes") { input.reads == [1] }
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.05))
        XCTAssertEqual(helper.closed, [])
        NotificationCenter.default.post(name: MediaDecodeClient.roomWanted, object: nil)
        awaitTrue("the stalled read gives up its decoder") { helper.closed == helper.opened }
        XCTAssertEqual(input.reads, [1])
        XCTAssertEqual(input.cancels, 0)
        input.releaseReads()
        let next = MediaTime(value: 1, timescale: 30)
        XCTAssertEqual(try readVideo(stream)?.pts, next)
        XCTAssertEqual(helper.sought, [next])
        XCTAssertEqual(helper.opened.count, 2)
        XCTAssertEqual(helper.count(.supply), 0)
    }

    func testOnlyAReadThatFindsNoMemoryTakesThePlacesOfFilmsThatRestOneByOne() throws {
        let helper = FakeMediaHelper(), client = helper.client(), resting = try (0 ..< 2).map { _ in try openStream(client) }
        let needsRoom = Locked(false), holdsReads = Locked(false), reading = Locked<(() -> Void)?>(nil), closing = Locked<(() -> Void)?>(nil)
        func release(_ held: Locked<(() -> Void)?>) {
            held.withLock { answer -> (() -> Void)? in
                defer { answer = nil }
                return answer
            }?()
        }
        helper.answer { command, _, reply in
            switch command {
            case .read:
                let refuse = { reply(FakeMediaHelper.message(MediaDecodeReply(.busy, values: needsRoom.current ? [1] : []))) }
                if holdsReads.current { reading.withLock { $0 = refuse } } else { refuse() }
            case .close: closing.withLock { $0 = { reply(FakeMediaHelper.message(MediaDecodeReply(.done))) } }
            default: return false
            }
            return true
        }
        let playing = try openStream(client), films = Array(helper.opened.prefix(2))
        defer {
            helper.answer(nil)
            [reading, closing].forEach(release)
            (resting + [playing]).forEach { $0.close() }
        }
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.6))
        for _ in 0 ..< 3 { try expectReadFailure(playing, .busy) }
        XCTAssertTrue(try seekStream(playing, to: .zero))
        XCTAssertEqual(helper.closed, [])

        needsRoom.withLock { $0 = true }
        for _ in 0 ..< 3 { try expectReadFailure(playing, .busy) }
        awaitTrue("the first film gives its place") { closing.current != nil }
        XCTAssertTrue(try seekStream(playing, to: .zero))
        XCTAssertEqual(helper.closed, [films[0]])

        holdsReads.withLock { $0 = true }
        let late = Locked(false)
        playing.read { _ in late.withLock { $0 = true } }
        awaitTrue("a read is refused before the memory is back") { reading.current != nil }
        release(closing)
        XCTAssertTrue(try awaitValue { client.prewarm(completion: $0) }) // answered after the close
        holdsReads.withLock { $0 = false }
        release(reading)
        awaitTrue("the refusal arrives late") { late.current }
        XCTAssertTrue(try awaitValue { client.prewarm(completion: $0) })
        XCTAssertEqual(helper.closed, [films[0]])

        for _ in 0 ..< 20 where helper.closed != films {
            try expectReadFailure(playing, .busy)
            RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.01))
        }
        XCTAssertEqual(helper.closed, films)
    }

    func testAStalledOpenGivesUpItsDecoderWhenRoomIsWantedAndStartsOverWithItsBytes() throws {
        let helper = waitingForInput(), client = helper.client(), input = MediaInput(Data([1, 2, 3, 4]), isHeld: true)
        let result = Locked<Result<MediaDecodeStream, MediaDecodeError>?>(nil)
        client.open(input: input, size: 4, identity: "stalled", audio: false) { value in result.withLock { $0 = value } }
        awaitTrue("asked for bytes") { input.reads == [1] }
        NotificationCenter.default.post(name: MediaDecodeClient.roomWanted, object: nil)
        awaitTrue("the stalled open gives up its decoder") { !helper.closed.isEmpty }
        XCTAssertEqual(helper.closed, helper.opened)
        XCTAssertNil(result.current)
        input.releaseReads()
        awaitTrue("asked again") { input.reads == [1, 1] }
        input.releaseReads()
        awaitTrue("opened") { result.current != nil }
        XCTAssertEqual(helper.opened.count, 2)
        try XCTUnwrap(result.current).get().close()
    }

    func testLocalInputsAndPicturesHaveABoundedWaitForBytes() throws {
        let helper = waitingForInput(), client = helper.client()
        client.localInputTimeout = 0.03
        client.pictureInputTimeout = 0.03
        let result: Result<MediaDecodeStream, MediaDecodeError> = try awaitValue {
            client.open(input: MediaInput(Data([1, 2, 3]), isHeld: true), size: 3, identity: "stuck", audio: false, cancellation: MediaDecodeOpenCancellation(), completion: $0)
        }
        guard case .failure(.interrupted) = result else { return XCTFail("\(result)") }
        awaitTrue("the decoder is closed") { helper.closed == helper.opened }
        guard case .failure(.rejected) = try firstFrame(client, MediaInput(isHeld: true), size: 3) else { return XCTFail("a stuck picture must fail") }
        XCTAssertEqual(helper.commands.last { $0.kind == .supply }?.data.last, 0)
    }

    func testAnInputThatAnswersTooMuchIsTreatedAsAFailedRead() throws {
        final class Oversized: MediaDecodeInputSource {
            func read(_ offset: Int64, count: Int32, reply: @escaping (Data?) -> Void) { reply(Data(count: Int(count) + 1)) }
        }
        let helper = waitingForInput()
        guard case .failure(.rejected) = try openResult(helper.client(), Oversized(), size: 4) else { return XCTFail("opened") }
        guard case let .supply(_, _, bytes)? = helper.commands.first(where: { $0.kind == .supply }) else { return XCTFail("nothing supplied") }
        XCTAssertNil(bytes)
    }

    func testAPartialAudioBatchIsDeliveredWhileItsInputDownloads() throws {
        let need = MediaDecodeNeed(offset: 0, count: 4), input = MediaInput(Data([1, 2, 3, 4]), isHeld: true)
        let partial = try audioReply([packet()], need: need), rest = try audioReply([packet(2, pts: 480)], ended: true)
        let helper = FakeMediaHelper { command, _, answer in
            guard command.kind == .read || command.kind == .supply else { return false }
            answer(FakeMediaHelper.message(command.kind == .read ? partial : rest))
            return true
        }
        let stream = try openStream(helper.client(), input, size: 1 << 20, audio: true)
        defer { stream.close() }
        XCTAssertEqual(try readAudio(stream)?.data, packet().data)
        let second = Locked<Data?>(nil)
        stream.read { result in if case let .success(.audio(frame)?) = result { second.withLock { $0 = frame.data } } }
        awaitTrue("waits for the download") { input.reads == [0] }
        XCTAssertNil(second.current)
        input.releaseReads()
        awaitTrue("continues") { second.current == packet(2).data }
        XCTAssertNil(try readAudio(stream)); XCTAssertEqual(helper.count(.read), 1)
    }

    func testOnlyOneOperationRunsPerStreamAndAClosedStreamRefuses() throws {
        let held = Locked<FakeMediaHelper.Reply?>(nil)
        let helper = FakeMediaHelper { command, _, answer in
            guard case .read = command else { return false }
            held.withLock { $0 = answer }
            return true
        }
        let stream = try openStream(helper.client()), first = Locked<MediaDecodeError?>(nil)
        stream.read { if case let .failure(error) = $0 { first.withLock { $0 = error } } }
        try expectReadFailure(stream, .busy)
        stream.close(); stream.close()
        awaitTrue("the pending read is closed") { first.current == .closed }
        try expectReadFailure(stream, .closed)
        XCTAssertFalse(try seekStream(stream, to: .zero)); XCTAssertEqual(helper.closed, [])
        held.current?(FakeMediaHelper.message(MediaDecodeReply(.ended)))
        awaitTrue("the decoder closes after its last answer") { helper.closed == helper.opened }
        XCTAssertFalse(try seekStream(stream, to: .invalid))
    }

    func testBusyDecodersAreRetriedByTheReader() throws {
        let picture = try surface()
        let helper = FakeMediaHelper { command, call, answer in
            guard case .read = command, call < 6 else { return false }
            answer(call < 5 ? FakeMediaHelper.message(MediaDecodeReply(.busy)) : FakeMediaHelper.message(MediaDecodeReply(.frame, values: frameWords()), picture))
            return true
        }
        let stream = try openStream(helper.client(), prefetchVideo: true)
        defer { stream.close() }
        XCTAssertNotNil(try readVideo(stream)); XCTAssertNil(try readVideo(stream))
    }

    func testInvalidRequestsNeverStartTheHelperAndReplyOffTheMainThread() throws {
        for (size, accepted) in [(-1, false), (0, false), (1, true), (68_719_476_736, true), (68_719_476_737, false), (Int64.max, false)] {
            XCTAssertEqual(MediaDecodeInput.accepts(size: size), accepted)
        }
        let helper = FakeMediaHelper(), client = helper.client(), queue = DispatchQueue(label: "media.client.test-replies"), key = DispatchSpecificKey<Bool>()
        queue.setSpecific(key: key, value: true)
        let onQueue: Bool = try awaitValue { done in client.open(input: MediaInput(), size: 0, identity: "media", audio: false, replyQueue: queue) { _ in done(DispatchQueue.getSpecific(key: key) == true) } }
        XCTAssertTrue(onQueue)
        let onMain: Bool = try awaitValue { done in client.open(input: MediaInput(), size: 1, identity: "", audio: false) { _ in done(Thread.isMainThread) } }
        XCTAssertFalse(onMain)
        guard case .failure(.rejected) = try firstFrame(client, size: 0) else { return XCTFail("empty picture accepted") }
        let fifo = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).path
        XCTAssertEqual(mkfifo(fifo, 0o600), 0)
        defer { unlink(fifo) }
        for path in [fifo, "/does-not-exist"] {
            let timing: Result<MediaDecodeTiming, MediaDecodeError> = try awaitValue { client.timing(path: path, completion: $0) }
            guard case .failure(.rejected) = timing else { return XCTFail("\(path) accepted") }
        }
        XCTAssertEqual(helper.launches, 0)
    }

    func testFrameReleasesTravelWithTheNextReadAndFlushWhenIdle() throws {
        let picture = try surface()
        let helper = FakeMediaHelper { command, call, answer in
            guard case .read = command else { return false }
            answer(FakeMediaHelper.message(MediaDecodeReply(.frame, values: frameWords(pts: Int64(call), frame: Int64(call))), picture))
            return true
        }
        let client = helper.client()
        client.releaseDelay = 0.2
        let stream = try openStream(client)
        defer { stream.close() }
        for _ in 0 ..< 20 { autoreleasepool { XCTAssertNotNil(try? readVideo(stream)) } }
        XCTAssertEqual(helper.count(.release), 0)
        awaitTrue("the last frame is released when idle") { helper.released.last == 20 }
        let released = helper.commands.flatMap { command -> [Int64] in
            switch command {
            case let .read(_, frames), let .release(_, frames): return frames
            default: return []
            }
        }
        XCTAssertEqual(released, Array(1 ... 20))
    }

    func testStreamSlotsReturnOnlyWhenTheHelperClosesThem() throws {
        let closing = Locked<[FakeMediaHelper.Reply]>([])
        let helper = FakeMediaHelper { command, _, answer in
            guard case .close = command else { return false }
            closing.withLock { $0.append(answer) }
            return true
        }
        let client = helper.client()
        var streams = try (0 ..< MediaDecodeLimits.maximumStreams - MediaDecodeLimits.audioReservedStreams).map { _ in try openStream(client) }
        try expectOpenFailure(client, .busy)
        streams.append(try openStream(client, audio: true))
        streams[0].close()
        awaitTrue("closing") { closing.current.count == 1 }
        try expectOpenFailure(client, .busy)
        closing.current[0](FakeMediaHelper.message(MediaDecodeReply(.done)))
        awaitTrue("the slot is free") {
            if streams.count == 61, let stream = try? self.openResult(client).get() { streams.append(stream) }
            return streams.count == 62
        }
        streams.forEach { $0.close() }
    }

    func testMetadataCallsCoalesceAndAreCachedAndPoisonTheirFile() throws {
        try withTempFile(data: Data([1, 2, 3, 4]), ext: "mp4") { url in
            let facts = ([2, 2, 0, 640, 360, 30, 0] as [Double]).map(MediaDecodeWire.word) + [1, 1], held = Locked<FakeMediaHelper.Reply?>(nil)
            let helper = FakeMediaHelper { command, _, answer in
                switch command {
                case .metadata("mp4"): held.withLock { $0 = answer }
                case .timing: answer(.blamedCrash)
                default: return false
                }
                return true
            }
            let client = helper.client(), received = Locked<[MediaDecodeMetadata]>([])
            let cancelled = MediaDecodeOpenCancellation()
            client.metadata(path: url.path, cancellation: cancelled) { _ in XCTFail("a cancelled metadata request answered") }
            for _ in 0 ..< 4 { client.metadata(path: url.path) { result in if case let .success(value) = result { received.withLock { $0.append(value) } } } }
            awaitTrue("asked") { held.current != nil }
            cancelled.cancel()
            held.current?(FakeMediaHelper.message(MediaDecodeReply(.facts, values: facts, title: "Demo Track", performer: "Demo Artist")))
            awaitTrue("all answered") { received.current.count == 4 }
            XCTAssertEqual(received.current.map(\.duration), [2, 2, 2, 2])
            XCTAssertEqual(received.current.map(\.title), ["Demo Track", "Demo Track", "Demo Track", "Demo Track"])
            XCTAssertEqual(received.current.map(\.performer), ["Demo Artist", "Demo Artist", "Demo Artist", "Demo Artist"])
            let cached: Result<MediaDecodeMetadata, MediaDecodeError> = try awaitValue { client.metadata(path: url.path, completion: $0) }
            XCTAssertTrue(try cached.get().hasVideo); XCTAssertEqual(try cached.get().title, "Demo Track"); XCTAssertEqual(try cached.get().performer, "Demo Artist"); XCTAssertEqual(helper.count(.metadata), 1)
            for _ in 0 ..< 2 {
                let timing: Result<MediaDecodeTiming, MediaDecodeError> = try awaitValue { client.timing(path: url.path, completion: $0) }
                guard case .failure(.poisoned) = timing else { return XCTFail("\(timing)") }
            }
            XCTAssertEqual(helper.count(.timing), 1)
            let copy = url.appendingPathExtension("copy")
            try Data([1, 2, 3, 4]).write(to: copy)
            defer { try? FileManager.default.removeItem(at: copy) }
            awaitTrue("the same bytes under another name stay poisoned") {
                let timing: Result<MediaDecodeTiming, MediaDecodeError>? = try? self.awaitValue { client.timing(path: copy.path, completion: $0) }
                if case .failure(.poisoned)? = timing { return true } else { return false }
            }
            XCTAssertEqual(helper.count(.timing), 1)
        }
    }

    func testASecondMetadataRequestCanStartBeforeTheCancelledOneAnswers() throws {
        try withTempFile(data: Data([1, 2, 3]), ext: "mp4") { url in
            let replies = Locked<[FakeMediaHelper.Reply]>([])
            let helper = FakeMediaHelper { command, _, answer in
                guard case .metadata("mp4") = command else { return false }
                replies.withLock { $0.append(answer) }
                return true
            }
            let client = helper.client(), cancelled = MediaDecodeOpenCancellation(), titles = Locked<[String]>([])
            client.metadata(path: url.path, cancellation: cancelled) { _ in XCTFail("cancelled") }
            awaitTrue("first request") { replies.current.count == 1 }
            cancelled.cancel()
            client.metadata(path: url.path) { result in titles.withLock { $0.append((try? result.get().title) ?? "") } }
            awaitTrue("second request") { replies.current.count == 2 }
            let facts = ([2, 2, 0, 640, 360, 30, 0] as [Double]).map(MediaDecodeWire.word) + [1, 1]
            for (reply, title) in zip(replies.current, ["old", "new"]) { reply(FakeMediaHelper.message(MediaDecodeReply(.facts, values: facts, title: title))) }
            awaitTrue("only the second answer") { titles.current == ["new"] }
            let cached: Result<MediaDecodeMetadata, MediaDecodeError> = try awaitValue { client.metadata(path: url.path, completion: $0) }
            XCTAssertEqual(try cached.get().title, "new")
            XCTAssertEqual(helper.count(.metadata), 2)
        }
    }

    func testCancelledPicturesReportNothingAndReleaseTheirPlaces() throws {
        let held = Locked<[FakeMediaHelper.Reply]>([]), helper = FakeMediaHelper { command, _, answer in
            guard case .firstFrame = command else { return false }
            held.withLock { $0.append(answer) }
            return true
        }
        let client = helper.client()
        let requests = (0 ..< 10).map { index in
            client.firstFrame(input: MediaInput(), size: 1, identity: "\(index)", maximumSize: CGSize(width: 64, height: 64)) { _ in XCTFail("a cancelled picture answered") }
        }
        awaitTrue("eight run") { held.current.count == 8 }
        requests.forEach { $0.cancel() }
        held.current.forEach { $0(FakeMediaHelper.message(MediaDecodeReply(.rejected))) }
        awaitTrue("their decoders close") { helper.closed.count == 8 }
        helper.answer(nil)
        guard case .failure(.rejected) = try firstFrame(client) else { return XCTFail("no place was released") }
        XCTAssertEqual(helper.count(.firstFrame), 9)
    }

    func testCancellingALocalOpenBeforeDuringAndAfterIt() throws {
        let held = Locked<FakeMediaHelper.Reply?>(nil), helper = FakeMediaHelper(), client = helper.client()
        func open(_ cancellation: MediaDecodeOpenCancellation, completion: @escaping (Result<MediaDecodeStream, MediaDecodeError>) -> Void) {
            client.open(input: MediaInput(), size: 1, identity: "local", audio: true, cancellation: cancellation, completion: completion)
        }
        let early = MediaDecodeOpenCancellation()
        early.cancel()
        guard case .failure(.closed) = try awaitValue({ open(early, completion: $0) }) else { return XCTFail("a cancelled open ran") }
        XCTAssertEqual(helper.launches, 0)

        helper.answer { command, _, answer in
            guard case .open = command else { return false }
            held.withLock { $0 = answer }
            return true
        }
        let during = MediaDecodeOpenCancellation(), result = Locked<Result<MediaDecodeStream, MediaDecodeError>?>(nil)
        open(during) { value in result.withLock { $0 = value } }
        awaitTrue("opening") { held.current != nil }
        during.cancel()
        awaitTrue("cancelled") { if case .failure(.closed)? = result.current { return true } else { return false } }
        XCTAssertEqual(helper.closed, [])
        held.current?(FakeMediaHelper.message(MediaDecodeReply(.opened, info: infoWords(audio: true))))
        awaitTrue("the late stream is closed") { helper.closed == helper.opened }

        helper.answer(nil)
        let after = MediaDecodeOpenCancellation(), stream: Result<MediaDecodeStream, MediaDecodeError> = try awaitValue { open(after, completion: $0) }
        after.cancel()
        awaitTrue("the open stream is closed") { helper.closed.count == 2 }
        try expectReadFailure(stream.get(), .closed)
    }
}
