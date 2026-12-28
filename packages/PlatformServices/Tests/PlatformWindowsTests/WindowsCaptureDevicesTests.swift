import Foundation
import PlatformServices
import PlatformWindows
import XCTest

final class WindowsCaptureDevicesTests: XCTestCase {
    private final class FakeSource: WindowsCaptureSource {
        private let lock = NSLock()
        private var listed: [WindowsAudioFlow: [WindowsAudioEndpoint]] = [:]
        private var chosen: [WindowsAudioFlow: String] = [:]
        private var webcams: [WindowsCamera] = []
        private var rates: [String: UInt32] = [:]
        private var handler: (() -> Void)?

        var isObserved: Bool { lock.withLock { handler != nil } }
        func set(_ flow: WindowsAudioFlow, _ endpoints: [WindowsAudioEndpoint]) { lock.withLock { listed[flow] = endpoints } }
        func choose(_ flow: WindowsAudioFlow, _ id: String?) { lock.withLock { chosen[flow] = id } }
        func setCameras(_ cameras: [WindowsCamera]) { lock.withLock { webcams = cameras } }
        func setSampleRate(_ rate: UInt32?, for outputID: String) { lock.withLock { rates[outputID] = rate } }
        func change() { lock.withLock { handler }?() }

        func audioEndpoints(_ flow: WindowsAudioFlow) -> [WindowsAudioEndpoint] { lock.withLock { listed[flow] ?? [] } }
        func endpointsForCalls(_ flow: WindowsAudioFlow) -> (endpoints: [WindowsAudioEndpoint], preferredID: String?) { lock.withLock { (listed[flow] ?? [], chosen[flow]) } }
        func cameras() -> [WindowsCamera] { lock.withLock { webcams } }
        func sampleRate(of outputID: String) -> UInt32? { lock.withLock { rates[outputID] } }
        func observeDeviceChanges(_ handler: @escaping () -> Void) -> PlatformObservation {
            lock.withLock { self.handler = handler }
            return PlatformBlockObservation { [weak self] in self?.lock.withLock { self?.handler = nil } }
        }
    }

    private let source = FakeSource()
    private lazy var devices = WindowsCaptureDevices(source: source)
    private let headset = WindowsAudioEndpoint(id: "{0.0.1.00000000}.{a1}", name: "Microphone (Headset)", state: 1)
    private let webcam = WindowsAudioEndpoint(id: "{0.0.1.00000000}.{a2}", name: "Microphone (Webcam)", state: 1)
    private let speakers = WindowsAudioEndpoint(id: "{0.0.0.00000000}.{b1}", name: "Speakers", state: 1)
    private let monitor = WindowsAudioEndpoint(id: "{0.0.0.00000000}.{b2}", name: "Monitor", state: 1)

    func testWithoutDevicesTheListsAreEmpty() {
        source.choose(.capture, headset.id)
        source.choose(.render, speakers.id)
        XCTAssertTrue(devices.cameras(includingMuxed: true).isEmpty)
        XCTAssertTrue(devices.microphones.isEmpty)
        XCTAssertNil(devices.defaultCamera)
        XCTAssertNil(devices.defaultMicrophone)
        XCTAssertEqual(devices.audioOutputs, [])
        XCTAssertEqual(devices.defaultAudioOutputID, "")
    }

    func testOnlyActiveEndpointsAreListed() {
        let states: [UInt32] = [2, 4, 8, 0x1000_0001, 0x1000_0004, 0x2000_0004, 0]
        let inactive = states.map { WindowsAudioEndpoint(id: "{\($0)}", name: "Line In", state: $0) }
        source.set(.capture, inactive + [headset])
        source.set(.render, inactive + [speakers])
        XCTAssertEqual(devices.microphones.map(\.uniqueID), [headset.id])
        XCTAssertEqual(devices.microphones.map(\.localizedName), ["Microphone (Headset)"])
        XCTAssertEqual(devices.audioOutputs.map(\.uniqueID), [speakers.id])
        XCTAssertEqual(devices.audioOutputs.map(\.localizedName), ["Speakers"])
        XCTAssertFalse(devices.microphones.contains { $0.capturesVideo || $0.capturesMuxedMedia || $0.isSuspended || !$0.isConnected })
    }

    func testTheChoiceForCallsIsTheDefault() {
        source.set(.capture, [headset, webcam])
        source.set(.render, [speakers, monitor])
        XCTAssertEqual(devices.defaultMicrophone?.uniqueID, headset.id)
        XCTAssertEqual(devices.defaultAudioOutputID, speakers.id)
        source.choose(.capture, webcam.id)
        source.choose(.render, monitor.id)
        XCTAssertEqual(devices.defaultMicrophone?.uniqueID, webcam.id)
        XCTAssertEqual(devices.defaultAudioOutputID, monitor.id)
        source.choose(.capture, "{gone}")
        source.choose(.render, "{gone}")
        XCTAssertEqual(devices.defaultMicrophone?.uniqueID, headset.id)
        XCTAssertEqual(devices.defaultAudioOutputID, speakers.id)
    }

    func testDevicesWithTheSameNameStaySeparate() {
        let twin = WindowsAudioEndpoint(id: monitor.id, name: speakers.name, state: 1), nameless = WindowsAudioEndpoint(id: "{b3}", name: "", state: 1)
        source.set(.render, [speakers, twin, speakers, nameless, WindowsAudioEndpoint(id: "", name: "Nothing", state: 1)])
        XCTAssertEqual(devices.audioOutputs.map(\.uniqueID), [speakers.id, monitor.id, "{b3}"])
        XCTAssertEqual(devices.audioOutputs.map(\.localizedName), ["Speakers", "Speakers", "{b3}"])
        XCTAssertEqual(Set(devices.audioOutputs.map(\.id)).count, 3)
        let before = devices.audioOutputs[1].id
        source.set(.render, [twin])
        XCTAssertEqual(devices.audioOutputs.map(\.id), [before])
        source.set(.render, [WindowsAudioEndpoint(id: "a", name: "A", state: 1)])
        XCTAssertEqual(devices.audioOutputs.map(\.id), [0xE40C_292C])
    }

    func testACameraIsListedOnce() throws {
        let port = #"\\?\usb#vid_046d&pid_082d&mi_00#6&1a2b3c&0&0000"#, other = #"\\?\usb#vid_046d&pid_082d&mi_00#6&4d5e6f&0&0000"#
        source.setCameras([
            WindowsCamera(link: port + #"#{e5323777-f976-4f5b-9b55-b94699c46e44}\global"#, name: "HD Webcam"),
            WindowsCamera(link: port.uppercased() + #"#{65E8773D-8F56-11D0-A3B9-00A0C9223196}\GLOBAL"#, name: "HD Webcam"),
            WindowsCamera(link: other + #"#{e5323777-f976-4f5b-9b55-b94699c46e44}\global"#, name: "HD Webcam"),
        ])
        XCTAssertEqual(devices.cameras(includingMuxed: true).map(\.uniqueID), [port, other])
        XCTAssertEqual(devices.cameras(includingMuxed: false).map(\.localizedName), ["HD Webcam", "HD Webcam"])
        let camera = try XCTUnwrap(devices.defaultCamera)
        XCTAssertEqual(camera.uniqueID, port)
        XCTAssertTrue(camera.capturesVideo && camera.isConnected)
        XCTAssertFalse(camera.isSuspended || camera.capturesMuxedMedia)
    }

    func testObserversHearOnlyAboutChanges() {
        source.set(.capture, [headset, webcam])
        source.set(.render, [speakers, monitor])
        let queue = DispatchQueue(label: "devices"), changed = DispatchSemaphore(value: 0)
        let observation = devices.observeChanges(on: queue) {
            dispatchPrecondition(condition: .onQueue(queue))
            changed.signal()
        }
        func reports(after change: () -> Void) -> Bool {
            change()
            source.change()
            return changed.wait(timeout: .now() + 0.3) == .success
        }
        XCTAssertFalse(reports {})
        XCTAssertFalse(reports { source.choose(.capture, headset.id) })
        XCTAssertTrue(reports { source.choose(.capture, webcam.id) })
        XCTAssertTrue(reports { source.choose(.render, monitor.id) })
        XCTAssertTrue(reports { source.setCameras([WindowsCamera(link: "camera", name: "Camera")]) })
        XCTAssertTrue(reports { source.set(.capture, [webcam]) })
        XCTAssertTrue(reports { source.set(.render, [monitor]) })
        XCTAssertFalse(reports {})
        XCTAssertTrue(source.isObserved)
        observation.cancel()
        XCTAssertFalse(source.isObserved)
        XCTAssertFalse(reports { source.set(.render, []) })
    }

    func testTheFirstChangeIsReported() {
        source.set(.capture, [headset])
        let changed = expectation(description: "changed"), queue = DispatchQueue(label: "devices")
        let observation = devices.observeChanges(on: queue) { changed.fulfill() }
        queue.asyncAfter(deadline: .now() + 0.2) { [source] in
            source.set(.capture, [])
            source.change()
        }
        wait(for: [changed], timeout: 5)
        observation.cancel()
    }

    func testObserveSampleRatesFiresOnlyWhenWatchedRatesChange() {
        source.set(.render, [speakers, monitor])
        source.setSampleRate(44_100, for: speakers.id)
        source.setSampleRate(48_000, for: monitor.id)

        let empty = devices.observeSampleRates(of: []) { XCTFail("should not fire for empty output list") }
        XCTAssertFalse(source.isObserved)
        empty.cancel()

        let watched = devices.audioOutputs.filter { $0.uniqueID == speakers.id }
        let changed = DispatchSemaphore(value: 0)
        let observation = devices.observeSampleRates(of: watched) { changed.signal() }
        func reports(after change: () -> Void) -> Bool {
            change()
            source.change()
            return changed.wait(timeout: .now() + 0.3) == .success
        }
        XCTAssertFalse(reports {})
        XCTAssertFalse(reports { source.setSampleRate(96_000, for: monitor.id) })
        XCTAssertTrue(reports { source.setSampleRate(48_000, for: speakers.id) })
        XCTAssertFalse(reports {})
        XCTAssertTrue(source.isObserved)
        observation.cancel()
        XCTAssertFalse(source.isObserved)
        XCTAssertFalse(reports { source.setSampleRate(96_000, for: speakers.id) })
    }
}
