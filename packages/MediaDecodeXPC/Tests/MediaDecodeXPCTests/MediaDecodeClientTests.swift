import XCTest
import IOSurface
import CoreMedia
import CoreVideo
import MediaDecodeTransport
@testable import MediaDecodeXPC

final class MediaDecodeClientTests: XCTestCase {
    func testConcurrentMetadataCallsCoalesceToOneXPCRoundTrip() throws {
        try withFileHostClient(data: Data([1, 2, 3, 4]), ext: "mp4") { url, host, client in
            let lock = NSLock(), ready = (0 ..< 4).map { _ in expectation(description: "metadata") }
            let pixel = try makePixelBuffer(width: 8, height: 6)
            var rpcCount = 0
            host.metadataReply = { _, board, slot, _, reply in
                lock.lock(); rpcCount += 1; lock.unlock()
                DispatchQueue.global().asyncAfter(deadline: .now() + 0.08) {
                    MediaDecodeLimits.writeMetadata(([2.0, 2, 0, 640, 360, 30, 0] as [Double]).map { Int64(bitPattern: $0.bitPattern) } + [1, 1], board: board, slot: slot)
                    reply(true, "Song", "Artist", CVPixelBufferGetIOSurface(pixel)?.takeUnretainedValue())
                }
            }
            for done in ready {
                client.metadata(path: url.path) { result in
                    let value = try? result.get()
                    XCTAssertEqual(value?.duration, 2); XCTAssertEqual(value?.hasAudio, true)
                    XCTAssertEqual(value?.videoSize, CGSize(width: 640, height: 360))
                    XCTAssertEqual(value?.title, "Song"); XCTAssertEqual(value?.performer, "Artist")
                    XCTAssertEqual(value?.artwork?.width, 8); XCTAssertEqual(value?.artwork?.height, 6)
                    done.fulfill()
                }
            }
            wait(for: ready, timeout: 5)
            XCTAssertEqual(rpcCount, 1)
        }
    }

    func testMetadataWaitersCompleteWithClosedOnClientDeinit() throws {
        let host = MediaDecodeTestHost()
        defer { host.stop() }
        host.pingReply = { _ in }
        try withTempFile(data: Data(repeating: 0, count: 64), ext: "mp4") { url in
            let completed = expectation(description: "metadata waiter failed on deinit")
            var observedError: MediaDecodeError?
            do {
                let client = MediaDecodeClient(makeConnection: host.makeConnection)
                client.metadata(path: url.path) { if case let .failure(error) = $0 { observedError = error }; completed.fulfill() }
                RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))
            }
            wait(for: [completed], timeout: 2)
            XCTAssertEqual(observedError, .closed)
        }
    }

    func testPlaybackRepliesKeepDisplayPriorityWithoutAService() throws {
        let stream = MediaDecodeStream(client: MediaDecodeClient(makeConnection: { nil }), token: UUID(), info: try XCTUnwrap(MediaDecodeInfo(wire: videoInfoWire())))
        let replied = expectation(description: "playback reply")
        stream.read { _ in XCTAssertEqual(qos_class_self(), QOS_CLASS_USER_INTERACTIVE); replied.fulfill() }
        wait(for: [replied], timeout: 1)
    }

    func testFirstVideoAndAudioArriveWithOpenAndSeekDiscardsThem() throws {
        try withFileHostClient { url, host, client in
            let pixel = try makePixelBuffer(width: 2, height: 2)
            let surface = try XCTUnwrap(CVPixelBufferGetIOSurface(pixel)?.takeUnretainedValue())
            host.openFrame = (surface, MediaDecodeWire.encode([0, 1, 30, 0, 0, 1, 0, 0, 0, 0, 0, 0, 0, 0]))
            host.shouldReplyToOpen = { _, board, slot in MediaDecodeLimits.writeMetadata(videoInfoValues(frameRate: 30), board: board, slot: slot) }
            for seekFirst in [false, true] {
                let stream = try openStream(client, path: url.path)
                defer { stream.close() }
                XCTAssertEqual(stream.info.frameRate, 30)
                if seekFirst { XCTAssertTrue(seekStream(stream, to: CMTime(value: 1, timescale: 2))) }
                let result = try readStream(stream)
                if seekFirst { if case .success(nil) = result {} else { XCTFail("seek replayed bootstrap video") } }
                else {
                    guard case let .success(.video(frame)) = result else { return XCTFail("initial video missing") }
                    XCTAssertEqual(frame.pts, .zero); XCTAssertEqual(frame.duration, CMTime(value: 1, timescale: 30)); XCTAssertEqual(host.readCount, 0)
                }
            }
            XCTAssertEqual(host.readCount, 1)
        }
        try withFileHostClient { url, host, client in
            let packet = MediaDecodeAudioRecord(data: Data(repeating: 7, count: 40), pts: .zero, sampleCount: 10)
            let bytes = try XCTUnwrap(MediaDecodeAudioBatch.encode([packet], channels: 2))
            host.didOpenRing = { ring in XCTAssertEqual(MDRingWrite(try! XCTUnwrap(ring), MediaDecodeLimits.audioCapacity, bytes as CFData, 0, bytes.count), bytes.count) }
            host.shouldReplyToOpen = { _, board, slot in MediaDecodeLimits.writeMetadata(audioInfoValues(bootstrapBytes: Int64(bytes.count)), board: board, slot: slot) }
            for seekFirst in [false, true] {
                let stream = try openStream(client, path: url.path, audio: true)
                defer { stream.close() }
                if seekFirst { XCTAssertTrue(seekStream(stream, to: CMTime(value: 1, timescale: 2))) }
                let result = try readStream(stream)
                if seekFirst { if case .success(nil) = result {} else { XCTFail("seek replayed bootstrap packet") } }
                else {
                    guard case let .success(.audio(frame)) = result else { return XCTFail("initial PCM missing") }
                    XCTAssertEqual(frame.data, packet.data); XCTAssertEqual(frame.pts, packet.pts); XCTAssertEqual(host.readCount, 0)
                }
            }
            XCTAssertEqual(host.readCount, 1)
        }
    }

    func testServiceColorMetadataOnTheSurfaceIsNeverRead() throws {
        try withFileHostClient { url, host, client in
            let pixel = try makePixelBuffer(width: 2, height: 2)
            let surface = try XCTUnwrap(CVPixelBufferGetIOSurface(pixel)?.takeUnretainedValue())
            let hostile = Data(repeating: 0x41, count: 4096) as CFData
            IOSurfaceSetValue(surface, kIOSurfaceICCProfile, hostile)
            IOSurfaceSetValue(surface, kIOSurfaceColorSpace, hostile)
            IOSurfaceSetValue(surface, "IOSurfaceTransferFunction" as CFString, kCVImageBufferTransferFunction_ITU_R_709_2)
            IOSurfaceSetValue(surface, "IOSurfaceYCbCrMatrix" as CFString, kCVImageBufferYCbCrMatrix_ITU_R_601_4)
            IOSurfaceSetValue(surface, "IOSurfaceColorPrimaries" as CFString, kCVImageBufferColorPrimaries_P3_D65)
            IOSurfaceSetValue(surface, "IOSurfaceGammaLevel" as CFString, 4.0 as CFNumber)
            host.openFrame = (surface, MediaDecodeWire.encode([0, 1, 30, 0, 0, 1, 2, 1, 1, 0, 1, 0, 0, 0]))
            host.shouldReplyToOpen = { _, board, slot in MediaDecodeLimits.writeMetadata(videoInfoValues(frameRate: 30), board: board, slot: slot) }
            let stream = try openStream(client, path: url.path)
            defer { stream.close() }
            guard case let .success(.video(frame)) = try readStream(stream) else { return XCTFail("missing video") }
            XCTAssertNil(IOSurfaceCopyValue(surface, kIOSurfaceICCProfile))
            XCTAssertNil(IOSurfaceCopyValue(surface, "IOSurfaceGammaLevel" as CFString))
            XCTAssertFalse((IOSurfaceCopyValue(surface, kIOSurfaceColorSpace) as? Data) == (hostile as Data))
            XCTAssertEqual(IOSurfaceCopyValue(surface, "IOSurfaceYCbCrMatrix" as CFString) as? String, kCVImageBufferYCbCrMatrix_ITU_R_709_2 as String)
            XCTAssertEqual(IOSurfaceCopyValue(surface, "IOSurfaceColorPrimaries" as CFString) as? String, kCVImageBufferColorPrimaries_ITU_R_709_2 as String)
            let attachments = try XCTUnwrap(CVBufferGetAttachments(frame.pixelBuffer, .shouldPropagate) as? [String: Any])
            XCTAssertNil(attachments[kCVImageBufferICCProfileKey as String])
            XCTAssertNil(attachments[kCVImageBufferGammaLevelKey as String])
            XCTAssertEqual(attachments[kCVImageBufferTransferFunctionKey as String] as? String, kCVImageBufferTransferFunction_sRGB as String)
            XCTAssertEqual(attachments[kCVImageBufferYCbCrMatrixKey as String] as? String, kCVImageBufferYCbCrMatrix_ITU_R_709_2 as String)
            XCTAssertEqual(attachments[kCVImageBufferColorPrimariesKey as String] as? String, kCVImageBufferColorPrimaries_ITU_R_709_2 as String)
            XCTAssertEqual(attachments[kCVImageBufferChromaLocationTopFieldKey as String] as? String, kCVImageBufferChromaLocation_Left as String)
            XCTAssertEqual(MediaDecodeImages.videoColorSpaceIndex(attachments[kCVImageBufferCGColorSpaceKey as String] as! CGColorSpace)?.transfer, 1)
            if #available(macOS 10.15, *) {
                XCTAssertEqual(attachments[kCVImageBufferAlphaChannelModeKey as String] as? String, kCVImageBufferAlphaChannelMode_StraightAlpha as String)
            }
        }
    }

    func testVideoBootstrapAndExplicitAssetDurationValidation() {
        let values: [Int64] = [0, 1, 30, 0, 0, 1, 1, 1, 1, 0, 0, 0, 0, 0]
        XCTAssertEqual(MediaDecodeOpenReply.video(MediaDecodeWire.encode(values)), values)
        for index in [2, 3, 4, 5, 6, 7, 8, 9, 10, 13] {
            var invalid = values; invalid[index] = Int64.max
            XCTAssertNil(MediaDecodeOpenReply.video(MediaDecodeWire.encode(invalid)))
        }
        XCTAssertNil(MediaDecodeOpenReply.video(Data()))
        XCTAssertNil(MediaDecodeOpenReply.video(MediaDecodeWire.encode(values + [1])))

        var timing: [Int64] = [1, 2, 30, 0, 0, 1, 0, 0, 0, 0, 0, 60, 1, 1]
        XCTAssertEqual(MediaDecodeFrameTiming.duration(timing, asset: true), CMTime(value: 2, timescale: 60))
        timing[1] = 0; timing[11] = 0; timing[12] = 0
        XCTAssertEqual(MediaDecodeFrameTiming.duration(timing, asset: true), .invalid)
        XCTAssertNil(MediaDecodeFrameTiming.duration(timing, asset: false))
        timing[11] = Int64.max; timing[12] = 1
        XCTAssertNil(MediaDecodeFrameTiming.duration(timing, asset: true))
        timing[11] = 30; timing[12] = 4
        XCTAssertNil(MediaDecodeFrameTiming.duration(timing, asset: true))
    }

    func testMissingTrackAndExtremeDurationRepliesAreRejectedWithExpectedErrors() throws {
        try withFileHostClient { url, host, client in
            for (id, expected) in [(MediaDecodeLimits.missingTrack, MediaDecodeError.missingTrack), (0, .rejected)] {
                host.openResult = id
                expectOpenFailure(client, path: url.path, expected: expected)
            }
            host.openResult = nil
            host.shouldReplyToOpen = { _, board, slot in MediaDecodeLimits.writeMetadata(videoInfoValues(durationValue: Int64.max), board: board, slot: slot) }
            expectOpenFailure(client, path: url.path)
        }
    }

    func testAudioRingIsReusedOnlyAfterRemoteCloseAcknowledgement() throws {
        try withFileHostClient { url, host, client in
            var rings: [IOSurface] = []
            var closeReplies: [() -> Void] = []
            host.didOpenRing = { if let ring = $0 { rings.append(ring) } }
            host.closeReply = { closeReplies.append($0) }
            var first: MediaDecodeStream? = try openStream(client, path: url.path, audio: true)
            first?.close(); first?.close(); first = nil
            let second = try openStream(client, path: url.path, audio: true)
            XCTAssertEqual(rings.count, 2); XCTAssertNotEqual(IOSurfaceGetID(rings[0]), IOSurfaceGetID(rings[1]))
            waitBriefly(0.02)
            XCTAssertEqual(closeReplies.count, 1)
            var state = IOSurfacePurgeabilityState()
            XCTAssertEqual(rings[0].setPurgeable(.purgeableKeepCurrent, oldState: &state), KERN_SUCCESS)
            XCTAssertEqual(state, [])
            closeReplies.removeFirst()()
            let deadline = Date(timeIntervalSinceNow: 2)
            while state.isEmpty && Date() < deadline {
                XCTAssertEqual(rings[0].setPurgeable(.purgeableKeepCurrent, oldState: &state), KERN_SUCCESS)
                if state.isEmpty { RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.01)) }
            }
            XCTAssertEqual(rings[0].setPurgeable(.purgeableEmpty, oldState: &state), KERN_SUCCESS)
            XCTAssertTrue(state == .purgeableVolatile || state == .purgeableEmpty)
            let third = try openStream(client, path: url.path, audio: true)
            XCTAssertEqual(rings.count, 3)
            XCTAssertEqual(rings[2].setPurgeable(.purgeableKeepCurrent, oldState: &state), KERN_SUCCESS)
            XCTAssertEqual(state, []); XCTAssertEqual(IOSurfaceGetID(rings[0]), IOSurfaceGetID(rings[2]))
            second.close(); third.close()
        }
    }

    func testNativeFaultDuringDuplicateClosePoisonsOnlyTheClosingPayload() throws {
        try withTempDirectory { directory in
            let culprit = directory.appendingPathComponent("culprit.webm"), healthy = directory.appendingPathComponent("healthy.webm")
            try Data([1]).write(to: culprit); try Data([2]).write(to: healthy)
            let disconnected = expectation(description: "fault attributed while closing")
            var observedDisconnect = false
            try withHostClient(onDisconnect: { _, _ in if !observedDisconnect { observedDisconnect = true; disconnected.fulfill() } }) { host, client in
                var board: IOSurface?, slots: [Int32] = [], closeRequests = 0
                host.shouldReplyToOpen = { _, value, slot in board = value; slots.append(slot); return true }
                let closeArrived = expectation(description: "first close pending teardown")
                host.closeReply = { closeRequests += 1; if closeRequests == 1 { closeArrived.fulfill() } else { $0() } }
                var first: MediaDecodeStream? = try openStream(client, path: culprit.path)
                first?.close(); first?.close(); first = nil
                wait(for: [closeArrived], timeout: 2)
                let second = try openStream(client, path: healthy.path)
                XCTAssertEqual(closeRequests, 1); XCTAssertEqual(slots.count, 2); XCTAssertNotEqual(slots[0], slots[1])
                MediaDecodeLimits.marker(try XCTUnwrap(board), slot: slots[0])?.state = 2
                host.disconnect()
                wait(for: [disconnected], timeout: 2)
                expectOpenFailure(client, path: culprit.path, expected: .poisoned)
                let replacement = try openStream(client, path: healthy.path)
                second.close(); replacement.close()
            }
        }
    }

    func testDisconnectLogCarriesBoardMarkersAndPoisonCount() throws {
        try withFileHostClient(ext: "webm") { culprit, host, client in
            let lock = NSLock()
            var messages: [String] = []
            let logged = expectation(description: "poison logged")
            MediaDecodeClient.log = { text in
                lock.lock(); messages.append(text); let done = text.contains("poisoned=1"); lock.unlock()
                if done { logged.fulfill() }
            }
            defer { MediaDecodeClient.log = nil }
            let stream = try openStream(client, path: culprit.path)
            defer { stream.close() }
            let slot = host.lastSlot
            MediaDecodeLimits.marker(try XCTUnwrap(host.lastBoard), slot: slot)?.state = 2
            host.disconnect()
            wait(for: [logged], timeout: 2)
            lock.lock(); let all = messages; lock.unlock()
            XCTAssertTrue(all.contains { $0.contains("MediaDecodeService disconnected error=interrupted") && $0.contains("phase=ready") && $0.contains("markers=[\(slot):2]") }, "\(all)")
        }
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
        for _ in 0 ..< 20 { XCTAssertTrue(renewed.interrupted(at: 10)); renewed.progressed(from: .zero, to: CMTime(value: 1, timescale: 30)) }
        XCTAssertFalse(renewed.expired(at: 100)); XCTAssertTrue(renewed.interrupted(at: 100)); XCTAssertTrue(renewed.expired(at: 115))
    }

    func testRepeatedFailureStopsRestartingAndWatchdogQuarantines() throws {
        for (markerValue, expectedError, expectedOpens) in [(UInt32(1), MediaDecodeError.unavailable, 4), (UInt32(3), .poisoned, 1)] {
            try withTempFile(data: Data()) { journal in
                try withFileHostClient(poisonFile: journal) { url, host, client in
                    var opens = 0, marker: MediaDecodeLimits.Marker?
                    host.shouldReplyToOpen = { count, board, slot in opens = count; marker = MediaDecodeLimits.marker(board, slot: slot); return true }
                    host.shouldReplyToRead = { _ in marker?.state = markerValue; host.disconnect(); return false }
                    let stream = try openStream(client, path: url.path)
                    defer { stream.close() }
                    if case let .failure(error) = try readStream(stream, timeout: 3) { XCTAssertEqual(error, expectedError) } else { XCTFail("Expected terminal item failure") }
                    XCTAssertEqual(opens, expectedOpens)
                    if expectedError == .poisoned {
                        for owner in [client, MediaDecodeClient(poisonFile: journal, makeConnection: host.makeConnection)] {
                            expectOpenFailure(owner, path: url.path, expected: .poisoned)
                        }
                        XCTAssertEqual(opens, 1)
                    }
                }
            }
        }
    }

    func testThumbnailWatchdogIsTerminalAcrossResourcesGrowthAndRestart() throws {
        try withTempFile(data: Data()) { journal in
            try withHostClient(poisonFile: journal) { host, first in
                let identity = UUID().uuidString
                var calls = 0
                host.firstFrameReply = { board, slot, reply in
                    calls += 1
                    if calls == 1 { MediaDecodeLimits.marker(board, slot: slot)?.state = 3; host.disconnect() } else { reply(-1, nil) }
                }
                let requests = [(identity, "original"), (identity, "redownload"), (identity + "-growth", "original"), (identity, "restart"), (identity + "-more", "redownload"), (UUID().uuidString, "healthy")]
                for (index, request) in requests.enumerated() {
                    let owner = index == 3 ? MediaDecodeClient(poisonFile: journal, makeConnection: host.makeConnection) : first
                    let done = expectation(description: "terminal thumbnail callback")
                    owner.firstFrame(input: StubMediaInput(), size: Int64(index + 1), identity: request.0, resourceIdentity: request.1, maximumSize: CGSize(width: 800, height: 800)) { result in
                        XCTAssertFalse(Thread.isMainThread)
                        if case let .failure(error) = result { XCTAssertEqual(error, index == 5 ? .rejected : .poisoned) } else { XCTFail("Unexpected pixels") }
                        done.fulfill()
                    }
                    wait(for: [done], timeout: 3)
                }
                XCTAssertEqual(calls, 2)
            }
        }
    }

    func testLargeInputContactsServiceWithoutReadingWholeFile() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let descriptor = Darwin.open(url.path, O_RDWR | O_CREAT | O_EXCL, 0o600)
        XCTAssertGreaterThanOrEqual(descriptor, 0)
        defer { Darwin.close(descriptor); unlink(url.path) }
        XCTAssertEqual(ftruncate(descriptor, 1_073_741_824), 0)
        let contacted = expectation(description: "bounded startup")
        MediaDecodeClient(makeConnection: { contacted.fulfill(); return nil }).open(path: url.path, audio: false) { _ in }
        wait(for: [contacted], timeout: 0.3)
    }

    func testSlowReadGetsItsOwnDeadlineAfterAFastOpen() throws {
        let timedOut = expectation(description: "unanswered read timed out")
        try withFileHostClient(onDisconnect: { _, _ in timedOut.fulfill() }) { url, host, client in
            client.timeout = 0.4
            let stream = try openStream(client, path: url.path)
            defer { stream.close() }
            RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.25))
            host.readDelay = 0.25
            if case .failure = try readStream(stream) { XCTFail("Read timed out before its own deadline") }
            host.shouldReplyToRead = { _ in false }
            let started = ProcessInfo.processInfo.systemUptime
            stream.read { _ in }
            wait(for: [timedOut], timeout: 2)
            XCTAssertGreaterThanOrEqual(ProcessInfo.processInfo.systemUptime - started, 0.39)
        }
    }

    func testHealthyIdleStreamReopensAfterHelperInterruption() throws {
        try withFileHostClient { url, host, client in
            func openInputDescriptors() throws -> Int {
                var input = stat()
                XCTAssertEqual(stat(url.path, &input), 0)
                return try FileManager.default.contentsOfDirectory(atPath: "/dev/fd").compactMap(Int32.init).filter {
                    var candidate = stat()
                    return fstat($0, &candidate) == 0 && candidate.st_dev == input.st_dev && candidate.st_ino == input.st_ino
                }.count
            }
            let baseline = try openInputDescriptors()
            let recovered = expectation(description: "reopened"), recoveryStarted = expectation(description: "idle recovery"), recoveryReady = expectation(description: "idle ready"), resumedPosition = expectation(description: "restored seek")
            host.shouldReplyToOpen = { _, board, slot in MediaDecodeLimits.writeMetadata(videoInfoValues(frameRate: 29.97), board: board, slot: slot) }
            host.didSeek = { if $0 == 2 { XCTAssertEqual($1, CMTime(value: 15015, timescale: 30000)); resumedPosition.fulfill() } }
            host.didOpen = { XCTAssertFalse(host.lastHardwarePreference); XCTAssertTrue(host.lastIgnoreEditList); if $0 == 2 { recovered.fulfill() } }
            var stream: MediaDecodeStream? = try openStream(client, path: url.path, hardware: false, ignoreEditList: true)
            XCTAssertEqual(stream?.info.frameRate, 29.97)
            var readyNotifications = 0
            stream?.setStateHandler {
                switch $0 {
                case .ready: readyNotifications += 1; if readyNotifications == 2 { recoveryReady.fulfill() }
                case .recovering: recoveryStarted.fulfill()
                case let .failed(error): XCTFail("healthy stream failed: \(error)")
                }
            }
            XCTAssertTrue(seekStream(try XCTUnwrap(stream), to: CMTime(value: 15015, timescale: 30000)))
            host.disconnect()
            wait(for: [recovered, recoveryStarted, recoveryReady, resumedPosition], timeout: 2)
            if case .failure = try readStream(try XCTUnwrap(stream)) { XCTFail("healthy stream must survive interruption") }
            let recoveredDescriptors = try openInputDescriptors()
            stream?.close(); stream = nil
            XCTAssertGreaterThan(recoveredDescriptors, baseline)
            let deadline = Date(timeIntervalSinceNow: 2)
            while try openInputDescriptors() > baseline && Date() < deadline { RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.01)) }
            XCTAssertEqual(try openInputDescriptors(), baseline)
        }
    }

    func testPrewarmedStandbyRecoversHealthyStreamsBeforeColdRelaunchCompletes() throws {
        _ = try requireBoard()
        let primary = MediaDecodeTestHost(), standby = MediaDecodeTestHost()
        defer { primary.stop(); standby.stop() }
        try withTempDirectory { directory in
            let healthy = directory.appendingPathComponent("healthy.webm"), culprit = directory.appendingPathComponent("culprit.webm")
            try Data([1]).write(to: healthy); try Data([2]).write(to: culprit)
            var previousBoard: IOSurface?, culpritSlot: Int32 = -1
            primary.shouldReplyToOpen = { _, board, slot in previousBoard = board; culpritSlot = slot; return true }
            let client = MediaDecodeClient(makeRecoveryConnection: standby.makeConnection, makeConnection: primary.makeConnection)
            let warmed = expectation(description: "prewarmed")
            client.prewarm { XCTAssertTrue($0); XCTAssertFalse(Thread.isMainThread); warmed.fulfill() }
            wait(for: [warmed], timeout: 2)
            let streams = try [openStream(client, path: healthy.path), openStream(client, path: healthy.path)]
            let bad = try openStream(client, path: culprit.path)
            defer { streams.forEach { $0.close() }; bad.close() }
            let recovering = expectation(description: "recovered"), registered = expectation(description: "registered")
            recovering.expectedFulfillmentCount = 2; registered.expectedFulfillmentCount = 2
            for stream in streams {
                var interrupted = false
                stream.setStateHandler {
                    switch $0 {
                    case .recovering: interrupted = true
                    case .ready: if interrupted { recovering.fulfill() } else { registered.fulfill() }
                    case let .failed(error): XCTFail("Healthy stream failed: \(error)")
                    }
                }
            }
            for stream in streams { XCTAssertTrue(seekStream(stream, to: CMTime(value: 1, timescale: 2))) }
            wait(for: [registered], timeout: 2)
            let sought = expectation(description: "standby restores exact position")
            sought.expectedFulfillmentCount = 2
            standby.didSeek = { XCTAssertEqual($1, CMTime(value: 1, timescale: 2)); sought.fulfill() }
            standby.shouldReplyToOpen = { _, board, _ in XCTAssertNotEqual(IOSurfaceGetID(board), IOSurfaceGetID(previousBoard!)); return true }
            primary.pingReply = { _ in }
            MediaDecodeLimits.marker(try XCTUnwrap(previousBoard), slot: culpritSlot)?.state = 2
            primary.disconnect()
            wait(for: [recovering, sought], timeout: 0.25)
            expectOpenFailure(client, path: culprit.path, expected: .poisoned)
        }
    }

    func testAttributedRecoveryCrashesRemainTerminal() throws {
        for (duringSeek, prefetchVideo) in [(false, false), (true, false), (false, true), (true, true)] {
            try withFileHostClient { url, host, client in
                let poisoned = expectation(description: "poisoned during recovery"), noRetry = expectation(description: "no retry")
                noRetry.isInverted = true
                var recoveryBoard: IOSurface?, recoverySlot: Int32 = 0
                host.shouldReplyToOpen = { count, board, slot in
                    if count >= 3 { noRetry.fulfill() }
                    if count == 2 {
                        recoveryBoard = board; recoverySlot = slot
                        if !duringSeek { MediaDecodeLimits.marker(board, slot: slot)?.state = 2; host.disconnect(); return false }
                    }
                    return true
                }
                host.shouldReplyToSeek = { count in
                    if count == 2 { MediaDecodeLimits.marker(recoveryBoard!, slot: recoverySlot)?.state = 2; host.disconnect(); return false }
                    return true
                }
                let stream = try openStream(client, path: url.path, prefetchVideo: prefetchVideo)
                defer { stream.close() }
                var failures = 0
                stream.setStateHandler { if case let .failed(error) = $0 { XCTAssertEqual(error, .poisoned); failures += 1; if failures == 1 { poisoned.fulfill() } } }
                if duringSeek { XCTAssertTrue(seekStream(stream, to: CMTime(value: 1, timescale: 2))) }
                host.disconnect()
                wait(for: [poisoned], timeout: 2); wait(for: [noRetry], timeout: 0.3)
                XCTAssertEqual(failures, 1)
                if case let .failure(error) = try readStream(stream) { XCTAssertEqual(error, .poisoned) } else { XCTFail("poison read succeeded") }
            }
        }
    }

    func testCancelledRecoveryRetainsNativeFaultAttribution() throws {
        for duringSeek in [false, true] {
            try withTempDirectory { directory in
                let culprit = directory.appendingPathComponent("culprit.webm"), healthy = directory.appendingPathComponent("healthy.webm")
                try Data([1]).write(to: culprit); try Data([2]).write(to: healthy)
                let recovering = expectation(description: "native recovery pending"), faulted = expectation(description: "fault observed")
                var recoveryBoard: IOSurface?, recoverySlot: Int32 = 0, otherSlot: Int32 = 0, disconnectCount = 0
                try withHostClient(onDisconnect: { _, markers in
                    disconnectCount += 1; if disconnectCount == 2 { XCTAssertEqual(markers[recoverySlot], 2); faulted.fulfill() }
                }) { host, client in
                    host.shouldReplyToOpen = { count, board, slot in
                        if count == 2 { recoveryBoard = board; recoverySlot = slot; if !duringSeek { recovering.fulfill(); return false } }
                        else if count == 3 { otherSlot = slot }
                        return true
                    }
                    host.shouldReplyToSeek = { if $0 == 2 { recovering.fulfill(); return false }; return true }
                    host.closeReply = { _ in }
                    var stream: MediaDecodeStream? = try openStream(client, path: culprit.path)
                    if duringSeek { XCTAssertTrue(seekStream(try XCTUnwrap(stream), to: CMTime(value: 1, timescale: 2))) }
                    host.disconnect()
                    wait(for: [recovering], timeout: 2)
                    stream?.close(); stream?.close(); stream = nil
                    let other = try openStream(client, path: healthy.path)
                    XCTAssertNotEqual(recoverySlot, otherSlot)
                    MediaDecodeLimits.marker(try XCTUnwrap(recoveryBoard), slot: recoverySlot)?.state = 2
                    host.disconnect()
                    wait(for: [faulted], timeout: 2)
                    expectOpenFailure(client, path: culprit.path, expected: .poisoned)
                    let replacement = try openStream(client, path: healthy.path)
                    other.close(); replacement.close()
                }
            }
        }
    }

    func testAttributedInputAlsoTerminatesPendingDuplicateRecovery() throws {
        try withFileHostClient { url, host, client in
            let noReopen = expectation(description: "no reopen")
            noReopen.isInverted = true
            var firstBoard: IOSurface?, firstSlot: Int32 = 0
            host.shouldReplyToOpen = { count, board, slot in
                if count == 1 { firstBoard = board; firstSlot = slot }
                if count > 2 { noReopen.fulfill() }
                return true
            }
            let streams = try [openStream(client, path: url.path), openStream(client, path: url.path)]
            defer { streams.forEach { $0.close() } }
            let failed = expectation(description: "both fail poisoned")
            failed.expectedFulfillmentCount = 2
            streams.forEach { $0.setStateHandler { if case let .failed(error) = $0 { XCTAssertEqual(error, .poisoned); failed.fulfill() } } }
            let reading = expectation(description: "read in flight"), readFailed = expectation(description: "read fails")
            host.readDelay = 0.2
            host.readOutput = { _ in reading.fulfill(); return (0, nil) }
            streams[1].read { result in
                if case let .failure(error) = result { XCTAssertEqual(error, .poisoned) } else { XCTFail("attributed duplicate read succeeded") }
                readFailed.fulfill()
            }
            wait(for: [reading], timeout: 2)
            MediaDecodeLimits.marker(firstBoard!, slot: firstSlot)?.state = 2
            host.disconnect()
            wait(for: [failed, readFailed], timeout: 2); wait(for: [noReopen], timeout: 0.3)
        }
    }

    func testResolutionChangesPreserveFramesAndTiming() throws {
        for prefetchVideo in [false, true] {
            let sizes = [(2, 2), (4, 6), (2, 2)]
            let surfaces = try sizes.map { try XCTUnwrap(IOSurface(properties: [.width: $0.0, .height: $0.1, .bytesPerElement: 4, .bytesPerRow: IOSurfaceAlignProperty(kIOSurfaceBytesPerRow, $0.0 * 4), .pixelFormat: kCVPixelFormatType_32BGRA])) }
            try withFileHostClient { url, host, client in
                var outputIndex = 0
                host.readOutput = { _ in
                    guard outputIndex < surfaces.count else { return (0, nil) }
                    let index = outputIndex; outputIndex += 1
                    XCTAssertTrue(MediaDecodeLimits.writeMetadata([Int64(index), 1, 30, 0, 0, Int64(index + 1), 0, 0, 0, 0], board: host.lastBoard!, slot: host.lastSlot))
                    return (1, surfaces[index])
                }
                let stream = try openStream(client, path: url.path, prefetchVideo: prefetchVideo)
                defer { stream.close() }
                for (index, size) in sizes.enumerated() {
                    guard case let .success(.video(frame)) = try readStream(stream) else { return XCTFail("resolution change rejected") }
                    XCTAssertEqual(CVPixelBufferGetWidth(frame.pixelBuffer), size.0); XCTAssertEqual(CVPixelBufferGetHeight(frame.pixelBuffer), size.1)
                    XCTAssertEqual(frame.pts, CMTime(value: Int64(index), timescale: 30)); XCTAssertEqual(frame.duration, CMTime(value: 1, timescale: 30))
                }
                if case .success(nil) = try readStream(stream) {} else { XCTFail("expected end of stream") }
            }
        }
    }

    func testRemoteOpenReadAndRecoveryWaitForDownloadedData() throws {
        try withHostClient { host, client in
            host.openDelay = 0.15; host.readDelay = 0.15; client.timeout = 0.04
            let stream = try openStream(client, input: StubMediaInput())
            defer { stream.close() }
            if case .success(nil) = try readStream(stream) {} else { XCTFail("data wait failed") }
        }
        try withHostClient { host, client in
            client.timeout = 0.04
            let stream = try openStream(client, input: StubMediaInput())
            defer { stream.close() }
            let ready = expectation(description: "recovered"), noRetry = expectation(description: "no retry")
            noRetry.isInverted = true
            var recovering = false
            stream.setStateHandler {
                switch $0 {
                case .recovering: recovering = true
                case .ready: if recovering { ready.fulfill() }
                case let .failed(error): XCTFail("data wait failed: \(error)")
                }
            }
            host.openDelay = 0.15
            host.didOpen = { if $0 > 2 { noRetry.fulfill() } }
            host.disconnect()
            wait(for: [ready], timeout: 2); wait(for: [noRetry], timeout: 0.15)
        }
    }

    func testOperationLifecycleRecoveryPoisonCloseAndBusy() {
        let recovering = MediaDecodeOperation()
        var failed = 0
        let first = recovering.begin { _ in failed += 1 }
        recovering.restart()
        let recovered = recovering.current
        XCTAssertNotEqual(first, recovered); XCTAssertFalse(recovering.isClosed)
        XCTAssertFalse(recovering.finish(first!)); XCTAssertTrue(recovering.finish(recovered!)); XCTAssertEqual(failed, 0)
        XCTAssertNotNil(recovering.begin { _ in failed += 1 }); recovering.close(.closed); XCTAssertEqual(failed, 1)

        let poisoned = MediaDecodeOperation()
        _ = poisoned.begin { XCTAssertEqual($0, .poisoned) }
        poisoned.close(.poisoned); poisoned.restart()
        XCTAssertNil(poisoned.current); XCTAssertNil(poisoned.begin { XCTAssertEqual($0, .poisoned) })

        let closing = MediaDecodeOperation()
        var closeCount = 0
        let cFirst = closing.begin { XCTAssertEqual($0, .closed); closeCount += 1 }
        closing.restart()
        let resumed = closing.current
        XCTAssertTrue(closing.close(.closed)); XCTAssertFalse(closing.finish(cFirst!)); XCTAssertFalse(closing.finish(resumed!))
        XCTAssertFalse(closing.close(.interrupted)); XCTAssertEqual(closeCount, 1)

        let rejecting = MediaDecodeOperation()
        var completed = 0
        let orig = rejecting.begin { if case .closed = $0 {} else { XCTFail() }; completed += 1 }
        XCTAssertNotNil(orig); XCTAssertTrue(rejecting.close(.closed)); XCTAssertEqual(completed, 1)
        XCTAssertNil(rejecting.begin { if case .closed = $0 {} else { XCTFail() }; completed += 1 })
        XCTAssertEqual(completed, 2); XCTAssertFalse(rejecting.finish(orig!)); XCTAssertFalse(rejecting.close(.closed)); XCTAssertEqual(completed, 2)

        let busy = MediaDecodeOperation()
        var rejected = 0, originalCompleted = 0
        let bOrig = busy.begin { _ in originalCompleted += 1 }
        XCTAssertNil(busy.begin { if case .busy = $0 {} else { XCTFail() }; rejected += 1 })
        XCTAssertEqual(rejected, 1); XCTAssertTrue(busy.finish(bOrig!)); XCTAssertFalse(busy.finish(bOrig!))
        busy.close(.closed); XCTAssertEqual(originalCompleted, 0)
    }

    func testInputValidationQueueOffMainRejectionAndDecoderRelease() throws {
        for (size, ok) in [(-1, false), (0, false), (1, true), (68_719_476_736, true), (68_719_476_737, false), (Int64.max, false)] {
            XCTAssertEqual(MediaDecodeInput.accepts(size: size), ok)
        }
        var closed: [Int64] = []
        XCTAssertNil(MediaDecodeOpenReply.validate(id: 17, wire: Data(), audio: false, close: { closed.append($0) }))
        XCTAssertNil(MediaDecodeOpenReply.validate(id: 0, wire: nil, audio: false, close: { closed.append($0) }))
        let audioWire = audioInfoWire(sampleRate: 48000)
        XCTAssertNil(MediaDecodeOpenReply.validate(id: 18, wire: audioWire, audio: false, close: { closed.append($0) }))
        XCTAssertNotNil(MediaDecodeOpenReply.validate(id: 19, wire: audioWire, audio: true, close: { closed.append($0) }))
        XCTAssertEqual(closed, [17, 18])

        let queue = DispatchQueue(label: "media.client.test-replies"), key = DispatchSpecificKey<Bool>()
        queue.setSpecific(key: key, value: true)
        let nilClient = MediaDecodeClient(makeConnection: { nil })
        let noConnectClient = MediaDecodeClient(makeConnection: { XCTFail("invalid input must not launch helper"); return nil })
        let eQueue = expectation(description: "q"), eSoftFile = expectation(description: "sf"), eSoftInput = expectation(description: "si"), ePrewarm = expectation(description: "p"), eMissing = expectation(description: "m"), eFifo = expectation(description: "f")
        nilClient.open(path: "/does-not-exist", audio: false, replyQueue: queue) { XCTAssertEqual(DispatchQueue.getSpecific(key: key), true); if case .success = $0 { XCTFail() }; eQueue.fulfill() }
        nilClient.open(path: "/does-not-exist", audio: false, hardware: false) { if case .success = $0 { XCTFail() }; eSoftFile.fulfill() }
        nilClient.open(input: StubMediaInput(), size: 1, identity: "fixture", audio: false, hardware: false) { if case .success = $0 { XCTFail() }; eSoftInput.fulfill() }
        nilClient.prewarm { XCTAssertFalse(Thread.isMainThread); XCTAssertFalse($0); ePrewarm.fulfill() }
        noConnectClient.open(path: "/does-not-exist", audio: false) { XCTAssertFalse(Thread.isMainThread); if case .success = $0 { XCTFail() }; eMissing.fulfill() }
        let fifo = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        XCTAssertEqual(mkfifo(fifo.path, 0o600), 0)
        defer { unlink(fifo.path) }
        noConnectClient.open(path: fifo.path, audio: true) { if case .success = $0 { XCTFail() }; eFifo.fulfill() }
        wait(for: [eQueue, eSoftFile, eSoftInput, ePrewarm, eMissing, eFifo], timeout: 2)
    }

    func testPiggybacksFrameReleasesOntoNextReadAndFlushesWhenIdle() throws {
        try withHostClient { host, client in
            let surface = try XCTUnwrap(IOSurface(properties: [.width: 4, .height: 4, .bytesPerElement: 4, .bytesPerRow: 16, .pixelFormat: kCVPixelFormatType_32BGRA]))
            let stateLock = NSLock()
            var standaloneReleases: [Int64] = [], nextFrame: Int64 = 1
            host.readOutput = { _ in
                stateLock.lock(); let id = nextFrame; nextFrame += 1; stateLock.unlock()
                if let board = host.lastBoard { _ = MediaDecodeLimits.writeMetadata([id * 1000, 1000, 30000, 0, 0, id, 0, 0, 0, 0, 0, 30000, 1, 1], board: board, slot: host.lastSlot) }
                return (1, surface)
            }
            let idleFlushed = expectation(description: "final frame flushed when idle")
            host.didRelease = { _, frame in
                stateLock.lock(); standaloneReleases.append(frame); stateLock.unlock()
                if frame == 20 { idleFlushed.fulfill() }
            }
            let stream = try openStream(client, input: StubMediaInput(), size: 1024, identity: "piggy", hardware: false)
            defer { stream.close() }
            for _ in 0 ..< 20 {
                autoreleasepool { if case let .success(.video(frame)) = try? readStream(stream) { _ = frame.pixelBuffer } }
            }
            stateLock.lock(); let beforeIdle = standaloneReleases; stateLock.unlock()
            XCTAssertTrue(beforeIdle.isEmpty)
            wait(for: [idleFlushed], timeout: 2)
        }
    }
}
