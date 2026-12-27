import Testing
import CallDeviceRouting

struct CallDeviceSelectionTests {
    private let builtIn = CaptureDeviceCandidate(uniqueID: "BuiltInMicrophoneDevice", isAvailable: true)
    private let usb = CaptureDeviceCandidate(uniqueID: "USBMic", isAvailable: true)
    private let suspendedUsb = CaptureDeviceCandidate(uniqueID: "USBMic", isAvailable: false)

    @Test func defaultReplacesAllStaleCopiesAndPreservesOtherDevices() {
        let other = CaptureDeviceCandidate(uniqueID: "Other", isAvailable: true)
        let devices = [other, suspendedUsb, builtIn, suspendedUsb]
        #expect(CallDeviceSelection.defaultFirst(devices, defaultDevice: usb, id: \.uniqueID) == [usb, other, builtIn])
        #expect(CallDeviceSelection.defaultFirst(devices, defaultDevice: nil, id: \.uniqueID) == devices)
        #expect(CallDeviceSelection.defaultFirst([], defaultDevice: usb, id: \.uniqueID) == [])
        #expect(CallDeviceSelection.defaultFirst([other], defaultDevice: usb, id: \.uniqueID) == [usb, other])
    }

    private func microphone(_ selected: String?, among devices: [CaptureDeviceCandidate]) -> String? {
        CallDeviceSelection.resolveCaptureDeviceId(selectedId: selected, candidates: devices, defaultId: builtIn.uniqueID)
    }

    @Test func availableSelectionOverridesDefault() {
        #expect(microphone(usb.uniqueID, among: [builtIn, usb]) == usb.uniqueID)
        #expect(microphone(nil, among: [builtIn, usb]) == builtIn.uniqueID)
    }

    @Test func unpluggedMicrophoneFallsBackToDefault() {
        #expect(microphone(usb.uniqueID, among: [builtIn]) == builtIn.uniqueID)
    }

    @Test func suspendedMicrophoneFallsBackToDefault() {
        #expect(microphone(usb.uniqueID, among: [builtIn, suspendedUsb]) == builtIn.uniqueID)
    }

    @Test func savedMicrophoneRecoversAfterSuspensionAndReconnection() {
        var tracker = DevicesChangeTracker()
        func update(_ devices: [CaptureDeviceCandidate]) -> DevicesUpdate {
            tracker.update(camera: "cam", input: microphone(usb.uniqueID, among: devices), output: "spk", sampleIndex: 0)
        }

        expectUpdate(update([builtIn, usb]), camera: "cam", input: usb.uniqueID, output: "spk", sampleUpdateIndex: 0)
        expectUpdate(update([builtIn, suspendedUsb]), input: builtIn.uniqueID)
        expectUpdate(update([builtIn, usb]), input: usb.uniqueID)
        expectUpdate(update([builtIn, suspendedUsb]), input: builtIn.uniqueID)
        expectUpdate(update([builtIn]))
        expectUpdate(update([builtIn, usb]), input: usb.uniqueID)
        expectUpdate(update([builtIn]), input: builtIn.uniqueID)
        expectUpdate(update([builtIn, usb]), input: usb.uniqueID)
    }

    @Test func theSystemDecidesWhenItNamesNoDefault() {
        let resolve = CallDeviceSelection.resolveCaptureDeviceId
        #expect(resolve(nil, [usb], nil) == "")
        #expect(resolve(usb.uniqueID, [usb], nil) == usb.uniqueID)
        #expect(resolve(usb.uniqueID, [builtIn], nil) == "")
    }

    @Test func noMicrophoneAtAll() {
        #expect(CallDeviceSelection.resolveCaptureDeviceId(selectedId: usb.uniqueID, candidates: [], defaultId: nil) == nil)
        #expect(CallDeviceSelection.resolveCaptureDeviceId(selectedId: nil, candidates: [], defaultId: nil) == nil)
    }

    @Test func selectedOutputWinsOnlyWhenPresent() {
        let resolve = CallDeviceSelection.resolveOutputDeviceId
        #expect(resolve("Headphones", ["Speakers", "Headphones"], "Speakers") == "Headphones")
        #expect(resolve("Headphones", ["Speakers"], "Speakers") == "Speakers")
        #expect(resolve(nil, ["Speakers", "Headphones"], "Speakers") == "Speakers")
        #expect(resolve("Headphones", [], nil) == nil)
    }
}

private func expectUpdate(_ update: DevicesUpdate, camera: String? = nil, input: String? = nil,
                          output: String? = nil, sampleUpdateIndex: Int? = nil, sourceLocation: SourceLocation = #_sourceLocation) {
    #expect(update.camera == camera, sourceLocation: sourceLocation)
    #expect(update.input == input, sourceLocation: sourceLocation)
    #expect(update.output == output, sourceLocation: sourceLocation)
    #expect(update.sampleUpdateIndex == sampleUpdateIndex, sourceLocation: sourceLocation)
}

struct DevicesChangeTrackerTests {
    @Test func simultaneousOutputLossAndRateChange() {
        var tracker = DevicesChangeTracker()
        _ = tracker.update(camera: "cam", input: "mic", output: "usb", sampleIndex: 1)
        let fallback = CallDeviceSelection.resolveOutputDeviceId(selectedId: "usb", available: ["speaker"], defaultId: "speaker")
        let change = tracker.update(camera: "cam", input: "mic", output: fallback, sampleIndex: 2)
        expectUpdate(change, input: "mic", output: "speaker", sampleUpdateIndex: 2)
    }

    @Test func firstUpdateReportsEverythingOnce() {
        var tracker = DevicesChangeTracker()
        let first = tracker.update(camera: "cam", input: "mic", output: "spk", sampleIndex: 0)
        expectUpdate(first, camera: "cam", input: "mic", output: "spk", sampleUpdateIndex: 0)
        expectUpdate(tracker.update(camera: "cam", input: "mic", output: "spk", sampleIndex: 0))
    }

    @Test func microphoneSwitchReportsOnlyInput() {
        var tracker = DevicesChangeTracker()
        _ = tracker.update(camera: "cam", input: "mic", output: "spk", sampleIndex: 0)
        expectUpdate(tracker.update(camera: "cam", input: "usb", output: "spk", sampleIndex: 0), input: "usb")
        expectUpdate(tracker.update(camera: "cam", input: "usb", output: "spk", sampleIndex: 0))
        expectUpdate(tracker.update(camera: "cam", input: "mic", output: "spk", sampleIndex: 0), input: "mic")
    }

    @Test func outputSwitchReportsOnlyOutput() {
        var tracker = DevicesChangeTracker()
        _ = tracker.update(camera: "cam", input: "mic", output: "spk", sampleIndex: 0)
        expectUpdate(tracker.update(camera: "cam", input: "mic", output: "headphones", sampleIndex: 0), output: "headphones")
    }

    @Test func cameraSwitchReportsOnlyCamera() {
        var tracker = DevicesChangeTracker()
        _ = tracker.update(camera: "cam", input: "mic", output: "spk", sampleIndex: 0)
        expectUpdate(tracker.update(camera: "external", input: "mic", output: "spk", sampleIndex: 0), camera: "external")
    }

    @Test func sampleRateChangeReappliesAudioDevices() {
        var tracker = DevicesChangeTracker()
        _ = tracker.update(camera: "cam", input: "mic", output: "spk", sampleIndex: 0)
        expectUpdate(tracker.update(camera: "cam", input: "mic", output: "spk", sampleIndex: 1), input: "mic", output: "spk", sampleUpdateIndex: 1)
        expectUpdate(tracker.update(camera: "cam", input: "mic", output: "spk", sampleIndex: 1))
        expectUpdate(tracker.update(camera: "cam", input: "mic", output: "spk", sampleIndex: 2), input: "mic", output: "spk", sampleUpdateIndex: 2)
    }

    @Test func microphoneRemovedReportsNoSwitch() {
        var tracker = DevicesChangeTracker()
        _ = tracker.update(camera: nil, input: "usb", output: "spk", sampleIndex: 0)
        expectUpdate(tracker.update(camera: nil, input: nil, output: "spk", sampleIndex: 0))
        expectUpdate(tracker.update(camera: nil, input: "usb", output: "spk", sampleIndex: 0), input: "usb")
    }
}
