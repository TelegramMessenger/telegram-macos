import Foundation
@testable import PlatformServices
import PlatformTestSupport
import XCTest

final class PortableStoryCameraTests: XCTestCase {
    private typealias Input = StoryCameraBench.Input

    private final class Mic: PlatformMicrophone {
        let sampleRate: Int, stops = Locked(0), send: (PlatformMicrophoneEvent) -> Void
        init(_ sampleRate: Int, _ send: @escaping (PlatformMicrophoneEvent) -> Void) { (self.sampleRate, self.send) = (sampleRate, send) }
        func stop() { stops.change { $0 += 1 } }
    }

    func testTheAskedCameraIsTakenAndElseTheDefaultOne() {
        let inputs = [Input("gone", isConnected: false), Input("asleep", isSuspended: true), Input("front"), Input("back")]
        let bench = StoryCameraBench(inputs, chosen: "back")
        XCTAssertFalse(bench.camera.hasVideoInput)
        XCTAssertFalse(bench.start())
        bench.configure(started: false)
        XCTAssertTrue(bench.camera.canSwitch)
        XCTAssertEqual(bench.camera.alternateDeviceID, "front")
        XCTAssertTrue(bench.recorder.hasVideoConnection)
        XCTAssertTrue(bench.camera.previewLayer === bench.layer)
        XCTAssertTrue(bench.start())
        XCTAssertTrue(bench.start())
        XCTAssertEqual(bench.sessions.map(\.id), ["back"])

        let asked = StoryCameraBench(inputs, chosen: "back").configure(preferred: "front", started: false)
        XCTAssertEqual(asked.camera.alternateDeviceID, "back")
        let missing = StoryCameraBench(inputs).configure(preferred: "gone", started: false)
        XCTAssertFalse(missing.camera.hasVideoInput)
        XCTAssertFalse(missing.recorder.hasVideoConnection)
        XCTAssertFalse(missing.start())
        let first = StoryCameraBench(inputs).configure()
        XCTAssertEqual(first.sessions.map(\.id), ["front"])
    }

    func testTheSurfaceShowsFramesUntilTheCameraStops() {
        let bench = StoryCameraBench().configure()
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
        let bench = StoryCameraBench().configure()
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
        let bench = StoryCameraBench([Input("front"), Input("back"), Input("desk")]).configure(started: false)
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
        let bench = StoryCameraBench().configure(started: false)
        var photos: [Data?] = []
        let answered = expectation(description: "photo")
        XCTAssertTrue(bench.camera.hasPhotoVideoConnection)
        XCTAssertFalse(bench.camera.hasActivePhotoConnection)
        bench.camera.capturePhoto { photos.append($0) }
        bench.start()
        XCTAssertTrue(bench.camera.hasActivePhotoConnection)
        bench.camera.capturePhoto { photos.append($0); answered.fulfill() }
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
        let bench = StoryCameraBench().configure(recordsVideoNote: true, started: false)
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
            bench.devices.openMicrophone = { [unowned bench] _ in bench.sessions[0].session.removeDevice(); return nil }
            bench.configure(recordsVideoNote: recordsVideoNote, started: false)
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
        let bench = StoryCameraBench().configure()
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
        let silent = StoryCameraBench().configure(allowsAudio: false)
        silent.addAudio()
        XCTAssertNil(silent.microphone)
    }

    private enum FirstOpen { case losesInput, returnsBeforeReplacement, returnsAfterReplacement }

    private func checkMicrophone(_ first: FirstOpen) {
        let devices = StoryCameraBench.Devices([]), feed = PortableCameraFeed(devices: devices, now: { 0 })
        let events = Locked<[String]>([]), mics = Locked<[Mic]>([])
        let entered = DispatchSemaphore(value: 0), release = DispatchSemaphore(value: 0), done = DispatchSemaphore(value: 0)
        func waitFor(_ signal: DispatchSemaphore) { XCTAssertEqual(signal.wait(timeout: .now() + 5), .success) }
        func finishFirst() {
            release.signal()
            waitFor(done)
            XCTAssertEqual(mics.value.first?.stops.value, 1)
        }
        devices.openMicrophone = { [unowned feed] send in
            let mic = Mic(mics.value.isEmpty ? 48000 : 44100, send)
            mics.add(mic)
            if mics.value.count == 1 {
                if first == .losesInput { send(.lost); send(.sound([1, 2])) }
                else { entered.signal(); waitFor(release) }
            } else if first == .returnsBeforeReplacement {
                finishFirst()
                XCTAssertNil(feed.soundRate)
            }
            return mic
        }
        feed.connect(on: DispatchQueue(label: "PortableCameraFeed"), hearsSound: true) { event in
            if case .silent = event { events.add("silent") } else if case .sound = event { events.add("sound") }
        }
        feed.start()
        if first == .losesInput {
            feed.addSound()
            XCTAssertEqual(mics.value.map { $0.stops.value }, [1])
            XCTAssertEqual(events.value, ["silent"])
            XCTAssertNil(feed.soundRate)
            feed.addSound()
        } else {
            DispatchQueue.global().async { feed.addSound(); done.signal() }
            waitFor(entered)
            feed.stop()
            feed.start()
            XCTAssertEqual(feed.soundRate, 44100)
            XCTAssertEqual(mics.value.last?.stops.value, 0)
            if first == .returnsAfterReplacement { finishFirst() }
        }
        let expected = first == .losesInput ? ["silent"] : []
        guard mics.value.count == 2 else { return XCTFail("Expected two microphone starts") }
        let old = mics.value[0], active = mics.value[1]
        XCTAssertEqual(feed.soundRate, 44100)
        old.send(.sound([1, 2]))
        old.send(.lost)
        XCTAssertEqual(feed.soundRate, 44100)
        XCTAssertEqual(events.value, expected)
        XCTAssertEqual(active.stops.value, 0)
        active.send(.sound([3, 4]))
        active.send(.lost)
        XCTAssertNil(feed.soundRate)
        XCTAssertEqual(events.value, expected + ["sound", "silent"])
    }

    func testSynchronousLostDuringStartStopsDeadMicrophoneAndAllowsRetry() { checkMicrophone(.losesInput) }
    func testDelayedOldMicrophoneDoesNotOverwriteNewRunMicrophoneOrEmitLateEvents() { checkMicrophone(.returnsAfterReplacement) }
    func testDelayedOldMicrophoneDoesNotClaimEmptySlotOfNewRun() { checkMicrophone(.returnsBeforeReplacement) }
}
