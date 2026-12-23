import Foundation
import PlatformServices
import XCTest

final class PlatformCameraSessionTests: XCTestCase {
    private final class Permissions: PlatformCapturePermissions {
        var replies: [(Bool) -> Void] = []
        func status(of device: PlatformCaptureDevice) -> PlatformPermissionStatus { .undetermined }
        func request(_ device: PlatformCaptureDevice, completion: @escaping (Bool) -> Void) {
            XCTAssertEqual(device, .video)
            replies.append(completion)
        }
    }

    private let allowed = HeadlessCapturePermissions(statuses: [.video: .granted])

    private final class Preview: PlatformVideoSurface {
        var frame: PlatformVideoFrame?
        var clears = 0
        var willShow: (() -> Void)?
        var didShow: (() -> Void)?

        func show(_ frame: PlatformVideoFrame) {
            willShow?()
            self.frame = frame
            didShow?()
        }

        func clear() {
            frame = nil
            clears += 1
        }
    }

    func testPreviewGetsTheDeliveredFrameAndClearsOnceAtEveryStop() throws {
        let session = try XCTUnwrap(HeadlessCameraSession(width: 4, height: 2, look: .init(turn: .quarter)))
        let preview = Preview()
        session.start(preview: preview) { event in
            switch event {
            case let .frame(frame, _):
                XCTAssertEqual(frame, preview.frame)
                XCTAssertEqual(preview.frame?.displaySize.width, 2)
                XCTAssertEqual(preview.frame?.displaySize.height, 4)
            case .failed(.deviceRemoved): XCTAssertNil(preview.frame)
            default: XCTFail()
            }
        }
        session.tick(timestampNanoseconds: 0)
        XCTAssertNotNil(preview.frame)
        session.removeDevice()
        session.stop()
        XCTAssertNil(preview.frame)
        XCTAssertEqual(preview.clears, 1)
        preview.didShow = { session.stop() }
        session.start(preview: preview) { _ in XCTFail("Stopped during presentation") }
        session.tick(timestampNanoseconds: 1)
        session.tick(timestampNanoseconds: 2)
        XCTAssertNil(preview.frame)
        XCTAssertEqual(preview.clears, 2)
    }

    func testReplacementWaitsForAnInFlightPresentationBeforeReusingTheSurface() throws {
        let session = try XCTUnwrap(HeadlessCameraSession(width: 2, height: 1))
        let preview = Preview()
        let replaced = DispatchSemaphore(value: 0)
        preview.willShow = {
            preview.willShow = nil
            DispatchQueue.global().async {
                session.stop()
                session.start(preview: preview) { event in
                    guard case let .frame(frame, time) = event else { return XCTFail() }
                    XCTAssertEqual(time, 33_333_333)
                    XCTAssertEqual(frame, preview.frame)
                }
                session.tick(timestampNanoseconds: 33_333_333)
                replaced.signal()
            }
            XCTAssertEqual(replaced.wait(timeout: .now() + 2), .success)
        }
        session.start(preview: preview) { _ in XCTFail("Replaced during presentation") }
        session.tick(timestampNanoseconds: 0)
        XCTAssertEqual(preview.frame?.planes, [128, 235, 128, 128])
        XCTAssertEqual(preview.clears, 1)
        session.stop()
        XCTAssertNil(preview.frame)
        XCTAssertEqual(preview.clears, 2)
    }

    func testASecondThreadCanEndCaptureWhileAFrameIsBeingHandled() throws {
        let session = try XCTUnwrap(HeadlessCameraSession(width: 2, height: 2))
        let queued = DispatchSemaphore(value: 0)
        var events = [PlatformCameraEvent]()
        session.start { event in
            events.append(event)
            guard case .frame = event else { return }
            DispatchQueue.global().async {
                session.tick(timestampNanoseconds: 2)
                session.removeDevice()
                queued.signal()
            }
            XCTAssertEqual(queued.wait(timeout: .now() + 2), .success)
        }
        session.tick(timestampNanoseconds: 1)
        XCTAssertEqual(events.count, 2)
        XCTAssertEqual(events.last, .failed(.deviceRemoved))
    }

    func testGeneratedFramesHaveOrderedTimesAndKeepTheirLook() throws {
        let look = PlatformVideoFrame.Look(matrix: .bt601, isFullRange: true, turn: .quarter)
        let platform = Platform.headless(capturePermissions: allowed, cameraSession: { id, permissions in
            id == "test" ? HeadlessCameraSession(width: 3, height: 2, look: look, permissions: permissions) : nil
        })
        XCTAssertNil(platform.makeCameraSession(uniqueID: "missing"))
        let session = try XCTUnwrap(platform.makeCameraSession(uniqueID: "test") as? HeadlessCameraSession)
        var events: [PlatformCameraEvent] = []
        session.tick(timestampNanoseconds: 0)
        session.start { events.append($0) }
        session.start { _ in XCTFail("Already started") }
        for time: Int64 in [-1, 0, 0, 33_333_333, 1, 66_666_666] { session.tick(timestampNanoseconds: time) }
        session.removeDevice()
        session.tick(timestampNanoseconds: 100_000_000)
        session.removeDevice()
        XCTAssertEqual(events.count, 4)
        XCTAssertEqual(events.last, .failed(.deviceRemoved))
        for (column, event) in events.dropLast().enumerated() {
            guard case let .frame(frame, time) = event else { return XCTFail() }
            XCTAssertEqual(time, Int64(column) * 33_333_333)
            XCTAssertEqual(frame.look, look)
            XCTAssertEqual(frame.displaySize.width, 2)
            XCTAssertEqual(frame.displaySize.height, 3)
            var planes = [UInt8](repeating: 128, count: 10)
            planes[column] = 235
            planes[column + 3] = 235
            XCTAssertEqual(frame.planes, planes)
        }
    }

    func testDeniedAccessCannotStartGeneratingFrames() throws {
        let session = try XCTUnwrap(HeadlessCameraSession(width: 1, height: 1, permissions: HeadlessCapturePermissions()))
        var events: [PlatformCameraEvent] = []
        session.start { events.append($0) }
        session.tick(timestampNanoseconds: 1)
        session.removeDevice()
        XCTAssertEqual(events, [.failed(.permissionDenied)])
        XCTAssertNil(HeadlessCameraSession(width: .max, height: 1))
        XCTAssertNil(HeadlessCameraSession(width: 1, height: 0))
        XCTAssertNil(Platform.headless().makeCameraSession(uniqueID: "unavailable"))
    }

    func testStopFromAFrameDropsPendingFramesAndAllowsANewClock() throws {
        let session = try XCTUnwrap(HeadlessCameraSession(width: 2, height: 2))
        var times = [Int64]()
        for _ in 0 ..< 2 {
            session.start { event in
                guard case let .frame(_, time) = event else { return XCTFail() }
                times.append(time)
                session.tick(timestampNanoseconds: 2)
                session.stop()
            }
            session.tick(timestampNanoseconds: 1)
            session.tick(timestampNanoseconds: 3)
            session.stop()
        }
        XCTAssertEqual(times, [1, 1])
    }

    func testLateGrantsAndCallbacksFromAnOldCaptureCannotAffectItsReplacement() {
        let permissions = Permissions()
        var sources: [(PlatformCameraEvent) -> Void] = [], closes = 0
        var events: [PlatformCameraEvent] = []
        let session = PlatformCameraStream(permissions: permissions) { receive in
            sources.append(receive)
            return PlatformBlockObservation { closes += 1 }
        }
        session.start { _ in XCTFail() }
        session.stop()
        session.start { _ in XCTFail() }
        XCTAssertEqual(permissions.replies.count, 2)
        permissions.replies.first?(true)
        XCTAssertTrue(sources.isEmpty)
        permissions.replies.last?(true)
        permissions.replies.last?(true)
        XCTAssertEqual(sources.count, 1)
        session.stop()
        session.start { events.append($0) }
        permissions.replies.last?(true)
        sources.first?(.failed(.deviceRemoved))
        XCTAssertTrue(events.isEmpty)
        sources.last?(.failed(.deviceRemoved))
        sources.last?(.failed(.unavailable))
        XCTAssertEqual(events, [.failed(.deviceRemoved)])
        XCTAssertEqual(closes, 2)
    }

    func testStoppingDuringOpenCancelsTheReturnedTokenOnce() throws {
        let frame = try XCTUnwrap(PlatformVideoFrame(width: 1, height: 1, planes: [64, 128, 128]))
        var closes = 0, frames = 0
        let session = PlatformCameraStream(permissions: allowed) { receive in
            receive(.frame(frame, timestampNanoseconds: 1))
            receive(.frame(frame, timestampNanoseconds: 2))
            return PlatformBlockObservation { closes += 1 }
        }
        session.start { _ in
            frames += 1
            session.stop()
        }
        session.stop()
        XCTAssertEqual(frames, 1)
        XCTAssertEqual(closes, 1)
    }

    func testTheLastPendingFrameAndRemovalAreDeliveredWithoutNesting() throws {
        let camera = try XCTUnwrap(HeadlessCameraSession(width: 1, height: 1))
        var events: [PlatformCameraEvent] = []
        var inside = false
        camera.start { event in
            XCTAssertFalse(inside)
            inside = true
            defer { inside = false }
            events.append(event)
            switch event {
            case .frame(_, 1):
                camera.tick(timestampNanoseconds: 2)
                camera.tick(timestampNanoseconds: 3)
            case .frame(_, 3):
                camera.removeDevice()
                camera.tick(timestampNanoseconds: 4)
            case .failed(.deviceRemoved): break
            default: XCTFail()
            }
        }
        camera.tick(timestampNanoseconds: 1)
        XCTAssertEqual(events.count, 3)
        XCTAssertEqual(events.last, .failed(.deviceRemoved))
    }

    func testReleasingTheSessionClosesTheHostWithoutKeepingItAlive() {
        var closes = 0
        var send: ((PlatformCameraEvent) -> Void)?
        weak var weakSession: PlatformCameraStream?
        do {
            let session = PlatformCameraStream(permissions: allowed) { receive in
                send = receive
                return PlatformBlockObservation { closes += 1 }
            }
            weakSession = session
            session.start { _ in XCTFail() }
        }
        send?(.failed(.deviceRemoved))
        XCTAssertNil(weakSession)
        XCTAssertEqual(closes, 1)
    }
}
