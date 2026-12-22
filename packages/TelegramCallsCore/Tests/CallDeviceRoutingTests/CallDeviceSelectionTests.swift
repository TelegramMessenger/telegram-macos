import XCTest
import CallDeviceRouting

final class CallDeviceSelectionTests: XCTestCase {
    private let builtIn = CaptureDeviceCandidate(uniqueID: "BuiltInMicrophoneDevice", isAvailable: true)
    private let usb = CaptureDeviceCandidate(uniqueID: "USBMic", isAvailable: true)
    private let suspendedUsb = CaptureDeviceCandidate(uniqueID: "USBMic", isAvailable: false)

    func testDefaultReplacesAllStaleCopiesAndPreservesOtherDevices() {
        let other = CaptureDeviceCandidate(uniqueID: "Other", isAvailable: true)
        let devices = [other, suspendedUsb, builtIn, suspendedUsb]
        XCTAssertEqual(CallDeviceSelection.defaultFirst(devices, defaultDevice: usb, id: \.uniqueID), [usb, other, builtIn])
        XCTAssertEqual(CallDeviceSelection.defaultFirst(devices, defaultDevice: nil, id: \.uniqueID), devices)
        XCTAssertEqual(CallDeviceSelection.defaultFirst([], defaultDevice: usb, id: \.uniqueID), [])
        XCTAssertEqual(CallDeviceSelection.defaultFirst([other], defaultDevice: usb, id: \.uniqueID), [usb, other])
    }

    func testSimultaneousOutputLossAndRateChange() {
        var tracker = DevicesChangeTracker()
        _ = tracker.update(camera: "cam", input: "mic", output: "usb", sampleIndex: 1)
        let fallback = CallDeviceSelection.resolveOutputDeviceId(selectedId: "usb", available: ["speaker"], defaultId: "speaker")
        let change = tracker.update(camera: "cam", input: "mic", output: fallback, sampleIndex: 2)
        XCTAssertNil(change.camera)
        XCTAssertEqual(change.input, "mic")
        XCTAssertEqual(change.output, "speaker")
        XCTAssertEqual(change.sampleUpdateIndex, 2)
    }

    func testSelectedAvailableMicrophoneWins() {
        XCTAssertEqual(CallDeviceSelection.resolveCaptureDeviceId(selectedId: "USBMic", candidates: [builtIn, usb], defaultId: "BuiltInMicrophoneDevice"), "USBMic")
    }

    func testDefaultUsedWhenNothingSelected() {
        XCTAssertEqual(CallDeviceSelection.resolveCaptureDeviceId(selectedId: nil, candidates: [builtIn, usb], defaultId: "BuiltInMicrophoneDevice"), "BuiltInMicrophoneDevice")
    }

    func testDefaultUsedWhenSelectedMicrophoneUnplugged() {
        XCTAssertEqual(CallDeviceSelection.resolveCaptureDeviceId(selectedId: "USBMic", candidates: [builtIn], defaultId: "BuiltInMicrophoneDevice"), "BuiltInMicrophoneDevice")
    }

    func testDefaultUsedWhenSelectedMicrophoneSuspended() {
        XCTAssertEqual(CallDeviceSelection.resolveCaptureDeviceId(selectedId: "USBMic", candidates: [builtIn, suspendedUsb], defaultId: "BuiltInMicrophoneDevice"), "BuiltInMicrophoneDevice")
    }

    func testNoMicrophoneAtAll() {
        XCTAssertNil(CallDeviceSelection.resolveCaptureDeviceId(selectedId: "USBMic", candidates: [], defaultId: nil))
        XCTAssertNil(CallDeviceSelection.resolveCaptureDeviceId(selectedId: nil, candidates: [], defaultId: nil))
    }

    func testSelectedOutputWinsOnlyWhenPresent() {
        XCTAssertEqual(CallDeviceSelection.resolveOutputDeviceId(selectedId: "Headphones", available: ["Speakers", "Headphones"], defaultId: "Speakers"), "Headphones")
        XCTAssertEqual(CallDeviceSelection.resolveOutputDeviceId(selectedId: "Headphones", available: ["Speakers"], defaultId: "Speakers"), "Speakers")
        XCTAssertEqual(CallDeviceSelection.resolveOutputDeviceId(selectedId: nil, available: ["Speakers", "Headphones"], defaultId: "Speakers"), "Speakers")
        XCTAssertNil(CallDeviceSelection.resolveOutputDeviceId(selectedId: "Headphones", available: [], defaultId: nil))
    }
}

final class DevicesChangeTrackerTests: XCTestCase {
    private func assertUpdate(_ update: DevicesUpdate, camera: String?, input: String?, output: String?, sampleUpdateIndex: Int?, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(update.camera, camera, "camera", file: file, line: line)
        XCTAssertEqual(update.input, input, "input", file: file, line: line)
        XCTAssertEqual(update.output, output, "output", file: file, line: line)
        XCTAssertEqual(update.sampleUpdateIndex, sampleUpdateIndex, "sampleUpdateIndex", file: file, line: line)
    }

    func testFirstUpdateReportsEverything() {
        var tracker = DevicesChangeTracker()
        assertUpdate(tracker.update(camera: "cam", input: "mic", output: "spk", sampleIndex: 0), camera: "cam", input: "mic", output: "spk", sampleUpdateIndex: 0)
    }

    func testRepeatedUpdateReportsNothing() {
        var tracker = DevicesChangeTracker()
        _ = tracker.update(camera: "cam", input: "mic", output: "spk", sampleIndex: 0)
        assertUpdate(tracker.update(camera: "cam", input: "mic", output: "spk", sampleIndex: 0), camera: nil, input: nil, output: nil, sampleUpdateIndex: nil)
    }

    func testMicrophoneSwitchReportsOnlyInput() {
        var tracker = DevicesChangeTracker()
        _ = tracker.update(camera: "cam", input: "mic", output: "spk", sampleIndex: 0)
        assertUpdate(tracker.update(camera: "cam", input: "usb", output: "spk", sampleIndex: 0), camera: nil, input: "usb", output: nil, sampleUpdateIndex: nil)
        assertUpdate(tracker.update(camera: "cam", input: "usb", output: "spk", sampleIndex: 0), camera: nil, input: nil, output: nil, sampleUpdateIndex: nil)
        assertUpdate(tracker.update(camera: "cam", input: "mic", output: "spk", sampleIndex: 0), camera: nil, input: "mic", output: nil, sampleUpdateIndex: nil)
    }

    func testOutputSwitchReportsOnlyOutput() {
        var tracker = DevicesChangeTracker()
        _ = tracker.update(camera: "cam", input: "mic", output: "spk", sampleIndex: 0)
        assertUpdate(tracker.update(camera: "cam", input: "mic", output: "headphones", sampleIndex: 0), camera: nil, input: nil, output: "headphones", sampleUpdateIndex: nil)
    }

    func testCameraSwitchReportsOnlyCamera() {
        var tracker = DevicesChangeTracker()
        _ = tracker.update(camera: "cam", input: "mic", output: "spk", sampleIndex: 0)
        assertUpdate(tracker.update(camera: "external", input: "mic", output: "spk", sampleIndex: 0), camera: "external", input: nil, output: nil, sampleUpdateIndex: nil)
    }

    func testSampleRateChangeReappliesAudioDevices() {
        var tracker = DevicesChangeTracker()
        _ = tracker.update(camera: "cam", input: "mic", output: "spk", sampleIndex: 0)
        assertUpdate(tracker.update(camera: "cam", input: "mic", output: "spk", sampleIndex: 1), camera: nil, input: "mic", output: "spk", sampleUpdateIndex: 1)
        assertUpdate(tracker.update(camera: "cam", input: "mic", output: "spk", sampleIndex: 1), camera: nil, input: nil, output: nil, sampleUpdateIndex: nil)
        assertUpdate(tracker.update(camera: "cam", input: "mic", output: "spk", sampleIndex: 2), camera: nil, input: "mic", output: "spk", sampleUpdateIndex: 2)
    }

    func testMicrophoneRemovedReportsNoSwitch() {
        var tracker = DevicesChangeTracker()
        _ = tracker.update(camera: nil, input: "usb", output: "spk", sampleIndex: 0)
        assertUpdate(tracker.update(camera: nil, input: nil, output: "spk", sampleIndex: 0), camera: nil, input: nil, output: nil, sampleUpdateIndex: nil)
        assertUpdate(tracker.update(camera: nil, input: "usb", output: "spk", sampleIndex: 0), camera: nil, input: "usb", output: nil, sampleUpdateIndex: nil)
    }

    func testUnplugFallsBackToDefaultMicrophoneEndToEnd() {
        var tracker = DevicesChangeTracker()
        let builtIn = CaptureDeviceCandidate(uniqueID: "BuiltIn", isAvailable: true)
        let usb = CaptureDeviceCandidate(uniqueID: "USB", isAvailable: true)
        let plugged = CallDeviceSelection.resolveCaptureDeviceId(selectedId: "USB", candidates: [builtIn, usb], defaultId: "BuiltIn")
        XCTAssertEqual(tracker.update(camera: nil, input: plugged, output: "spk", sampleIndex: 0).input, "USB")
        let unplugged = CallDeviceSelection.resolveCaptureDeviceId(selectedId: "USB", candidates: [builtIn], defaultId: "BuiltIn")
        XCTAssertEqual(tracker.update(camera: nil, input: unplugged, output: "spk", sampleIndex: 0).input, "BuiltIn")
        let replugged = CallDeviceSelection.resolveCaptureDeviceId(selectedId: "USB", candidates: [builtIn, usb], defaultId: "BuiltIn")
        XCTAssertEqual(tracker.update(camera: nil, input: replugged, output: "spk", sampleIndex: 0).input, "USB")
    }
}
