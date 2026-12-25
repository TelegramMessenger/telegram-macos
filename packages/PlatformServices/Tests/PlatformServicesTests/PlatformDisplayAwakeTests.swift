import XCTest
@testable import PlatformServices

final class PlatformDisplayAwakeTests: XCTestCase {
    private final class Recorder {
        var acquired = 0
        var released = 0
        var supported = true

        func client() -> PlatformDisplayAwake {
            PlatformDisplayAwake { [unowned self] in
                guard self.supported else { return nil }
                self.acquired += 1
                return PlatformBlockObservation { [unowned self] in self.released += 1 }
            }
        }
    }

    func testDuplicateStartsAcquireOnce() {
        let recorder = Recorder()
        let awake = recorder.client()
        awake.hold(true)
        awake.hold(true)
        XCTAssertTrue(awake.isHeld)
        XCTAssertEqual(recorder.acquired, 1)
        XCTAssertEqual(recorder.released, 0)
        awake.hold(false)
        XCTAssertEqual(recorder.released, 1)
    }

    func testPauseAndResumePairEveryAcquisitionWithOneRelease() {
        let recorder = Recorder()
        let awake = recorder.client()
        awake.hold(true)
        awake.hold(false)
        awake.hold(true)
        XCTAssertEqual(recorder.acquired, 2)
        XCTAssertEqual(recorder.released, 1)
        awake.hold(false)
        XCTAssertFalse(awake.isHeld)
        XCTAssertEqual(recorder.released, 2)
    }

    func testEndingDuringPlaybackReleasesOnce() {
        let recorder = Recorder()
        let awake = recorder.client()
        awake.hold(true)
        awake.hold(false)
        awake.hold(false)
        XCTAssertEqual(recorder.acquired, 1)
        XCTAssertEqual(recorder.released, 1)
    }

    func testDisposalReleasesAHeldRequestOnly() {
        let recorder = Recorder()
        var playing: PlatformDisplayAwake? = recorder.client()
        var idle: PlatformDisplayAwake? = recorder.client()
        playing?.hold(true)
        idle?.hold(true)
        idle?.hold(false)
        XCTAssertEqual(recorder.released, 1)
        idle = nil
        XCTAssertEqual(recorder.released, 1)
        playing = nil
        XCTAssertEqual(recorder.acquired, 2)
        XCTAssertEqual(recorder.released, 2)
    }

    func testTwoClientsReleaseIndependently() {
        let recorder = Recorder()
        let video = recorder.client()
        let call = recorder.client()
        video.hold(true)
        call.hold(true)
        video.hold(false)
        XCTAssertFalse(video.isHeld)
        XCTAssertTrue(call.isHeld)
        XCTAssertEqual(recorder.acquired, 2)
        XCTAssertEqual(recorder.released, 1)
        call.hold(false)
        XCTAssertEqual(recorder.released, 2)
    }

    func testAnUnsupportedPlatformHoldsNothing() {
        let recorder = Recorder()
        recorder.supported = false
        let awake = recorder.client()
        awake.hold(true)
        XCTAssertFalse(awake.isHeld)
        awake.hold(false)
        XCTAssertEqual(recorder.released, 0)
    }

    func testTheHeadlessApplicationDoesNotKeepTheDisplayAwake() {
        XCTAssertNil(HeadlessPlatform().application.keepDisplayAwake(reason: "Video Playing"))
    }
}
