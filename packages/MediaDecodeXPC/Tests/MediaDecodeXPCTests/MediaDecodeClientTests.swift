import XCTest
import IOSurface
import CoreMedia
import CoreVideo
import MediaDecodeTransport
@testable import MediaDecodeXPC

final class MediaDecodeClientTests: XCTestCase {
    func testPlaybackRepliesKeepDisplayPriorityWithoutAService() throws {
        let info = try XCTUnwrap(MediaDecodeInfo(wire: MediaDecodeWire.encode([2, 2, 0, 0, 1, 1, 0, Int64(bitPattern: 1.0.bitPattern)])))
        let client = MediaDecodeClient(makeConnection: { nil })
        let stream = MediaDecodeStream(client: client, token: UUID(), info: info)
        let replied = expectation(description: "playback reply")
        stream.read { _ in
            XCTAssertEqual(qos_class_self(), QOS_CLASS_USER_INTERACTIVE)
            replied.fulfill()
        }
        wait(for: [replied], timeout: 1)
    }

    func testFirstVideoArrivesWithOpenAndSeekDiscardsIt() throws {
        guard MediaDecodeLimits.makeBoard() != nil else { throw XCTSkip("IOSurface unavailable") }
        let host = MediaDecodeTestHost()
        defer { host.disconnect(); host.listener.invalidate() }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try Data([1]).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        var pixel: CVPixelBuffer?
        XCTAssertEqual(CVPixelBufferCreate(nil, 2, 2, kCVPixelFormatType_32BGRA, [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &pixel), kCVReturnSuccess)
        let surface = try XCTUnwrap(CVPixelBufferGetIOSurface(try XCTUnwrap(pixel))?.takeUnretainedValue())
        host.openFrame = (surface, MediaDecodeWire.encode([0, 1, 30, 0, 0, 1, 0, 0, 0, 0, 0, 0, 0, 0]))
        host.shouldReplyToOpen = { _, board, slot in
            MediaDecodeLimits.writeMetadata([2, 2, 0, 0, 1, 1, 0, Int64(bitPattern: 1.0.bitPattern), 0, 0, 0, 0, 0, 0, 0, Int64(bitPattern: 30.0.bitPattern)], board: board, slot: slot)
        }
        var reads = 0
        host.readOutput = { _ in reads += 1; return (0, nil) }
        let client = MediaDecodeClient(makeConnection: { NSXPCConnection(listenerEndpoint: host.listener.endpoint) })
        for seekFirst in [false, true] {
            let done = expectation(description: "initial video")
            client.open(path: url.path, audio: false) { result in
                guard let stream = try? result.get() else { XCTFail("open failed"); done.fulfill(); return }
                XCTAssertEqual(stream.info.frameRate, 30)
                let read = {
                    stream.read { result in
                        if seekFirst {
                            if case .success(nil) = result {} else { XCTFail("seek replayed bootstrap video") }
                        } else {
                            guard case let .success(.video(frame)) = result else { XCTFail("initial video missing"); stream.close(); done.fulfill(); return }
                            XCTAssertEqual(frame.pts, .zero)
                            XCTAssertEqual(frame.duration, CMTime(value: 1, timescale: 30))
                            XCTAssertEqual(reads, 0)
                        }
                        stream.close()
                        done.fulfill()
                    }
                }
                if seekFirst { stream.seek(to: CMTime(value: 1, timescale: 2)) { accepted in XCTAssertTrue(accepted); read() } }
                else { read() }
            }
            wait(for: [done], timeout: 2)
        }
        XCTAssertEqual(reads, 1)
    }

    func testServiceColorMetadataOnTheSurfaceIsNeverRead() throws {
        guard MediaDecodeLimits.makeBoard() != nil else { throw XCTSkip("IOSurface unavailable") }
        let host = MediaDecodeTestHost()
        defer { host.disconnect(); host.listener.invalidate() }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try Data([1]).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        var pixel: CVPixelBuffer?
        XCTAssertEqual(CVPixelBufferCreate(nil, 2, 2, kCVPixelFormatType_32BGRA, [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &pixel), kCVReturnSuccess)
        let surface = try XCTUnwrap(CVPixelBufferGetIOSurface(try XCTUnwrap(pixel))?.takeUnretainedValue())
        let hostile = Data(repeating: 0x41, count: 4096) as CFData
        IOSurfaceSetValue(surface, kIOSurfaceICCProfile, hostile)
        IOSurfaceSetValue(surface, kIOSurfaceColorSpace, hostile)
        IOSurfaceSetValue(surface, "IOSurfaceTransferFunction" as CFString, kCVImageBufferTransferFunction_ITU_R_709_2)
        IOSurfaceSetValue(surface, "IOSurfaceYCbCrMatrix" as CFString, kCVImageBufferYCbCrMatrix_ITU_R_601_4)
        IOSurfaceSetValue(surface, "IOSurfaceColorPrimaries" as CFString, kCVImageBufferColorPrimaries_P3_D65)
        IOSurfaceSetValue(surface, "IOSurfaceGammaLevel" as CFString, 4.0 as CFNumber)
        host.openFrame = (surface, MediaDecodeWire.encode([0, 1, 30, 0, 0, 1, 2, 1, 1, 0, 1, 0, 0, 0]))
        host.shouldReplyToOpen = { _, board, slot in
            MediaDecodeLimits.writeMetadata([2, 2, 0, 0, 1, 1, 0, Int64(bitPattern: 1.0.bitPattern), 0, 0, 0, 0, 0, 0, 0, Int64(bitPattern: 30.0.bitPattern)], board: board, slot: slot)
        }
        host.readOutput = { _ in (0, nil) }
        let client = MediaDecodeClient(makeConnection: { NSXPCConnection(listenerEndpoint: host.listener.endpoint) })
        let done = expectation(description: "initial video")
        var delivered: CVPixelBuffer?
        client.open(path: url.path, audio: false) { result in
            guard let stream = try? result.get() else { XCTFail("open failed"); done.fulfill(); return }
            stream.read { result in
                if case let .success(.video(frame)) = result { delivered = frame.pixelBuffer }
                stream.close()
                done.fulfill()
            }
        }
        wait(for: [done], timeout: 2)
        let buffer = try XCTUnwrap(delivered)
        XCTAssertNil(IOSurfaceCopyValue(surface, kIOSurfaceICCProfile))
        XCTAssertNil(IOSurfaceCopyValue(surface, "IOSurfaceGammaLevel" as CFString))
        XCTAssertFalse((IOSurfaceCopyValue(surface, kIOSurfaceColorSpace) as? Data) == (hostile as Data))
        XCTAssertEqual(IOSurfaceCopyValue(surface, "IOSurfaceYCbCrMatrix" as CFString) as? String, kCVImageBufferYCbCrMatrix_ITU_R_709_2 as String)
        XCTAssertEqual(IOSurfaceCopyValue(surface, "IOSurfaceColorPrimaries" as CFString) as? String, kCVImageBufferColorPrimaries_ITU_R_709_2 as String)
        let attachments = try XCTUnwrap(CVBufferGetAttachments(buffer, .shouldPropagate) as? [String: Any])
        XCTAssertNil(attachments[kCVImageBufferICCProfileKey as String])
        XCTAssertNil(attachments[kCVImageBufferGammaLevelKey as String])
        XCTAssertEqual(attachments[kCVImageBufferTransferFunctionKey as String] as? String, kCVImageBufferTransferFunction_sRGB as String)
        XCTAssertEqual(attachments[kCVImageBufferYCbCrMatrixKey as String] as? String, kCVImageBufferYCbCrMatrix_ITU_R_709_2 as String)
        XCTAssertEqual(attachments[kCVImageBufferColorPrimariesKey as String] as? String, kCVImageBufferColorPrimaries_ITU_R_709_2 as String)
        XCTAssertEqual(attachments[kCVImageBufferChromaLocationTopFieldKey as String] as? String, kCVImageBufferChromaLocation_Left as String)
        let space = attachments[kCVImageBufferCGColorSpaceKey as String] as! CGColorSpace
        XCTAssertEqual(MediaDecodeImages.videoColorSpaceIndex(space)?.transfer, 1)
        if #available(macOS 10.15, *) {
            XCTAssertEqual(attachments[kCVImageBufferAlphaChannelModeKey as String] as? String, kCVImageBufferAlphaChannelMode_StraightAlpha as String)
        }
    }

    func testVideoBootstrapRejectsTruncatedAndNonVideoMetadata() {
        let values: [Int64] = [0, 1, 30, 0, 0, 1, 1, 1, 1, 0, 0, 0, 0, 0]
        XCTAssertEqual(MediaDecodeOpenReply.video(MediaDecodeWire.encode(values)), values)
        for index in [2, 3, 4, 5, 6, 7, 8, 9, 10, 13] {
            var invalid = values
            invalid[index] = Int64.max
            XCTAssertNil(MediaDecodeOpenReply.video(MediaDecodeWire.encode(invalid)))
        }
        XCTAssertNil(MediaDecodeOpenReply.video(Data()))
        XCTAssertNil(MediaDecodeOpenReply.video(MediaDecodeWire.encode(values + [1])))
    }

    func testFirstAudioPacketArrivesWithOpenAndSeekDiscardsIt() throws {
        guard MediaDecodeLimits.makeBoard() != nil else { throw XCTSkip("IOSurface unavailable") }
        let host = MediaDecodeTestHost()
        defer { host.disconnect(); host.listener.invalidate() }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try Data([1]).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        let packet = MediaDecodeAudioRecord(data: Data(repeating: 7, count: 40), pts: .zero, sampleCount: 10)
        let bytes = try XCTUnwrap(MediaDecodeAudioBatch.encode([packet], channels: 2))
        host.didOpenRing = { ring in
            guard let ring else { XCTFail("missing ring"); return }
            XCTAssertEqual(bytes.withUnsafeBytes { MDRingWrite(ring.baseAddress, ring.allocationSize, MediaDecodeLimits.audioCapacity, $0.baseAddress, bytes.count) }, bytes.count)
        }
        host.shouldReplyToOpen = { _, board, slot in
            MediaDecodeLimits.writeMetadata([0, 0, 44100, 2, 1, 1, 0, Int64(bitPattern: 1.0.bitPattern), 0, 0, 0, 0, 0, 0, 0, Int64(bytes.count)], board: board, slot: slot)
        }
        var reads = 0
        host.readOutput = { _ in reads += 1; return (0, nil) }
        let client = MediaDecodeClient(makeConnection: { NSXPCConnection(listenerEndpoint: host.listener.endpoint) })
        for seekFirst in [false, true] {
            let done = expectation(description: "initial audio")
            client.open(path: url.path, audio: true) { result in
                guard let stream = try? result.get() else { XCTFail("open failed"); done.fulfill(); return }
                let read = {
                    stream.read { result in
                        if seekFirst {
                            if case .success(nil) = result {} else { XCTFail("seek replayed bootstrap packet") }
                        } else {
                            guard case let .success(.audio(frame)) = result else { XCTFail("initial PCM missing"); stream.close(); done.fulfill(); return }
                            XCTAssertEqual(frame.data, packet.data)
                            XCTAssertEqual(frame.pts, packet.pts)
                            XCTAssertEqual(reads, 0)
                        }
                        stream.close()
                        done.fulfill()
                    }
                }
                if seekFirst { stream.seek(to: CMTime(value: 1, timescale: 2)) { accepted in XCTAssertTrue(accepted); read() } }
                else { read() }
            }
            wait(for: [done], timeout: 2)
        }
        XCTAssertEqual(reads, 1)
    }

    func testMissingTrackReplyIsDistinctFromMalformedMedia() throws {
        guard MediaDecodeLimits.makeBoard() != nil else { throw XCTSkip("IOSurface unavailable") }
        let host = MediaDecodeTestHost()
        defer { host.disconnect(); host.listener.invalidate() }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try Data([1]).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        let client = MediaDecodeClient(makeConnection: { NSXPCConnection(listenerEndpoint: host.listener.endpoint) })
        for (id, expected) in [(MediaDecodeLimits.missingTrack, MediaDecodeError.missingTrack), (0, .rejected)] {
            host.openResult = id
            let done = expectation(description: "typed open failure")
            client.open(path: url.path, audio: false) { result in
                if case let .failure(error) = result { XCTAssertEqual(error, expected) }
                else { XCTFail("Missing track must not create a decoder") }
                done.fulfill()
            }
            wait(for: [done], timeout: 2)
        }
    }

    func testAudioRingIsReusedOnlyAfterRemoteCloseAcknowledgement() throws {
        guard MediaDecodeLimits.makeBoard() != nil else { throw XCTSkip("IOSurface unavailable") }
        let host = MediaDecodeTestHost()
        defer { host.disconnect(); host.listener.invalidate() }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try Data([1]).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        var rings: [IOSurface] = []
        var closeReplies: [() -> Void] = []
        host.didOpenRing = { ring in if let ring { rings.append(ring) } }
        host.shouldReplyToOpen = { _, board, slot in
            MediaDecodeLimits.writeMetadata([0, 0, 44100, 2, 1, 1, 0, Int64(bitPattern: 1.0.bitPattern)], board: board, slot: slot)
        }
        host.closeReply = { closeReplies.append($0) }
        let client = MediaDecodeClient(makeConnection: { NSXPCConnection(listenerEndpoint: host.listener.endpoint) })
        func openStream() throws -> MediaDecodeStream {
            let opened = expectation(description: "opened")
            var value: MediaDecodeStream?
            client.open(path: url.path, audio: true) { result in value = try? result.get(); opened.fulfill() }
            wait(for: [opened], timeout: 2)
            return try XCTUnwrap(value)
        }
        var first: MediaDecodeStream? = try openStream()
        first?.close()
        first?.close()
        first = nil
        let second = try openStream()
        XCTAssertEqual(rings.count, 2)
        XCTAssertNotEqual(IOSurfaceGetID(rings[0]), IOSurfaceGetID(rings[1]))
        let closed = expectation(description: "close delivered")
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.02) { closed.fulfill() }
        wait(for: [closed], timeout: 2)
        XCTAssertEqual(closeReplies.count, 1)
        var state = IOSurfacePurgeabilityState()
        XCTAssertEqual(rings[0].setPurgeable(.purgeableKeepCurrent, oldState: &state), KERN_SUCCESS)
        XCTAssertEqual(state, [])
        closeReplies.removeFirst()()
        let drained = expectation(description: "close consumed")
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.02) { drained.fulfill() }
        wait(for: [drained], timeout: 2)
        let deadline = Date(timeIntervalSinceNow: 2)
        while state.isEmpty && Date() < deadline {
            XCTAssertEqual(rings[0].setPurgeable(.purgeableKeepCurrent, oldState: &state), KERN_SUCCESS)
            if state.isEmpty { RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.01)) }
        }
        XCTAssertEqual(rings[0].setPurgeable(.purgeableEmpty, oldState: &state), KERN_SUCCESS)
        XCTAssertTrue(state == .purgeableVolatile || state == .purgeableEmpty)
        let third = try openStream()
        XCTAssertEqual(rings.count, 3)
        XCTAssertEqual(rings[2].setPurgeable(.purgeableKeepCurrent, oldState: &state), KERN_SUCCESS)
        XCTAssertEqual(state, [])
        XCTAssertEqual(IOSurfaceGetID(rings[0]), IOSurfaceGetID(rings[2]))
        second.close(); third.close()
    }

    func testNativeFaultDuringDuplicateClosePoisonsOnlyTheClosingPayload() throws {
        guard MediaDecodeLimits.makeBoard() != nil else { throw XCTSkip("IOSurface unavailable") }
        let host = MediaDecodeTestHost()
        defer { host.disconnect(); host.listener.invalidate() }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let culprit = directory.appendingPathComponent("culprit.webm")
        let healthy = directory.appendingPathComponent("healthy.webm")
        try Data([1]).write(to: culprit)
        try Data([2]).write(to: healthy)
        var board: IOSurface?
        var slots: [Int32] = []
        host.shouldReplyToOpen = { _, value, slot in
            board = value
            slots.append(slot)
            return true
        }
        let closeArrived = expectation(description: "first close pending teardown")
        var closeRequests = 0
        host.closeReply = { reply in
            closeRequests += 1
            if closeRequests == 1 { closeArrived.fulfill() } else { reply() }
        }
        let disconnected = expectation(description: "fault attributed while closing")
        var observedDisconnect = false
        let client = MediaDecodeClient(onDisconnect: { _, _ in
            if !observedDisconnect { observedDisconnect = true; disconnected.fulfill() }
        }, makeConnection: { NSXPCConnection(listenerEndpoint: host.listener.endpoint) })
        func open(_ url: URL) throws -> MediaDecodeStream {
            let done = expectation(description: "opened")
            var stream: MediaDecodeStream?
            client.open(path: url.path, audio: false) { result in stream = try? result.get(); done.fulfill() }
            wait(for: [done], timeout: 2)
            return try XCTUnwrap(stream)
        }
        var first: MediaDecodeStream? = try open(culprit)
        first?.close()
        first?.close()
        first = nil
        wait(for: [closeArrived], timeout: 2)
        let second = try open(healthy)
        XCTAssertEqual(closeRequests, 1)
        XCTAssertEqual(slots.count, 2)
        XCTAssertNotEqual(slots[0], slots[1])
        MDAtomicStore32(MediaDecodeLimits.marker(try XCTUnwrap(board), slot: slots[0]), 2)
        host.disconnect()
        wait(for: [disconnected], timeout: 2)
        let poisoned = expectation(description: "closing payload remains terminal")
        client.open(path: culprit.path, audio: false) { result in
            if case .failure(.poisoned) = result {} else { XCTFail("Lost closing payload attribution") }
            poisoned.fulfill()
        }
        wait(for: [poisoned], timeout: 2)
        let replacement = try open(healthy)
        second.close()
        replacement.close()
    }

    func testDisconnectLogCarriesBoardMarkersAndPoisonCount() throws {
        guard MediaDecodeLimits.makeBoard() != nil else { throw XCTSkip("IOSurface unavailable") }
        let host = MediaDecodeTestHost()
        defer { host.disconnect(); host.listener.invalidate() }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let culprit = directory.appendingPathComponent("culprit.webm")
        try Data([1]).write(to: culprit)
        var board: IOSurface?
        var slot: Int32 = -1
        host.shouldReplyToOpen = { _, value, opened in
            board = value
            slot = opened
            return true
        }
        let lock = NSLock()
        var messages: [String] = []
        let logged = expectation(description: "poison logged")
        MediaDecodeClient.log = { text in
            lock.lock()
            messages.append(text)
            let done = text.contains("poisoned=1")
            lock.unlock()
            if done { logged.fulfill() }
        }
        defer { MediaDecodeClient.log = nil }
        let client = MediaDecodeClient(makeConnection: { NSXPCConnection(listenerEndpoint: host.listener.endpoint) })
        let opened = expectation(description: "opened")
        var stream: MediaDecodeStream?
        client.open(path: culprit.path, audio: false) { stream = try? $0.get(); opened.fulfill() }
        wait(for: [opened], timeout: 2)
        XCTAssertNotNil(stream)
        MDAtomicStore32(MediaDecodeLimits.marker(try XCTUnwrap(board), slot: slot), 2)
        host.disconnect()
        wait(for: [logged], timeout: 2)
        lock.lock()
        let all = messages
        lock.unlock()
        XCTAssertTrue(all.contains { $0.contains("MediaDecodeService disconnected error=interrupted") && $0.contains("phase=ready") && $0.contains("markers=[\(slot):2]") }, "\(all)")
        stream?.close()
        withExtendedLifetime(client) {}
    }

    func testRepeatedRecoveryWithoutDecodedProgressIsBounded() {
        var budget = MediaDecodeRecoveryBudget()
        XCTAssertTrue(budget.interrupted(at: 10))
        XCTAssertTrue(budget.interrupted(at: 11))
        XCTAssertTrue(budget.interrupted(at: 12))
        XCTAssertFalse(budget.interrupted(at: 13))
    }

    func testRecoveryDeadlineSurvivesReopenAndSeek() {
        var budget = MediaDecodeRecoveryBudget()
        XCTAssertTrue(budget.interrupted(at: 10))
        XCTAssertFalse(budget.expired(at: 24.9))
        XCTAssertTrue(budget.expired(at: 25))
        XCTAssertFalse(budget.interrupted(at: 26))
    }

    func testReplayedFramesDoNotRenewRecoveryBudget() {
        var budget = MediaDecodeRecoveryBudget()
        for attempt in 0 ..< 3 {
            XCTAssertTrue(budget.interrupted(at: Double(attempt)))
            budget.progressed(from: .zero, to: .zero)
            budget.progressed(from: .zero, to: .invalid)
        }
        XCTAssertFalse(budget.interrupted(at: 4))
    }

    func testDecodedProgressRenewsRecoveryBudget() {
        var budget = MediaDecodeRecoveryBudget()
        for _ in 0 ..< 20 {
            XCTAssertTrue(budget.interrupted(at: 10))
            budget.progressed(from: .zero, to: CMTime(value: 1, timescale: 30))
        }
        XCTAssertFalse(budget.expired(at: 100))
        XCTAssertTrue(budget.interrupted(at: 100))
        XCTAssertTrue(budget.expired(at: 115))
    }

    func testUnattributedFailureAfterEverySuccessfulReopenStopsRestarting() throws {
        try checkRepeatedFailure(markerValue: 1, expectedError: .unavailable, expectedOpens: 4)
    }

    func testPlaybackWatchdogQuarantinesWithoutReopening() throws {
        try checkRepeatedFailure(markerValue: 3, expectedError: .poisoned, expectedOpens: 1)
    }

    private func checkRepeatedFailure(markerValue: UInt32, expectedError: MediaDecodeError, expectedOpens: Int) throws {
        guard MediaDecodeLimits.makeBoard() != nil else { throw XCTSkip("IOSurface allocation is unavailable") }
        let host = MediaDecodeTestHost()
        defer { host.disconnect(); host.listener.invalidate() }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try Data([1]).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        var opens = 0
        var currentBoard: IOSurface?
        var marker: UnsafeMutableRawPointer?
        host.shouldReplyToOpen = { count, board, slot in
            opens = count
            currentBoard = board
            marker = MediaDecodeLimits.marker(board, slot: slot)
            return true
        }
        host.shouldReplyToRead = { _ in
            XCTAssertNotNil(currentBoard)
            MDAtomicStore32(marker, markerValue)
            host.disconnect()
            return false
        }
        let journal = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: journal) }
        let client = MediaDecodeClient(poisonFile: journal, makeConnection: { NSXPCConnection(listenerEndpoint: host.listener.endpoint) })
        let opened = expectation(description: "opened")
        var stream: MediaDecodeStream?
        client.open(path: url.path, audio: false) { result in
            if case let .success(value) = result { stream = value } else { XCTFail("open failed") }
            opened.fulfill()
        }
        wait(for: [opened], timeout: 2)
        let failed = expectation(description: "bounded failure")
        stream?.read { result in
            if case let .failure(error) = result { XCTAssertEqual(error, expectedError) } else { XCTFail("Expected terminal item failure") }
            failed.fulfill()
        }
        wait(for: [failed], timeout: 3)
        XCTAssertEqual(opens, expectedOpens)
        if expectedError == .poisoned {
            for owner in [client, MediaDecodeClient(poisonFile: journal, makeConnection: { NSXPCConnection(listenerEndpoint: host.listener.endpoint) })] {
                let refused = expectation(description: "watchdog remains quarantined")
                owner.open(path: url.path, audio: false) { result in
                    if case .failure(.poisoned) = result {} else { XCTFail("Watchdog payload reopened") }
                    refused.fulfill()
                }
                wait(for: [refused], timeout: 2)
            }
            XCTAssertEqual(opens, 1)
        }
        stream?.close()
    }

    func testThumbnailWatchdogIsTerminalAcrossResourcesGrowthAndRestart() throws {
        guard MediaDecodeLimits.makeBoard() != nil else { throw XCTSkip("IOSurface allocation is unavailable") }
        let host = MediaDecodeTestHost()
        defer { host.disconnect(); host.listener.invalidate() }
        let journal = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: journal) }
        let identity = UUID().uuidString
        var calls = 0
        host.firstFrameReply = { board, slot, reply in
            calls += 1
            if calls == 1 {
                MDAtomicStore32(MediaDecodeLimits.marker(board, slot: slot), 3)
                host.disconnect()
            } else { reply(-1, nil) }
        }
        func client() -> MediaDecodeClient {
            MediaDecodeClient(poisonFile: journal, makeConnection: { NSXPCConnection(listenerEndpoint: host.listener.endpoint) })
        }
        let first = client()
        let requests = [(identity, "original"), (identity, "redownload"), (identity + "-growth", "original"), (identity, "restart"), (identity + "-more", "redownload"), (UUID().uuidString, "healthy")]
        for (index, request) in requests.enumerated() {
            let owner = index == 3 ? client() : first
            let size = Int64(index + 1)
            let expected: MediaDecodeError = index == 5 ? .rejected : .poisoned
            let done = expectation(description: "terminal thumbnail callback")
            owner.firstFrame(input: MediaDecodeTestInput(), size: size, identity: request.0, resourceIdentity: request.1, maximumSize: CGSize(width: 800, height: 800)) { result in
                XCTAssertFalse(Thread.isMainThread)
                if case let .failure(error) = result { XCTAssertEqual(error, expected) } else { XCTFail("Unexpected pixels") }
                done.fulfill()
            }
            wait(for: [done], timeout: 3)
        }
        XCTAssertEqual(calls, 2)
    }

    func testExplicitAssetDurationsRetainTheirTimebaseAndRejectMalformedValues() {
        var values: [Int64] = [1, 2, 30, 0, 0, 1, 0, 0, 0, 0, 0, 60, 1, 1]
        XCTAssertEqual(MediaDecodeFrameTiming.duration(values, asset: true), CMTime(value: 2, timescale: 60))
        values[1] = 0; values[11] = 0; values[12] = 0
        XCTAssertEqual(MediaDecodeFrameTiming.duration(values, asset: true), .invalid)
        XCTAssertNil(MediaDecodeFrameTiming.duration(values, asset: false))
        values[11] = Int64.max; values[12] = 1
        XCTAssertNil(MediaDecodeFrameTiming.duration(values, asset: true))
        values[11] = 30; values[12] = 4
        XCTAssertNil(MediaDecodeFrameTiming.duration(values, asset: true))
    }

    func testExtremeDurationReplyNeverPublishesAStream() throws {
        guard MediaDecodeLimits.makeBoard() != nil else { throw XCTSkip("IOSurface allocation is unavailable") }
        let host = MediaDecodeTestHost()
        defer { host.disconnect(); host.listener.invalidate() }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try Data([1]).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        host.shouldReplyToOpen = { _, board, slot in
            MediaDecodeLimits.writeMetadata([2, 2, 0, 0, Int64.max, 1, 0, Int64(bitPattern: Double(1).bitPattern)], board: board, slot: slot)
        }
        let done = expectation(description: "extreme reply rejected")
        let client = MediaDecodeClient(makeConnection: { NSXPCConnection(listenerEndpoint: host.listener.endpoint) })
        client.open(path: url.path, audio: false) { result in
            if case .success = result { XCTFail("Unrepresentable duration reached the player") }
            done.fulfill()
        }
        wait(for: [done], timeout: 2)
    }

    func testLargeInputContactsServiceWithoutReadingWholeFile() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let descriptor = Darwin.open(url.path, O_RDWR | O_CREAT | O_EXCL, 0o600)
        XCTAssertGreaterThanOrEqual(descriptor, 0)
        defer { Darwin.close(descriptor); unlink(url.path) }
        XCTAssertEqual(ftruncate(descriptor, 1_073_741_824), 0)
        let contacted = expectation(description: "bounded startup")
        let client = MediaDecodeClient(makeConnection: { contacted.fulfill(); return nil })
        client.open(path: url.path, audio: false) { _ in }
        wait(for: [contacted], timeout: 0.3)
    }

    func testSlowReadGetsItsOwnDeadlineAfterAFastOpen() throws {
        let host = MediaDecodeTestHost()
        defer { host.disconnect(); host.listener.invalidate() }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try Data([1]).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        let timedOut = expectation(description: "unanswered read timed out")
        let client = MediaDecodeClient(onDisconnect: { _, _ in
            timedOut.fulfill()
        }, makeConnection: { NSXPCConnection(listenerEndpoint: host.listener.endpoint) })
        client.timeout = 0.4
        let opened = expectation(description: "opened")
        var stream: MediaDecodeStream?
        client.open(path: url.path, audio: false) { result in
            stream = try? result.get()
            opened.fulfill()
        }
        wait(for: [opened], timeout: 2)
        let value = try XCTUnwrap(stream)
        defer { value.close() }
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.25))
        host.readDelay = 0.25
        let finished = expectation(description: "read crossed old deadline")
        value.read { result in
            if case .failure = result { XCTFail("Read timed out before its own deadline") }
            finished.fulfill()
        }
        wait(for: [finished], timeout: 2)
        host.shouldReplyToRead = { _ in false }
        let started = ProcessInfo.processInfo.systemUptime
        value.read { _ in }
        wait(for: [timedOut], timeout: 2)
        XCTAssertGreaterThanOrEqual(ProcessInfo.processInfo.systemUptime - started, 0.39)
    }

    func testHealthyIdleStreamReopensAfterHelperInterruption() throws {
        guard MediaDecodeLimits.makeBoard() != nil else { throw XCTSkip("IOSurface allocation is unavailable") }
        let host = MediaDecodeTestHost()
        defer { host.disconnect(); host.listener.invalidate() }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try Data([1]).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        func openInputDescriptors() throws -> Int {
            var input = stat()
            XCTAssertEqual(stat(url.path, &input), 0)
            return try FileManager.default.contentsOfDirectory(atPath: "/dev/fd").compactMap(Int32.init).filter { descriptor in
                var candidate = stat()
                return fstat(descriptor, &candidate) == 0 && candidate.st_dev == input.st_dev && candidate.st_ino == input.st_ino
            }.count
        }
        let baseline = try openInputDescriptors()
        let opened = expectation(description: "opened")
        let recovered = expectation(description: "reopened")
        let recoveryStarted = expectation(description: "idle recovery notification")
        let recoveryReady = expectation(description: "idle ready notification")
        let resumedPosition = expectation(description: "restored seek position")
        host.shouldReplyToOpen = { _, board, slot in
            MediaDecodeLimits.writeMetadata([2, 2, 0, 0, 1, 1, 0, Int64(bitPattern: 1.0.bitPattern), 0, 0, 0, 0, 0, 0, 0, Int64(bitPattern: 29.97.bitPattern)], board: board, slot: slot)
        }
        host.didSeek = { count, time in
            if count == 2 {
                XCTAssertEqual(time, CMTime(value: 15015, timescale: 30000))
                resumedPosition.fulfill()
            }
        }
        host.didOpen = { count in
            XCTAssertFalse(host.lastHardwarePreference)
            XCTAssertTrue(host.lastIgnoreEditList)
            if count == 2 { recovered.fulfill() }
        }
        let client = MediaDecodeClient(makeConnection: { NSXPCConnection(listenerEndpoint: host.listener.endpoint) })
        var stream: MediaDecodeStream?
        client.open(path: url.path, audio: false, hardware: false, ignoreEditList: true) { result in
            if case let .success(value) = result { stream = value } else { XCTFail("open failed") }
            opened.fulfill()
        }
        wait(for: [opened], timeout: 2)
        XCTAssertEqual(stream?.info.frameRate, 29.97)
        var readyNotifications = 0
        stream?.setStateHandler { state in
            switch state {
            case .ready:
                readyNotifications += 1
                if readyNotifications == 2 { recoveryReady.fulfill() }
            case .recovering: recoveryStarted.fulfill()
            case let .failed(error): XCTFail("healthy stream failed: \(error)")
            }
        }
        let positioned = expectation(description: "initial seek")
        stream?.seek(to: CMTime(value: 15015, timescale: 30000)) { accepted in
            XCTAssertTrue(accepted)
            positioned.fulfill()
        }
        wait(for: [positioned], timeout: 2)
        host.disconnect()
        wait(for: [recovered, recoveryStarted, recoveryReady, resumedPosition], timeout: 2)
        let read = expectation(description: "read after recovery")
        stream?.read { result in
            if case .failure = result { XCTFail("healthy stream must survive interruption") }
            read.fulfill()
        }
        wait(for: [read], timeout: 2)
        let recoveredDescriptors = try openInputDescriptors()
        stream?.close()
        stream = nil
        if ProcessInfo.processInfo.environment["MEDIA_RECOVERY_BENCH"] != nil {
            RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.25))
            let closed = try openInputDescriptors()
            RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.25))
            let idle = try openInputDescriptors()
            print("MEDIA_RECOVERY_FILES baseline=\(baseline) open=\(recoveredDescriptors) closed=\(closed) idle=\(idle)")
        }
        XCTAssertGreaterThan(recoveredDescriptors, baseline)
        let deadline = Date(timeIntervalSinceNow: 2)
        while try openInputDescriptors() > baseline && Date() < deadline {
            RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.01))
        }
        XCTAssertEqual(try openInputDescriptors(), baseline)
    }

    func testPrewarmedStandbyRecoversHealthyStreamsBeforeColdRelaunchCompletes() throws {
        guard MediaDecodeLimits.makeBoard() != nil else { throw XCTSkip("IOSurface allocation is unavailable") }
        let primary = MediaDecodeTestHost()
        let standby = MediaDecodeTestHost()
        defer {
            primary.disconnect(); primary.listener.invalidate()
            standby.disconnect(); standby.listener.invalidate()
        }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let healthy = directory.appendingPathComponent("healthy.webm")
        let culprit = directory.appendingPathComponent("culprit.webm")
        try Data([1]).write(to: healthy)
        try Data([2]).write(to: culprit)
        var previousBoard: IOSurface?
        var culpritSlot: Int32 = -1
        primary.shouldReplyToOpen = { _, board, slot in
            previousBoard = board
            culpritSlot = slot
            return true
        }
        let client = MediaDecodeClient(makeRecoveryConnection: {
            NSXPCConnection(listenerEndpoint: standby.listener.endpoint)
        }, makeConnection: {
            NSXPCConnection(listenerEndpoint: primary.listener.endpoint)
        })
        let warmed = expectation(description: "both services prewarmed")
        client.prewarm { accepted in XCTAssertTrue(accepted); XCTAssertFalse(Thread.isMainThread); warmed.fulfill() }
        wait(for: [warmed], timeout: 2)
        func open(_ path: String) throws -> MediaDecodeStream {
            let opened = expectation(description: "opened")
            var stream: MediaDecodeStream?
            client.open(path: path, audio: false) { result in stream = try? result.get(); opened.fulfill() }
            wait(for: [opened], timeout: 2)
            return try XCTUnwrap(stream)
        }
        let streams = try [open(healthy.path), open(healthy.path)]
        let bad = try open(culprit.path)
        defer { streams.forEach { $0.close() }; bad.close() }
        let recovering = expectation(description: "healthy streams recovered on standby")
        recovering.expectedFulfillmentCount = 2
        let registered = expectation(description: "healthy handlers installed")
        registered.expectedFulfillmentCount = 2
        for stream in streams {
            var interrupted = false
            stream.setStateHandler { state in
                switch state {
                case .recovering: interrupted = true
                case .ready: if interrupted { recovering.fulfill() } else { registered.fulfill() }
                case let .failed(error): XCTFail("Healthy stream failed: \(error)")
                }
            }
        }
        let positioned = expectation(description: "resume positions recorded")
        positioned.expectedFulfillmentCount = 2
        for stream in streams { stream.seek(to: CMTime(value: 1, timescale: 2)) { accepted in XCTAssertTrue(accepted); positioned.fulfill() } }
        wait(for: [registered, positioned], timeout: 2)
        let sought = expectation(description: "standby restores exact position")
        sought.expectedFulfillmentCount = 2
        standby.didSeek = { _, time in XCTAssertEqual(time, CMTime(value: 1, timescale: 2)); sought.fulfill() }
        standby.shouldReplyToOpen = { _, board, _ in
            XCTAssertNotEqual(IOSurfaceGetID(board), IOSurfaceGetID(previousBoard!))
            return true
        }
        primary.pingReply = { _ in }
        MDAtomicStore32(MediaDecodeLimits.marker(try XCTUnwrap(previousBoard), slot: culpritSlot), 2)
        primary.disconnect()
        wait(for: [recovering, sought], timeout: 0.25)
        let terminal = expectation(description: "culprit stays poisoned")
        client.open(path: culprit.path, audio: false) { result in
            if case .failure(.poisoned) = result {} else { XCTFail("Warm handoff lost culprit attribution") }
            terminal.fulfill()
        }
        wait(for: [terminal], timeout: 2)
    }

    func testAttributedCrashWhileReopeningRemainsTerminal() throws {
        try assertAttributedRecoveryCrashRemainsTerminal(duringSeek: false)
    }

    func testAttributedCrashWhileRestoringSeekRemainsTerminal() throws {
        try assertAttributedRecoveryCrashRemainsTerminal(duringSeek: true)
    }

    func testBufferedVideoFaultDuringRecoveryRemainsTerminal() throws {
        try assertAttributedRecoveryCrashRemainsTerminal(duringSeek: false, prefetchVideo: true)
    }

    func testBufferedVideoFaultDuringSeekRemainsTerminal() throws {
        try assertAttributedRecoveryCrashRemainsTerminal(duringSeek: true, prefetchVideo: true)
    }

    private func assertAttributedRecoveryCrashRemainsTerminal(duringSeek: Bool, prefetchVideo: Bool = false) throws {
        guard MediaDecodeLimits.makeBoard() != nil else { throw XCTSkip("IOSurface allocation is unavailable") }
        let host = MediaDecodeTestHost()
        defer { host.disconnect(); host.listener.invalidate() }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try Data([1]).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        let opened = expectation(description: "opened")
        let poisoned = expectation(description: "poisoned during recovery")
        let noRetry = expectation(description: "poison is never reopened")
        noRetry.isInverted = true
        var recoveryBoard: IOSurface?
        var recoverySlot: Int32 = 0
        host.shouldReplyToOpen = { count, board, slot in
            if count >= 3 { noRetry.fulfill() }
            if count == 2 {
                recoveryBoard = board
                recoverySlot = slot
                if !duringSeek {
                    MDAtomicStore32(MediaDecodeLimits.marker(board, slot: slot), 2)
                    host.disconnect()
                    return false
                }
            }
            return true
        }
        host.shouldReplyToSeek = { count in
            if count == 2 {
                MDAtomicStore32(MediaDecodeLimits.marker(recoveryBoard!, slot: recoverySlot), 2)
                host.disconnect()
                return false
            }
            return true
        }
        let client = MediaDecodeClient(makeConnection: { NSXPCConnection(listenerEndpoint: host.listener.endpoint) })
        var stream: MediaDecodeStream?
        client.open(path: url.path, audio: false, prefetchVideo: prefetchVideo) { result in
            if case let .success(value) = result { stream = value } else { XCTFail("open failed") }
            opened.fulfill()
        }
        wait(for: [opened], timeout: 2)
        var failures = 0
        stream?.setStateHandler { state in
            if case let .failed(error) = state {
                XCTAssertEqual(error, .poisoned)
                failures += 1
                if failures == 1 { poisoned.fulfill() }
            }
        }
        if duringSeek {
            let positioned = expectation(description: "initial seek")
            stream?.seek(to: CMTime(value: 1, timescale: 2)) { accepted in
                XCTAssertTrue(accepted)
                positioned.fulfill()
            }
            wait(for: [positioned], timeout: 2)
        }
        host.disconnect()
        wait(for: [poisoned], timeout: 2)
        wait(for: [noRetry], timeout: 0.3)
        XCTAssertEqual(failures, 1)
        let read = expectation(description: "terminal read")
        stream?.read { result in
            if case let .failure(error) = result { XCTAssertEqual(error, .poisoned) } else { XCTFail("poison read succeeded") }
            read.fulfill()
        }
        wait(for: [read], timeout: 2)
        stream?.close()
    }

    func testCancelledReopenRetainsNativeFaultAttribution() throws {
        try assertCancelledRecoveryRetainsNativeFaultAttribution(duringSeek: false)
    }

    func testCancelledResumeSeekRetainsNativeFaultAttribution() throws {
        try assertCancelledRecoveryRetainsNativeFaultAttribution(duringSeek: true)
    }

    private func assertCancelledRecoveryRetainsNativeFaultAttribution(duringSeek: Bool) throws {
        guard MediaDecodeLimits.makeBoard() != nil else { throw XCTSkip("IOSurface unavailable") }
        let host = MediaDecodeTestHost()
        defer { host.disconnect(); host.listener.invalidate() }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let culprit = directory.appendingPathComponent("culprit.webm")
        let healthy = directory.appendingPathComponent("healthy.webm")
        try Data([1]).write(to: culprit)
        try Data([2]).write(to: healthy)
        let recovering = expectation(description: "native recovery pending")
        let faulted = expectation(description: "cancelled recovery fault observed")
        var recoveryBoard: IOSurface?
        var recoverySlot: Int32 = 0
        var otherSlot: Int32 = 0
        host.shouldReplyToOpen = { count, board, slot in
            if count == 2 {
                recoveryBoard = board
                recoverySlot = slot
                if !duringSeek { recovering.fulfill(); return false }
            } else if count == 3 { otherSlot = slot }
            return true
        }
        host.shouldReplyToSeek = { count in
            if count == 2 { recovering.fulfill(); return false }
            return true
        }
        host.closeReply = { _ in }
        var disconnectCount = 0
        let client = MediaDecodeClient(onDisconnect: { _, markers in
            disconnectCount += 1
            if disconnectCount == 2 {
                XCTAssertEqual(markers[recoverySlot], 2)
                faulted.fulfill()
            }
        }, makeConnection: { NSXPCConnection(listenerEndpoint: host.listener.endpoint) })
        func open(_ url: URL) throws -> MediaDecodeStream {
            let opened = expectation(description: "opened")
            var stream: MediaDecodeStream?
            client.open(path: url.path, audio: false) { stream = try? $0.get(); opened.fulfill() }
            wait(for: [opened], timeout: 2)
            return try XCTUnwrap(stream)
        }
        var stream: MediaDecodeStream? = try open(culprit)
        if duringSeek {
            let positioned = expectation(description: "positioned")
            stream?.seek(to: CMTime(value: 1, timescale: 2)) { XCTAssertTrue($0); positioned.fulfill() }
            wait(for: [positioned], timeout: 2)
        }
        host.disconnect()
        wait(for: [recovering], timeout: 2)
        stream?.close()
        stream?.close()
        stream = nil
        let other = try open(healthy)
        XCTAssertNotEqual(recoverySlot, otherSlot)
        MDAtomicStore32(MediaDecodeLimits.marker(try XCTUnwrap(recoveryBoard), slot: recoverySlot), 2)
        host.disconnect()
        wait(for: [faulted], timeout: 2)
        let poisoned = expectation(description: "cancelled payload quarantined")
        client.open(path: culprit.path, audio: false) { result in
            if case .failure(.poisoned) = result {} else { XCTFail("Cancelled native recovery escaped quarantine") }
            poisoned.fulfill()
        }
        wait(for: [poisoned], timeout: 2)
        let replacement = try open(healthy)
        other.close()
        replacement.close()
    }

    func testAttributedInputAlsoTerminatesPendingDuplicateRecovery() throws {
        guard MediaDecodeLimits.makeBoard() != nil else { throw XCTSkip("IOSurface allocation is unavailable") }
        let host = MediaDecodeTestHost()
        defer { host.disconnect(); host.listener.invalidate() }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try Data([1]).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        let noReopen = expectation(description: "attributed duplicate is never reopened")
        noReopen.isInverted = true
        var firstBoard: IOSurface?
        var firstSlot: Int32 = 0
        host.shouldReplyToOpen = { count, board, slot in
            if count == 1 { firstBoard = board; firstSlot = slot }
            if count > 2 { noReopen.fulfill() }
            return true
        }
        let client = MediaDecodeClient(makeConnection: { NSXPCConnection(listenerEndpoint: host.listener.endpoint) })
        var streams: [MediaDecodeStream] = []
        for _ in 0..<2 {
            let opened = expectation(description: "duplicate opened")
            client.open(path: url.path, audio: false) { result in
                if case let .success(stream) = result { streams.append(stream) } else { XCTFail("duplicate open failed") }
                opened.fulfill()
            }
            wait(for: [opened], timeout: 2)
        }
        XCTAssertEqual(streams.count, 2)
        guard streams.count == 2 else { return }
        let failed = expectation(description: "both retained streams fail poisoned")
        failed.expectedFulfillmentCount = 2
        for stream in streams {
            stream.setStateHandler { state in
                if case let .failed(error) = state {
                    XCTAssertEqual(error, .poisoned)
                    failed.fulfill()
                }
            }
        }
        let reading = expectation(description: "duplicate read in flight")
        host.readDelay = 0.2
        host.readOutput = { _ in reading.fulfill(); return (0, nil) }
        let readFailed = expectation(description: "duplicate read fails once")
        streams[1].read { result in
            if case let .failure(error) = result { XCTAssertEqual(error, .poisoned) } else { XCTFail("attributed duplicate read succeeded") }
            readFailed.fulfill()
        }
        wait(for: [reading], timeout: 2)
        MDAtomicStore32(MediaDecodeLimits.marker(firstBoard!, slot: firstSlot), 2)
        host.disconnect()
        wait(for: [failed, readFailed], timeout: 2)
        wait(for: [noReopen], timeout: 0.3)
        streams.forEach { $0.close() }
    }

    func testResolutionChangesPreserveFramesAndTiming() throws {
        try assertResolutionChangesPreserveFramesAndTiming(prefetchVideo: false)
    }

    func testBufferedResolutionChangesPreserveFramesAndTiming() throws {
        try assertResolutionChangesPreserveFramesAndTiming(prefetchVideo: true)
    }

    private func assertResolutionChangesPreserveFramesAndTiming(prefetchVideo: Bool) throws {
        guard MediaDecodeLimits.makeBoard() != nil else { throw XCTSkip("IOSurface allocation is unavailable") }
        let sizes = [(2, 2), (4, 6), (2, 2)]
        let surfaces = try sizes.map { width, height in
            try XCTUnwrap(IOSurface(properties: [.width: width, .height: height, .bytesPerElement: 4, .bytesPerRow: IOSurfaceAlignProperty(kIOSurfaceBytesPerRow, width * 4), .pixelFormat: kCVPixelFormatType_32BGRA]))
        }
        let host = MediaDecodeTestHost()
        defer { host.disconnect(); host.listener.invalidate() }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try Data([1]).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        var outputBoard: IOSurface?
        var outputSlot: Int32 = 0
        var outputIndex = 0
        host.shouldReplyToOpen = { _, board, slot in
            outputBoard = board
            outputSlot = slot
            return true
        }
        host.readOutput = { _ in
            guard outputIndex < surfaces.count else { return (0, nil) }
            let index = outputIndex
            outputIndex += 1
            XCTAssertTrue(MediaDecodeLimits.writeMetadata([Int64(index), 1, 30, 0, 0, Int64(index + 1), 0, 0, 0, 0], board: outputBoard!, slot: outputSlot))
            return (1, surfaces[index])
        }
        let opened = expectation(description: "opened")
        let client = MediaDecodeClient(makeConnection: { NSXPCConnection(listenerEndpoint: host.listener.endpoint) })
        var stream: MediaDecodeStream?
        client.open(path: url.path, audio: false, prefetchVideo: prefetchVideo) { result in
            if case let .success(value) = result { stream = value } else { XCTFail("open failed") }
            opened.fulfill()
        }
        wait(for: [opened], timeout: 2)
        for (index, size) in sizes.enumerated() {
            let decoded = expectation(description: "decoded frame \(index)")
            stream?.read { result in
                if case let .success(.video(frame)) = result {
                    XCTAssertEqual(CVPixelBufferGetWidth(frame.pixelBuffer), size.0)
                    XCTAssertEqual(CVPixelBufferGetHeight(frame.pixelBuffer), size.1)
                    XCTAssertEqual(frame.pts, CMTime(value: Int64(index), timescale: 30))
                    XCTAssertEqual(frame.duration, CMTime(value: 1, timescale: 30))
                } else {
                    XCTFail("resolution change rejected: \(result)")
                }
                decoded.fulfill()
            }
            wait(for: [decoded], timeout: 2)
        }
        let finished = expectation(description: "end of stream")
        stream?.read { result in
            if case .success(nil) = result {} else { XCTFail("expected end of stream") }
            finished.fulfill()
        }
        wait(for: [finished], timeout: 2)
        stream?.close()
    }

    func testRemoteOpenAndReadWaitForDownloadedData() throws {
        guard MediaDecodeLimits.makeBoard() != nil else { throw XCTSkip("IOSurface allocation is unavailable") }
        let host = MediaDecodeTestHost()
        defer { host.disconnect(); host.listener.invalidate() }
        host.openDelay = 0.15
        host.readDelay = 0.15
        let client = MediaDecodeClient(makeConnection: { NSXPCConnection(listenerEndpoint: host.listener.endpoint) })
        client.timeout = 0.04
        let opened = expectation(description: "remote open survives data wait")
        var stream: MediaDecodeStream?
        client.open(input: MediaDecodeTestInput(), size: 1, identity: UUID().uuidString, audio: false) { result in
            if case let .success(value) = result { stream = value } else { XCTFail("data wait failed: \(result)") }
            opened.fulfill()
        }
        wait(for: [opened], timeout: 2)
        let value = try XCTUnwrap(stream)
        let read = expectation(description: "remote read survives data wait")
        value.read { result in
            if case .success(nil) = result {} else { XCTFail("data wait failed: \(result)") }
            read.fulfill()
        }
        wait(for: [read], timeout: 2)
        value.close()
    }

    func testRemoteRecoveryWaitsForDownloadedData() throws {
        guard MediaDecodeLimits.makeBoard() != nil else { throw XCTSkip("IOSurface allocation is unavailable") }
        let host = MediaDecodeTestHost()
        defer { host.disconnect(); host.listener.invalidate() }
        let client = MediaDecodeClient(makeConnection: { NSXPCConnection(listenerEndpoint: host.listener.endpoint) })
        client.timeout = 0.04
        let opened = expectation(description: "remote open")
        var stream: MediaDecodeStream?
        client.open(input: MediaDecodeTestInput(), size: 1, identity: UUID().uuidString, audio: false) { result in
            if case let .success(value) = result { stream = value } else { XCTFail("open failed") }
            opened.fulfill()
        }
        wait(for: [opened], timeout: 2)
        let value = try XCTUnwrap(stream)
        let ready = expectation(description: "remote recovery survives data wait")
        let noRetry = expectation(description: "remote recovery is not timed out")
        noRetry.isInverted = true
        var recovering = false
        value.setStateHandler { state in
            switch state {
            case .recovering: recovering = true
            case .ready: if recovering { ready.fulfill() }
            case let .failed(error): XCTFail("data wait failed: \(error)")
            }
        }
        host.openDelay = 0.15
        host.didOpen = { count in if count > 2 { noRetry.fulfill() } }
        host.disconnect()
        wait(for: [ready], timeout: 2)
        wait(for: [noRetry], timeout: 0.15)
        value.close()
    }

    func testRecoveryInvalidatesOldOperationWithoutClosingLogicalStream() {
        let operation = MediaDecodeOperation()
        var failed = 0
        let first = operation.begin { _ in failed += 1 }
        operation.restart()
        let recovered = operation.current
        XCTAssertNotEqual(first, recovered)
        XCTAssertFalse(operation.isClosed)
        XCTAssertFalse(operation.finish(first!))
        XCTAssertTrue(operation.finish(recovered!))
        XCTAssertEqual(failed, 0)
        XCTAssertNotNil(operation.begin { _ in failed += 1 })
        operation.close(.closed)
        XCTAssertEqual(failed, 1)
    }

    func testPoisonedStreamDoesNotBecomeRecoverable() {
        let operation = MediaDecodeOperation()
        _ = operation.begin { XCTAssertEqual($0, .poisoned) }
        operation.close(.poisoned)
        operation.restart()
        XCTAssertNil(operation.current)
        XCTAssertNil(operation.begin { XCTAssertEqual($0, .poisoned) })
    }

    func testChangedMiddleDoesNotMatchExactPoisonContent() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try Data(repeating: 1, count: 16384).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        let file = try FileHandle(forUpdating: url)
        let originalFingerprint = try XCTUnwrap(MediaDecodeInput.fingerprint(file: file.fileDescriptor, size: 16384))
        let originalDigest = try XCTUnwrap(MediaDecodeInput.contentKey(file: file.fileDescriptor, size: 16384))
        var policy = MediaDecodeFailurePolicy()
        policy.record(fingerprint: originalFingerprint, digest: originalDigest)
        XCTAssertTrue(policy.contains(fingerprint: originalFingerprint))
        var byte: UInt8 = 2
        XCTAssertEqual(pwrite(file.fileDescriptor, &byte, 1, 8192), 1)
        let changedFingerprint = try XCTUnwrap(MediaDecodeInput.fingerprint(file: file.fileDescriptor, size: 16384))
        let changedDigest = try XCTUnwrap(MediaDecodeInput.contentKey(file: file.fileDescriptor, size: 16384))
        XCTAssertEqual(changedFingerprint, originalFingerprint)
        XCTAssertNotEqual(changedDigest, originalDigest)
        XCTAssertFalse(policy.contains(fingerprint: changedFingerprint, digest: changedDigest))
        XCTAssertTrue(policy.contains(fingerprint: originalFingerprint, digest: originalDigest))
    }

    func testPoisonFingerprintIndexPersistsExactContentsOnly() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        let fingerprint = String(repeating: "a", count: 64)
        let digest = String(repeating: "b", count: 64)
        var policy = MediaDecodeFailurePolicy(poisonFile: url)
        policy.record(fingerprint: fingerprint, digest: digest)
        policy = MediaDecodeFailurePolicy(poisonFile: url)
        XCTAssertTrue(policy.contains(fingerprint: fingerprint))
        XCTAssertTrue(policy.contains(fingerprint: fingerprint, digest: digest))
        XCTAssertFalse(policy.contains(fingerprint: fingerprint, digest: String(repeating: "c", count: 64)))
    }

    func testClosingDuringRecoveryFailsPendingOperationOnce() {
        let operation = MediaDecodeOperation()
        var count = 0
        let first = operation.begin { XCTAssertEqual($0, .closed); count += 1 }
        operation.restart()
        let resumed = operation.current
        XCTAssertTrue(operation.close(.closed))
        XCTAssertFalse(operation.finish(first!))
        XCTAssertFalse(operation.finish(resumed!))
        XCTAssertFalse(operation.close(.interrupted))
        XCTAssertEqual(count, 1)
    }

    func testMissingFileCompletionUsesRequestedQueue() {
        let queue = DispatchQueue(label: "media.client.test-replies")
        let key = DispatchSpecificKey<Bool>()
        queue.setSpecific(key: key, value: true)
        let client = MediaDecodeClient(makeConnection: { nil })
        let done = expectation(description: "reply queue")
        client.open(path: "/does-not-exist", audio: false, replyQueue: queue) { result in
            XCTAssertEqual(DispatchQueue.getSpecific(key: key), true)
            if case .success = result { XCTFail("missing input succeeded") }
            done.fulfill()
        }
        wait(for: [done], timeout: 1)
    }

    func testSoftwarePreferenceIsAcceptedByBothOpenAPIs() {
        let client = MediaDecodeClient(makeConnection: { nil })
        let file = expectation(description: "software file request")
        client.open(path: "/does-not-exist", audio: false, hardware: false) { result in
            if case .success = result { XCTFail("missing file succeeded") }
            file.fulfill()
        }
        let input = expectation(description: "software provider request")
        client.open(input: MediaDecodeTestInput(), size: 1, identity: "fixture", audio: false, hardware: false) { result in
            if case .success = result { XCTFail("missing service succeeded") }
            input.fulfill()
        }
        wait(for: [file, input], timeout: 1)
    }

    func testInputSizeIsBoundedBeforeHashing() {
        XCTAssertFalse(MediaDecodeInput.accepts(size: -1))
        XCTAssertFalse(MediaDecodeInput.accepts(size: 0))
        XCTAssertTrue(MediaDecodeInput.accepts(size: 1))
        XCTAssertTrue(MediaDecodeInput.accepts(size: 68_719_476_736))
        XCTAssertFalse(MediaDecodeInput.accepts(size: 68_719_476_737))
        XCTAssertFalse(MediaDecodeInput.accepts(size: Int64.max))
    }

    func testCloseRejectsNewReadsAndIgnoresLateReplies() {
        let state = MediaDecodeOperation()
        var completed = 0
        let original = state.begin { error in
            if case .closed = error {} else { XCTFail("expected close") }
            completed += 1
        }
        XCTAssertNotNil(original)
        XCTAssertTrue(state.close(.closed))
        XCTAssertEqual(completed, 1)
        XCTAssertNil(state.begin { error in
            if case .closed = error {} else { XCTFail("expected close") }
            completed += 1
        })
        XCTAssertEqual(completed, 2)
        XCTAssertFalse(state.finish(original!))
        XCTAssertFalse(state.close(.closed))
        XCTAssertEqual(completed, 2)
    }

    func testBusyDoesNotReplaceOriginalCallback() {
        let state = MediaDecodeOperation()
        var rejected = 0
        var originalCompleted = 0
        let original = state.begin { _ in originalCompleted += 1 }
        XCTAssertNil(state.begin { error in
            if case .busy = error {} else { XCTFail("expected busy") }
            rejected += 1
        })
        XCTAssertEqual(rejected, 1)
        XCTAssertTrue(state.finish(original!))
        XCTAssertFalse(state.finish(original!))
        state.close(.closed)
        XCTAssertEqual(originalCompleted, 0)
    }

    func testRejectedOpenReleasesRemoteDecoder() {
        var closed: [Int64] = []
        XCTAssertNil(MediaDecodeOpenReply.validate(id: 17, wire: Data(), audio: false, close: { closed.append($0) }))
        XCTAssertEqual(closed, [17])
        XCTAssertNil(MediaDecodeOpenReply.validate(id: 0, wire: nil, audio: false, close: { closed.append($0) }))
        XCTAssertEqual(closed, [17])
        let wire = MediaDecodeWire.encode([0, 0, 48000, 2, 1, 1, 0, Int64(bitPattern: Double(1).bitPattern)])
        XCTAssertNil(MediaDecodeOpenReply.validate(id: 18, wire: wire, audio: false, close: { closed.append($0) }))
        XCTAssertEqual(closed, [17, 18])
        XCTAssertNotNil(MediaDecodeOpenReply.validate(id: 19, wire: wire, audio: true, close: { closed.append($0) }))
        XCTAssertEqual(closed, [17, 18])
    }

    func testMissingServiceCompletesOffMain() {
        let client = MediaDecodeClient(makeConnection: { nil })
        let done = expectation(description: "not available")
        client.prewarm { ready in
            XCTAssertFalse(Thread.isMainThread)
            XCTAssertFalse(ready)
            done.fulfill()
        }
        wait(for: [done], timeout: 2)
    }

    func testMissingInputCompletesOffMainWithoutConnection() {
        let client = MediaDecodeClient(makeConnection: { XCTFail("invalid input must not launch helper"); return nil })
        let done = expectation(description: "bad input")
        client.open(path: "/does-not-exist", audio: false) { result in
            XCTAssertFalse(Thread.isMainThread)
            if case .success = result { XCTFail("expected rejection") }
            done.fulfill()
        }
        wait(for: [done], timeout: 2)
    }

    func testRefusesFIFOWithoutBlocking() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        XCTAssertEqual(mkfifo(file.path, 0o600), 0)
        defer { unlink(file.path) }
        let client = MediaDecodeClient(makeConnection: { XCTFail("invalid input must not launch helper"); return nil })
        let done = expectation(description: "fifo rejected")
        client.open(path: file.path, audio: true) { result in
            if case .success = result { XCTFail("expected rejection") }
            done.fulfill()
        }
        wait(for: [done], timeout: 2)
    }
}

final class MediaDecodeTestHost: NSObject, NSXPCListenerDelegate, MediaDecodeServiceXPC {
    let listener = NSXPCListener.anonymous()
    private let lock = NSLock()
    private var connections: [NSXPCConnection] = []
    private var opens = 0
    private var seeks = 0
    private(set) var lastHardwarePreference = true
    private(set) var lastIgnoreEditList = false
    var didOpenRing: ((IOSurface?) -> Void)?
    var closeReply: ((@escaping () -> Void) -> Void)?
    var didOpen: ((Int) -> Void)?
    var didSeek: ((Int, CMTime) -> Void)?
    var shouldReplyToOpen: ((Int, IOSurface, Int32) -> Bool)?
    var shouldReplyToSeek: ((Int) -> Bool)?
    var shouldReplyToRead: ((Int64) -> Bool)?
    var firstFrameReply: ((IOSurface, Int32, @escaping (Int32, IOSurface?) -> Void) -> Void)?
    var metadataReply: ((FileHandle, IOSurface, Int32, String, @escaping (Bool, String?, String?, IOSurface?) -> Void) -> Void)?
    var readOutput: ((Int64) -> (Int32, IOSurface?))?
    var openFrame: (IOSurface, Data)?
    var openResult: Int64?
    var openDelay: TimeInterval = 0
    var readDelay: TimeInterval = 0
    var pingReply: ((@escaping (Bool) -> Void) -> Void)?

    override init() {
        super.init()
        listener.delegate = self
        listener.resume()
    }

    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
        connection.exportedInterface = MediaDecodeLimits.interface()
        connection.exportedObject = self
        lock.lock(); connections.append(connection); lock.unlock()
        connection.resume()
        return true
    }

    func disconnect() {
        lock.lock(); let current = connections; connections.removeAll(); lock.unlock()
        current.forEach { $0.invalidate() }
    }

    func ping(reply: @escaping (Bool) -> Void) { if let pingReply { pingReply(reply) } else { reply(true) } }
    func open(_ file: FileHandle, board: IOSurface, slot: Int32, audio: Bool, hardware: Bool, ignoreEditList: Bool, ring: IOSurface?, reply: @escaping (Int64, IOSurface?, Data?) -> Void) {
        didOpenRing?(ring)
        replyToOpen(board: board, slot: slot, hardware: hardware, ignoreEditList: ignoreEditList, reply: reply)
    }
    private func replyToOpen(board: IOSurface, slot: Int32, hardware: Bool, ignoreEditList: Bool, reply: @escaping (Int64, IOSurface?, Data?) -> Void) {
        lock.lock(); opens += 1; lastHardwarePreference = hardware; lastIgnoreEditList = ignoreEditList; let count = opens; lock.unlock()
        _ = MediaDecodeLimits.writeMetadata([2, 2, 0, 0, 1, 1, 0, Int64(bitPattern: Double(1).bitPattern)], board: board, slot: slot)
        guard shouldReplyToOpen?(count, board, slot) ?? true else { return }
        DispatchQueue.global().asyncAfter(deadline: .now() + openDelay) {
            reply(self.openResult ?? Int64(count), self.openFrame?.0, self.openFrame?.1)
            self.didOpen?(count)
        }
    }
    func openAsset(_ file: FileHandle, board: IOSurface, slot: Int32, audio: Bool, options: Data, fileExtension: String, ring: IOSurface?, reply: @escaping (Int64) -> Void) { reply(0) }

    func openInput(_ input: MediaDecodeInputXPC, size: Int64, board: IOSurface, slot: Int32, audio: Bool, hardware: Bool, ignoreEditList: Bool, ring: IOSurface?, reply: @escaping (Int64, IOSurface?, Data?) -> Void) {
        replyToOpen(board: board, slot: slot, hardware: hardware, ignoreEditList: ignoreEditList, reply: reply)
    }
    func read(_ id: Int64, reply: @escaping (Int32, IOSurface?) -> Void) {
        guard shouldReplyToRead?(id) ?? true else { return }
        let output = readOutput?(id) ?? (0, nil)
        DispatchQueue.global().asyncAfter(deadline: .now() + readDelay) { reply(output.0, output.1) }
    }
    func releaseFrame(_ id: Int64, frame: Int64) {}
    func seek(_ id: Int64, value: Int64, timescale: Int32, reply: @escaping (Bool) -> Void) {
        lock.lock(); seeks += 1; let count = seeks; lock.unlock()
        didSeek?(count, CMTime(value: value, timescale: timescale))
        guard shouldReplyToSeek?(count) ?? true else { return }
        reply(true)
    }
    func close(_ id: Int64, reply: @escaping () -> Void) { if let closeReply { closeReply(reply) } else { reply() } }
    func timing(_ file: FileHandle, board: IOSurface, slot: Int32, fragment: Bool, reply: @escaping (Bool) -> Void) { reply(false) }

    func metadata(_ file: FileHandle, board: IOSurface, slot: Int32, fileExtension: String, reply: @escaping (Bool, String?, String?, IOSurface?) -> Void) {
        if let metadataReply { metadataReply(file, board, slot, fileExtension, reply) } else { reply(false, nil, nil, nil) }
    }

    func firstFrame(_ input: MediaDecodeInputXPC, size: Int64, board: IOSurface, slot: Int32, width: Int32, height: Int32, reply: @escaping (Int32, IOSurface?) -> Void) { if let firstFrameReply { firstFrameReply(board, slot, reply) } else { reply(-1, nil) } }

    func thumbnail(_ file: FileHandle, board: IOSurface, slot: Int32, maximumSide: Int32, reply: @escaping (IOSurface?) -> Void) { reply(nil) }
}

private final class MediaDecodeTestInput: NSObject, MediaDecodeInputXPC {
    func read(_ offset: Int64, count: Int32, reply: @escaping (Data?) -> Void) { reply(nil) }
}
