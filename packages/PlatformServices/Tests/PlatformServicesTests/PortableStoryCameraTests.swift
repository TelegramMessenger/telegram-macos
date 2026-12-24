import Foundation
@testable import PlatformServices
import XCTest

final class PortableStoryCameraTests: XCTestCase {
    private typealias Input = StoryCameraBench.Input

    func testTheAskedCameraIsTakenAndElseTheDefaultOne() {
        let inputs = [Input("gone", isConnected: false), Input("asleep", isSuspended: true), Input("front"), Input("back")]
        let bench = StoryCameraBench(inputs, chosen: "back")
        XCTAssertFalse(bench.camera.hasVideoInput)
        XCTAssertFalse(bench.start())
        bench.configure()
        XCTAssertTrue(bench.camera.canSwitch)
        XCTAssertEqual(bench.camera.alternateDeviceID, "front")
        XCTAssertTrue(bench.recorder.hasVideoConnection)
        XCTAssertTrue(bench.camera.previewLayer === bench.layer)
        XCTAssertTrue(bench.start())
        XCTAssertTrue(bench.start())
        XCTAssertEqual(bench.sessions.map(\.id), ["back"])

        let asked = StoryCameraBench(inputs, chosen: "back")
        asked.configure(preferred: "front")
        XCTAssertEqual(asked.camera.alternateDeviceID, "back")
        let missing = StoryCameraBench(inputs)
        missing.configure(preferred: "gone")
        XCTAssertFalse(missing.camera.hasVideoInput)
        XCTAssertFalse(missing.recorder.hasVideoConnection)
        XCTAssertFalse(missing.start())
        let first = StoryCameraBench(inputs)
        first.configure()
        first.start()
        XCTAssertEqual(first.sessions.map(\.id), ["front"])
    }

    func testTheSurfaceShowsFramesUntilTheCameraStops() {
        let bench = StoryCameraBench()
        bench.configure()
        bench.start()
        bench.frame()
        XCTAssertEqual(bench.surface.frame?.width, 8)
        bench.queue.sync { bench.camera.stopRunning() }
        XCTAssertNil(bench.surface.frame)
        XCTAssertFalse(bench.camera.isRunning)
        XCTAssertEqual(bench.runtimeErrors, 0)
        XCTAssertTrue(bench.start())
        XCTAssertEqual(bench.sessions.count, 2)
    }

    func testALostCameraIsReportedOnceAndARefusedOneNotAtAll() {
        let bench = StoryCameraBench()
        bench.configure()
        bench.start()
        bench.sessions[0].session.removeDevice()
        XCTAssertFalse(bench.camera.isRunning)
        XCTAssertEqual(bench.runtimeErrors, 1)
        bench.permissions.statuses[.video] = .denied
        XCTAssertFalse(bench.start())
        XCTAssertFalse(bench.camera.isRunning)
        bench.broken = ["front"]
        XCTAssertFalse(bench.start())
        XCTAssertEqual(bench.runtimeErrors, 1)
    }

    func testSwitchingTakesTheNextCameraAndKeepsTheOldOneIfItFails() {
        let bench = StoryCameraBench([Input("front"), Input("back"), Input("desk")])
        bench.configure()
        bench.queue.sync { bench.camera.switchInput() }
        XCTAssertFalse(bench.camera.isRunning)
        bench.start()
        bench.addAudio()
        bench.queue.sync { bench.camera.switchInput() }
        XCTAssertEqual(bench.sessions.map(\.id), ["back", "desk"])
        bench.frame()
        XCTAssertNotNil(bench.surface.frame)
        bench.broken = ["front"]
        bench.queue.sync { bench.camera.switchInput() }
        XCTAssertEqual(bench.sessions.map(\.id), ["back", "desk", "desk"])
        XCTAssertTrue(bench.camera.isRunning)
        XCTAssertEqual(bench.devices.sound.opened.count, 1)
        XCTAssertEqual(bench.microphone?.isStopped, false)
        bench.broken = ["front", "desk"]
        bench.queue.sync { bench.camera.switchInput() }
        XCTAssertFalse(bench.camera.isRunning)
        XCTAssertEqual(bench.runtimeErrors, 1)
        XCTAssertEqual(bench.microphone?.isStopped, true)
    }

    func testAPhotoIsTheNextFrame() {
        let bench = StoryCameraBench()
        var photos: [Data?] = []
        let answered = expectation(description: "photo")
        bench.configure()
        XCTAssertTrue(bench.camera.hasPhotoVideoConnection)
        XCTAssertFalse(bench.camera.hasActivePhotoConnection)
        bench.camera.capturePhoto { photos.append($0) }
        bench.start()
        XCTAssertTrue(bench.camera.hasActivePhotoConnection)
        bench.camera.capturePhoto {
            photos.append($0)
            answered.fulfill()
        }
        bench.camera.capturePhoto { photos.append($0) }
        XCTAssertEqual(photos, [nil, nil])
        bench.frame()
        wait(for: [answered], timeout: 10)
        XCTAssertEqual(photos, [nil, nil, Data([8, 4])])
        bench.camera.capturePhoto { photos.append($0) }
        bench.sessions[0].session.removeDevice()
        XCTAssertEqual(photos.count, 4)
        XCTAssertEqual(photos.last, .some(nil))
    }

    func testAVideoNoteTakesNoPhotosAndListensFromTheStart() {
        let bench = StoryCameraBench()
        bench.configure(recordsVideoNote: true)
        XCTAssertNil(bench.microphone)
        bench.start()
        XCTAssertEqual(bench.microphone?.isStopped, false)
        XCTAssertFalse(bench.camera.hasPhotoVideoConnection)
        var photo: Data?? = nil
        bench.camera.capturePhoto { photo = $0 }
        XCTAssertEqual(photo, .some(nil))
        bench.queue.sync { bench.camera.stopRunning() }
        XCTAssertEqual(bench.microphone?.isStopped, true)
        bench.start()
        XCTAssertEqual(bench.devices.sound.opened.count, 2)
    }

    func testACameraThatIsLostWhileTheMicrophoneOpensLeavesNothingOpen() {
        for recordsVideoNote in [true, false] {
            let bench = StoryCameraBench()
            bench.devices.willOpenMicrophone = { [unowned bench] in bench.sessions[0].session.removeDevice() }
            bench.configure(recordsVideoNote: recordsVideoNote)
            XCTAssertEqual(bench.start(), !recordsVideoNote)
            bench.addAudio()
            XCTAssertFalse(bench.camera.isRunning)
            XCTAssertEqual(bench.runtimeErrors, 1)
            XCTAssertEqual(bench.devices.sound.opened.map(\.isStopped), [true])
            bench.record()
            XCTAssertEqual(bench.results.map(\.url), [nil])
        }
    }

    func testTheMicrophoneStaysClosedWithoutPermissionOrNeed() {
        let bench = StoryCameraBench()
        bench.configure()
        bench.start()
        XCTAssertNil(bench.microphone)
        bench.permissions.statuses[.audio] = .undetermined
        bench.addAudio()
        XCTAssertNil(bench.microphone)
        bench.permissions.statuses[.audio] = .granted
        bench.queue.sync { bench.camera.ensureAudioInput(allowsAudio: false) }
        XCTAssertNil(bench.microphone)
        bench.addAudio()
        bench.addAudio()
        XCTAssertEqual(bench.devices.sound.opened.count, 1)
        let silent = StoryCameraBench()
        silent.configure(allowsAudio: false)
        silent.start()
        silent.addAudio()
        XCTAssertNil(silent.microphone)
    }
}
