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

    private final class Gate {
        let entered = DispatchSemaphore(value: 0), release = DispatchSemaphore(value: 0), done = DispatchSemaphore(value: 0)
        func hold() { entered.signal(); release.wait() }
        func wait(_ semaphore: DispatchSemaphore) { XCTAssertEqual(semaphore.wait(timeout: .now() + 5), .success) }
    }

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

        let asked = StoryCameraBench.running(inputs, chosen: "back", preferred: "front", started: false)
        XCTAssertEqual(asked.camera.alternateDeviceID, "back")
        let missing = StoryCameraBench.running(inputs, preferred: "gone", started: false)
        XCTAssertFalse(missing.camera.hasVideoInput)
        XCTAssertFalse(missing.recorder.hasVideoConnection)
        XCTAssertFalse(missing.start())
        let first = StoryCameraBench.running(inputs)
        XCTAssertEqual(first.sessions.map(\.id), ["front"])
    }

    func testTheSurfaceShowsFramesUntilTheCameraStops() {
        let bench = StoryCameraBench.running()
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
        let bench = StoryCameraBench.running()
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
        let bench = StoryCameraBench.running([Input("front"), Input("back"), Input("desk")], started: false)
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
        let bench = StoryCameraBench.running(started: false)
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
        let bench = StoryCameraBench.running(recordsVideoNote: true, started: false)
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
        let bench = StoryCameraBench.running()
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
        let silent = StoryCameraBench.running(allowsAudio: false)
        silent.addAudio()
        XCTAssertNil(silent.microphone)
    }

    private func runFeed(_ label: String, onOpen: @escaping (Int, Mic) -> Void, body: (PortableCameraFeed, StoryCameraBench.Devices, Locked<[String]>, Locked<[Mic]>) -> Void) {
        let events = Locked<[String]>([]), mics = Locked<[Mic]>([]), devices = StoryCameraBench.Devices([])
        devices.openMicrophone = { index, handler in
            let mic = Mic(index == 1 ? 48000 : 44100, handler)
            mics.add(mic)
            onOpen(index, mic)
            return mic
        }
        let feed = PortableCameraFeed(devices: devices, now: { 0 })
        feed.connect(on: DispatchQueue(label: "PortableCameraFeed.\(label)"), hearsSound: true) { event in
            if case .silent = event { events.add("silent") } else if case .sound = event { events.add("sound") }
        }
        body(feed, devices, events, mics)
    }

    private func finishMic(_ feed: PortableCameraFeed, _ mic: Mic, _ events: Locked<[String]>, _ expected: [String]) {
        XCTAssertEqual(mic.stops.value, 0)
        mic.send(.sound([3, 4]))
        mic.send(.lost)
        XCTAssertNil(feed.soundRate)
        XCTAssertEqual(events.value, expected)
    }

    func testSynchronousLostDuringStartStopsDeadMicrophoneAndAllowsRetry() {
        runFeed("syncLost", onOpen: { index, mic in if index == 1 { mic.send(.lost); mic.send(.sound([1, 2])) } }) { feed, devices, events, mics in
            feed.start()
            feed.addSound()
            XCTAssertEqual(devices.starts.value, 1)
            XCTAssertEqual(events.value, ["silent"])
            XCTAssertNil(feed.soundRate)
            XCTAssertEqual(mics.value[0].stops.value, 1)
            feed.addSound()
            XCTAssertEqual(devices.starts.value, 2)
            XCTAssertEqual(feed.soundRate, 44100)
            finishMic(feed, mics.value[1], events, ["silent", "sound", "silent"])
        }
    }

    private func assertDelayedOldMicrophoneIsIgnored(blockSecondStart: Bool, label: String) {
        let firstGate = Gate(), secondGate = Gate()
        runFeed(label, onOpen: { index, _ in if index == 1 { firstGate.hold() } else if blockSecondStart { secondGate.hold() } }) { feed, _, events, mics in
            feed.start()
            DispatchQueue.global().async { feed.addSound(); firstGate.done.signal() }
            firstGate.wait(firstGate.entered)
            feed.stop()
            if blockSecondStart {
                DispatchQueue.global().async { feed.start(); secondGate.done.signal() }
                secondGate.wait(secondGate.entered)
            } else {
                feed.start()
                XCTAssertEqual(feed.soundRate, 44100)
                XCTAssertEqual(mics.value[1].stops.value, 0)
            }
            firstGate.release.signal()
            firstGate.wait(firstGate.done)
            XCTAssertEqual(mics.value[0].stops.value, 1)
            if blockSecondStart {
                XCTAssertNil(feed.soundRate)
                secondGate.release.signal()
                secondGate.wait(secondGate.done)
            }
            XCTAssertEqual(feed.soundRate, 44100)
            mics.value[0].send(.sound([1, 2]))
            mics.value[0].send(.lost)
            XCTAssertEqual(feed.soundRate, 44100)
            XCTAssertEqual(events.value, [])
            finishMic(feed, mics.value[1], events, ["sound", "silent"])
        }
    }

    func testDelayedOldMicrophoneDoesNotOverwriteNewRunMicrophoneOrEmitLateEvents() { assertDelayedOldMicrophoneIsIgnored(blockSecondStart: false, label: "restart") }
    func testDelayedOldMicrophoneDoesNotClaimEmptySlotOfNewRun() { assertDelayedOldMicrophoneIsIgnored(blockSecondStart: true, label: "emptySlot") }
}
