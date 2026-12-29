import Foundation
@testable import PlatformServices
import PlatformTestSupport
import XCTest

final class PortableVideoMessageCaptureTests: XCTestCase {
    private final class Bench: StoryCameraBench {
        let path = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension("mp4").path
        var events: [PlatformVideoMessageEvent] = []
        var capture: PortableVideoMessageCapture?

        init(_ inputs: [Input] = [.init("front")], video: PlatformPermissionStatus = .granted, audio: PlatformPermissionStatus = .granted, devices: Devices? = nil, wrapSession: ((HeadlessCameraSession) -> PlatformCameraSession)? = nil) {
            super.init(inputs, video: video, audio: audio, devices: devices)
            frameSize = (64, 48)
            capture = PortableVideoMessageCapture(.init(layer: surface, devices: self.devices, permissions: permissions, makeSession: { [unowned self] in self.makeSession($0).map { wrapSession?($0) ?? $0 } }, makeWriter: { [unowned self] in self.makeWriter($0, $1) }),
                                                  side: 32, kilobits: (1000, 64), queue: queue, now: { [weak self] in self?.time ?? 0 }, decoration: { nil }, notify: { [weak self] in self?.events.append($0) })
        }

        deinit { try? FileManager.default.removeItem(atPath: path) }

        var exists: Bool { FileManager.default.fileExists(atPath: path) }

        func call(_ work: (PortableVideoMessageCapture) -> Void) {
            queue.sync { capture.map(work) }
            drain()
        }

        func getReady() -> Bench {
            call { $0.start() }
            hear(seconds: 0.1)
            frame()
            hear(seconds: 0.01)
            return self
        }

        func record(seconds: Double) {
            call { $0.begin(path) }
            for _ in 0 ..< Int((seconds * 25).rounded()) {
                frame(after: 0)
                hear(seconds: 0.04)
            }
        }

        func take() -> [String] {
            defer { events = [] }
            return events.map { event -> String in
                switch event {
                case .ready: "ready"
                case .prepared: "prepared"
                case let .thumbnail(image): "thumbnail \(image.width)x\(image.height)"
                case .level: "level"
                case let .ended(seconds): "ended \((seconds * 1000).rounded() / 1000)"
                case let .failed(reason): "failed \(reason)"
                }
            }.reduce(into: [String]()) { if $0.last != $1 { $0.append($1) } }
        }
    }

    func testATakeGoesFromReadyToItsEnd() throws {
        let bench = Bench()
        XCTAssertEqual(bench.capture?.side, 32)
        XCTAssertTrue(bench.capture?.preview === bench.surface)
        bench.call { $0.start() }
        bench.hear(seconds: 0.1)
        XCTAssertEqual(bench.take(), [])
        bench.frame()
        XCTAssertEqual(bench.take(), [])
        bench.hear(seconds: 0.01)
        XCTAssertEqual(bench.take(), ["ready"])
        FileManager.default.createFile(atPath: bench.path, contents: Data([1, 2, 3]))
        bench.record(seconds: 1)
        XCTAssertEqual(bench.take(), ["prepared", "thumbnail 32x32", "level"])
        XCTAssertEqual(bench.writer.format, PlatformMovieFormat(width: 32, height: 32, look: .init(), soundRate: 48_000, videoKilobits: 1000, audioKilobits: 64))
        XCTAssertEqual(bench.writer.times, (0 ..< 25).map { Double($0) * 0.04 })
        XCTAssertEqual(bench.writer.sound.count, 96_000)
        bench.call { $0.end() }
        XCTAssertEqual(bench.take(), ["ended 1.0"])
        XCTAssertEqual(try XCTUnwrap(bench.writer.end), 1, accuracy: 1e-9)
        XCTAssertTrue(bench.exists)
        bench.frame()
        bench.hear(seconds: 0.1)
        XCTAssertEqual(bench.take(), [])
        XCTAssertEqual(bench.writer.times.count, 25)
    }

    func testTheLevelAndTheTimeFollowTheSound() throws {
        let bench = Bench().getReady()
        bench.record(seconds: 0.2)
        let levels = bench.events.compactMap { event -> (Float, Double)? in if case let .level(level, seconds) = event { (level, seconds) } else { nil } }
        XCTAssertEqual(levels.count, 20)
        XCTAssertEqual(try XCTUnwrap(levels.last).1, 0.2, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(levels.last).0, Float((20 * log10(8000 / 32_768 / 2.0.squareRoot()) + 60) / 60), accuracy: 0.01)
        XCTAssertEqual(levels.map(\.1), levels.map(\.1).sorted())
    }

    func testAfterAPauseTheNextPartStartsFromZero() {
        let bench = Bench().getReady()
        bench.record(seconds: 0.4)
        bench.call { $0.end() }
        _ = bench.take()
        bench.hear(seconds: 0.5)
        bench.record(seconds: 0.2)
        XCTAssertEqual(bench.take(), ["prepared", "level"])
        XCTAssertEqual(bench.writers.count, 2)
        XCTAssertEqual(bench.writer.times, (0 ..< 5).map { Double($0) * 0.04 })
        XCTAssertEqual(bench.writer.sound.count, 19_200)
        bench.call { $0.end() }
        XCTAssertEqual(bench.take(), ["ended 0.2"])
    }

    func testTheTakeIsBusyUntilItsFileIsWritten() {
        let bench = Bench().getReady()
        bench.prepareWriter = { $0.completes = false }
        bench.record(seconds: 0.2)
        _ = bench.take()
        bench.call { $0.end() }
        bench.call { $0.end() }
        bench.call { $0.begin(bench.path) }
        XCTAssertEqual(bench.take(), [])
        XCTAssertEqual(bench.writers.count, 1)
        bench.writer.completed?(false)
        bench.drain()
        XCTAssertEqual(bench.take(), ["failed unavailable"])
        XCTAssertFalse(bench.exists)
    }

    func testAnEmptyTakeLeavesNoFile() {
        let bench = Bench()
        bench.call { $0.begin(bench.path) }
        XCTAssertTrue(bench.writers.isEmpty)
        _ = bench.getReady()
        _ = bench.take()
        bench.call { $0.begin(bench.path) }
        XCTAssertTrue(bench.exists)
        bench.call { $0.end() }
        XCTAssertEqual(bench.take(), ["prepared", "ended 0.0"])
        XCTAssertTrue(bench.writer.isCancelled)
        XCTAssertFalse(bench.exists)
    }

    func testOnlyWrittenFramesSetTheStartAndLengthOfTheTake() {
        let bench = Bench().getReady()
        bench.prepareWriter = { $0.frameAnswers = [.skipped, .written, .skipped, .written] }
        bench.record(seconds: 0.16)
        XCTAssertEqual(bench.writer.times, [0, 0.08])
        XCTAssertEqual(bench.writer.sound.count, 120 * 48 * 2)
        bench.frame(after: 460)
        XCTAssertEqual(bench.writer.sound.count, 280 * 48 * 2)
        bench.call { $0.end() }
        XCTAssertEqual(bench.writer.end, 0.68)
        XCTAssertEqual(bench.writer.sound.count, 680 * 48 * 2)
    }

    func testTheEndIsTheEndOfTheSoundWhenTheCameraStalls() throws {
        let bench = Bench().getReady()
        bench.record(seconds: 0.2)
        bench.hear(seconds: 0.5)
        _ = bench.take()
        bench.call { $0.end() }
        XCTAssertEqual(bench.take(), ["ended 0.7"])
        XCTAssertEqual(try XCTUnwrap(bench.writer.end), 0.7, accuracy: 1e-9)
        XCTAssertEqual(bench.writer.sound.count, 67_200)
    }

    func testALostMicrophoneIsReportedAndThePictureGoesOn() {
        let bench = Bench().getReady()
        bench.record(seconds: 0.2)
        _ = bench.take()
        bench.queue.sync { bench.devices.sound.unplug("microphone") }
        bench.drain()
        XCTAssertEqual(bench.take(), ["failed deviceRemoved"])
        for _ in 0 ..< 25 { bench.frame(after: 40) }
        bench.call { $0.end() }
        XCTAssertEqual(bench.take().last, "ended 1.24")
        XCTAssertEqual(bench.writer.sound.count, 119_040)
    }

    func testALostOrChangedCameraKeepsWhatWasRecorded() {
        for lose in [{ $0.removeDevice() }, { $0.removeDevice(.unavailable) }, { $0.look.matrix = .bt601 }] as [(HeadlessCameraSession) -> Void] {
            let bench = Bench().getReady()
            bench.record(seconds: 0.2)
            bench.sessions.last.map { lose($0.session) }
            (0 ..< 2).forEach { _ in bench.frame() }
            XCTAssertEqual(bench.take(), ["ready", "prepared", "thumbnail 32x32", "level", "failed deviceRemoved"])
            XCTAssertEqual(bench.microphone?.isStopped, true)
            bench.call { $0.end() }
            XCTAssertEqual(bench.take(), ["ended 0.2"])
            XCTAssertTrue(bench.exists)
        }
    }

    func testRefusalsAreReportedAndNothingStaysOpen() {
        let missing = Bench([]), deaf = Bench(), blocked = Bench()
        deaf.queue.sync { deaf.devices.sound.unplug("microphone") }
        blocked.devices.sound.isMicrophoneDenied = true
        for (bench, reason) in [(Bench(video: .denied), "permissionDenied"), (Bench(audio: .denied), "permissionDenied"), (missing, "unavailable"), (deaf, "unavailable"), (blocked, "unavailable"),
                                (Bench([.init("away", isConnected: false), .init("asleep", isSuspended: true)]), "unavailable")] {
            bench.call { $0.start() }
            XCTAssertEqual(bench.take(), ["failed \(reason)"])
            bench.frame()
            XCTAssertNil(bench.surface.frame)
            XCTAssertNil(bench.microphone)
            bench.call { $0.stop() }
            XCTAssertEqual(bench.take(), [])
        }
    }

    func testFailedMicrophoneStartStopsSessionAndAllowsRetry() {
        final class SpySession: PlatformCameraSession {
            let inner: HeadlessCameraSession
            var (starts, stops) = (0, 0)
            init(_ inner: HeadlessCameraSession) { self.inner = inner }
            func start(preview: PlatformVideoSurface?, receive: @escaping (PlatformCameraEvent) -> Void) { starts += 1; inner.start(preview: preview, receive: receive) }
            func stop() { stops += 1; inner.stop() }
        }
        final class FailingDevices: StoryCameraBench.Devices {
            var onOpen: ((@escaping (PlatformMicrophoneEvent) -> Void) -> Void)?
            override func startMicrophone(uniqueID: String?, on queue: DispatchQueue, _ handler: @escaping (PlatformMicrophoneEvent) -> Void) throws -> PlatformMicrophone {
                guard let onOpen else { return try super.startMicrophone(uniqueID: uniqueID, on: queue, handler) }
                onOpen(handler)
                throw PlatformMicrophoneError.unavailable
            }
        }
        for stopsDuringStart in [false, true] {
            var spies: [SpySession] = []
            let devices = FailingDevices([.init("front")]), bench = Bench(devices: devices, wrapSession: { let spy = SpySession($0); spies.append(spy); return spy })
            devices.onOpen = { stopsDuringStart ? bench.capture?.stop() : $0(.lost) }
            bench.call { $0.start() }
            XCTAssertEqual(bench.take(), stopsDuringStart ? [] : ["failed unavailable"])
            XCTAssertEqual(spies.map { [$0.starts, $0.stops] }, [[0, 1]])
            if !stopsDuringStart {
                devices.onOpen = nil
                XCTAssertEqual(bench.getReady().take(), ["ready"])
                XCTAssertEqual(spies.map(\.starts), [0, 1])
            }
        }
    }

    func testTheUsualCameraIsTakenAndItsPictureIsMirrored() throws {
        let bench = Bench([.init("front"), .init("back")])
        bench.devices.chosen = "back"
        bench.call { $0.start() }
        XCTAssertEqual(bench.sessions.map(\.id), ["back"])
        bench.time = 33_333_333 * 5
        bench.frame(after: 0)
        let shown = try XCTUnwrap(bench.surface.frame)
        XCTAssertEqual(shown.planes.prefix(64).firstIndex(of: 235), 63 - 5)
        bench.call { $0.stop() }
        XCTAssertNil(bench.surface.frame)
    }

    func testAWriteErrorEndsTheTake() {
        let refused = Bench().getReady()
        _ = refused.take()
        refused.refusesFormats = true
        refused.call { $0.begin(refused.path) }
        XCTAssertEqual(refused.take(), ["failed unavailable"])
        for prepare: (StoryCameraBench.Writer) -> Void in [{ $0.frameAnswers = [.written, .skipped, .failed] }, { $0.soundAnswer = .failed }] {
            let bench = Bench().getReady()
            _ = bench.take()
            bench.prepareWriter = prepare
            bench.record(seconds: 0.4)
            XCTAssertEqual(bench.take().last, "failed unavailable")
            XCTAssertTrue(bench.writer.isCancelled)
            XCTAssertFalse(bench.exists)
            bench.prepareWriter = { _ in }
            bench.record(seconds: 0.2)
            bench.call { $0.end() }
            XCTAssertEqual(bench.take().last, "ended 0.2")
        }
    }

    func testStoppingOrForgettingTheCaptureClosesEverything() {
        for forgets in [false, true] {
            let bench = Bench().getReady()
            bench.record(seconds: 0.2)
            _ = bench.take()
            if forgets { bench.queue.sync { bench.capture = nil } } else { (0 ..< 2).forEach { _ in bench.call { $0.stop() } } }
            bench.drain()
            XCTAssertTrue(bench.writer.isCancelled)
            XCTAssertFalse(bench.exists)
            XCTAssertEqual(bench.microphone?.isStopped, true)
            XCTAssertNil(bench.surface.frame)
            bench.frame()
            bench.sessions.last?.session.removeDevice()
            bench.call { $0.start() }
            bench.call { $0.begin(bench.path) }
            XCTAssertNil(bench.surface.frame)
            XCTAssertEqual(bench.take(), [])
            XCTAssertEqual([bench.sessions.count, bench.writers.count], [1, 1])
        }
    }

    func testAFinishedPartOutlivesTheCapture() {
        let bench = Bench().getReady()
        bench.prepareWriter = { $0.completes = false }
        bench.record(seconds: 0.2)
        bench.call { $0.end() }
        bench.call { $0.stop() }
        XCTAssertFalse(bench.writer.isCancelled)
        _ = bench.take()
        bench.writer.completed?(true)
        bench.drain()
        XCTAssertEqual(bench.take(), ["ended 0.2"])
        XCTAssertTrue(bench.exists)
    }

    func testMoviesJoinOnlyWhatMakesSense() {
        let devices = StoryCameraBench.Devices([]), layer = StandInScreen(), queue = DispatchQueue(label: "movies")
        var joined: [[String]] = [], results: [Double?] = []
        let movies = PortableVideoMessageMovies(makeLayer: { layer }, devices: devices, permissions: HeadlessCapturePermissions(statuses: [:]), makeSession: { _ in nil }, makeWriter: { _, _ in nil },
                                                join: { paths, range, path, completion in
                                                    joined.append(paths + [range.map { "\($0)" } ?? "all", path])
                                                    completion(2)
                                                    return PlatformBlockObservation {}
                                                })
        let capture = movies.capture(videoKilobits: 1000, audioKilobits: 64, on: queue, decoration: { nil }, notify: { _ in })
        XCTAssertEqual(capture.side, 300)
        XCTAssertTrue(capture.preview === layer)
        for (paths, range) in [(["a", "b"], nil), (["a"], 0.5 ..< 1), ([], nil), (["a"], -1 ..< 1), (["a"], 1 ..< 1), (["a"], 0 ..< .infinity)] as [([String], Range<Double>?)] {
            _ = movies.join(paths, range: range, to: "c") { results.append($0) }
        }
        XCTAssertEqual(joined, [["a", "b", "all", "c"], ["a", "0.5..<1.0", "c"]])
        XCTAssertEqual(results, [2, 2, nil, nil, nil, nil])
    }
}
