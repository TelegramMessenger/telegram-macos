#if !os(Windows)
import Foundation
import PlatformLinux
import PlatformServices
import XCTest

final class LinuxCaptureDevicesTests: XCTestCase {
    private var root = URL(fileURLWithPath: "/")
    private var devices: LinuxCaptureDevices { LinuxCaptureDevices(root: root, interval: 0.02) }
    private let usb = "sys/devices/pci0000:00/0000:00:14.0/usb1"

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root.appendingPathComponent("sys/class/video4linux"), withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try FileManager.default.removeItem(at: root) }

    private func write(_ text: String, to path: String) throws {
        let file = root.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: file, options: .atomic)
    }

    private func addNode(_ number: Int, _ name: String, at device: String, index: Int = 0, capabilities: String? = nil) throws {
        let node = "\(device)/video4linux/video\(number)"
        for (file, text) in [("name", name), ("index", "\(index)"), ("dev", "81:\(number)")] { try write(text + "\n", to: "\(node)/\(file)") }
        if let capabilities { try write("S:v4l/by-id/camera\nE:ID_V4L_CAPABILITIES=\(capabilities)\nE:ID_BUS=usb\n", to: "run/udev/data/c81:\(number)") }
        try FileManager.default.createSymbolicLink(atPath: root.appendingPathComponent("sys/class/video4linux/video\(number)").path, withDestinationPath: "../../../\(node)")
    }

    private func addSound(cards: String, pcm: String) throws {
        try write(cards, to: "proc/asound/cards")
        try write(pcm, to: "proc/asound/pcm")
    }

    private func addLaptopAndWebcam() throws {
        try addSound(cards: """
         0 [PCH            ]: HDA-Intel - HDA Intel PCH
                              HDA Intel PCH at 0xf7210000 irq 130
         1 [C920           ]: USB-Audio - HD Pro Webcam C920
                              HD Pro Webcam C920 at usb-0000:00:14.0-2, high speed

        """, pcm: """
        00-00: ALC269VC Analog : ALC269VC Analog : playback 1 : capture 1
        00-03: HDMI 0 : LG Monitor : playback 1
        00-07: HDMI 1 :  : playback 1
        01-00: USB Audio : USB Audio : capture 1

        """)
    }

    private var cameras: [String] { devices.cameras(includingMuxed: true).map { "\($0.uniqueID) = \($0.localizedName)" } }

    private final class Surface: PlatformVideoSurface {
        var frame: PlatformVideoFrame?
        func show(_ frame: PlatformVideoFrame) { self.frame = frame }
        func clear() { frame = nil }
    }

    private final class Host: LinuxCameraHost {
        var opened = [String]()
        var selected = [UInt32?]()
        var nodes = [UInt32]()
        var failure: PlatformCameraFailure?
        var useV4L2 = false
        var send: ((PlatformCameraEvent) -> Void)?
        var closed = 0

        func openPipeWireCamera(uniqueID: String, videoNode: UInt32?, receive: @escaping (PlatformCameraEvent) -> Void) -> LinuxCameraConnection {
            opened.append(uniqueID)
            selected.append(videoNode)
            if let failure { return .failed(failure) }
            if useV4L2 { return .useV4L2 }
            send = receive
            return .connected(PlatformBlockObservation { [weak self] in self?.closed += 1 })
        }

        func openV4L2Camera(node: UInt32, receive: @escaping (PlatformCameraEvent) -> Void) -> PlatformObservation? {
            nodes.append(node)
            send = receive
            return PlatformBlockObservation { [weak self] in self?.closed += 1 }
        }
    }

    func testPipeWireForwardsTheSelectedCameraAndNeverRetriesARefusalViaV4L2() throws {
        let id = "\(usb)/camera"
        try addNode(2, "Webcam", at: id)
        let host = Host(), permissions = HeadlessCapturePermissions()
        let session = devices.makeCameraSession(uniqueID: id, permissions: permissions, host: host)
        var events: [PlatformCameraEvent] = []
        session.start { events.append($0) }
        XCTAssertTrue(host.opened.isEmpty)
        permissions.statuses[.video] = .granted
        host.failure = .permissionDenied
        session.start { events.append($0) }
        XCTAssertEqual(host.opened, [id])
        XCTAssertEqual(host.selected, [2])
        XCTAssertTrue(host.nodes.isEmpty)
        XCTAssertEqual(events, [.failed(.permissionDenied), .failed(.permissionDenied)])
        host.failure = nil
        session.start { events.append($0) }
        let frame = try XCTUnwrap(PlatformVideoFrame(width: 2, height: 1, look: .init(turn: .quarter), planes: [21, 22, 90, 100]))
        host.send?(.frame(frame, timestampNanoseconds: 44))
        host.send?(.failed(.deviceRemoved))
        host.send?(.frame(frame, timestampNanoseconds: 55))
        XCTAssertEqual(Array(events.dropFirst(2)), [.frame(frame, timestampNanoseconds: 44), .failed(.deviceRemoved)])
        XCTAssertEqual(host.closed, 1)
        XCTAssertTrue(host.nodes.isEmpty)
    }

    func testV4L2ResolvesTheCaptureNodeAtStartAndNeverUsesAnArbitraryPath() throws {
        let id = "\(usb)/camera"
        try addNode(3, "Camera", at: id, index: 1)
        try addNode(8, "Camera", at: id)
        let host = Host(), permissions = HeadlessCapturePermissions(statuses: [.video: .granted])
        host.useV4L2 = true
        let session = devices.makeCameraSession(uniqueID: id, permissions: permissions, host: host)
        try FileManager.default.removeItem(at: root.appendingPathComponent("sys/class/video4linux/video8"))
        var events: [PlatformCameraEvent] = []
        session.start { events.append($0) }
        XCTAssertTrue(host.nodes.isEmpty)
        try addNode(10, "Camera", at: id)
        session.start { events.append($0) }
        XCTAssertEqual(host.nodes, [10])
        let frame = try XCTUnwrap(PlatformVideoFrame(width: 1, height: 1, planes: [1, 2, 3]))
        host.send?(.frame(frame, timestampNanoseconds: 0))
        session.stop()
        let other = devices.makeCameraSession(uniqueID: "/dev/video10", permissions: permissions, host: host)
        other.start { events.append($0) }
        XCTAssertEqual(events, [.failed(.deviceRemoved), .frame(frame, timestampNanoseconds: 0), .failed(.deviceRemoved)])
        XCTAssertEqual(host.nodes, [10])
        XCTAssertEqual(host.selected, [nil, 10, nil])
        XCTAssertEqual(host.closed, 1)
    }

    func testThePreviewOfACameraRunsOnItsNodeWhileItIsShown() throws {
        let id = "\(usb)/camera", host = Host(), devices = devices, previous = Platform.current, surface = Surface()
        try addNode(4, "Webcam", at: id)
        host.useV4L2 = true
        Platform.install(Platform.headless(capturePermissions: HeadlessCapturePermissions(statuses: [.video: .granted]), captureDevices: devices,
                                           cameraSession: { devices.makeCameraSession(uniqueID: $0, permissions: $1, host: host) }))
        Platform.makeCameraSurface = { surface }
        defer {
            Platform.makeCameraSurface = nil
            Platform.install(previous)
        }
        XCTAssertNil(devices.cameraPreview(uniqueID: "/dev/video4", mirrored: true, fills: true))
        let preview = try XCTUnwrap(devices.cameraPreview(uniqueID: id, mirrored: nil, fills: true))
        XCTAssertTrue(host.nodes.isEmpty)
        preview.setRunning(true)
        XCTAssertEqual(host.nodes, [4])
        host.send?(.frame(try XCTUnwrap(PlatformVideoFrame(width: 2, height: 1, planes: [21, 22, 90, 100])), timestampNanoseconds: 44))
        XCTAssertEqual(surface.frame?.planes, [22, 21, 90, 100])
        preview.setRunning(false)
        XCTAssertEqual(host.closed, 1)
        XCTAssertNil(surface.frame)
    }

    func testWithoutDevicesTheListsAreEmpty() throws {
        for folder in [root, root.appendingPathComponent("missing")] {
            let devices = LinuxCaptureDevices(root: folder)
            XCTAssertTrue(devices.cameras(includingMuxed: true).isEmpty)
            XCTAssertTrue(devices.microphones.isEmpty)
            XCTAssertNil(devices.defaultCamera)
            XCTAssertNil(devices.defaultMicrophone)
            XCTAssertEqual(devices.audioOutputs, [])
            XCTAssertEqual(devices.defaultAudioOutputID, "")
        }
    }

    func testCamerasOfTheSameModelStaySeparate() throws {
        try addNode(10, "HD Webcam: HD Webcam", at: "\(usb)/1-3/1-3:1.0")
        try addNode(2, "HD Webcam: HD Webcam", at: "\(usb)/1-2/1-2:1.0")
        XCTAssertEqual(cameras, ["\(usb)/1-2/1-2:1.0 = HD Webcam", "\(usb)/1-3/1-3:1.0 = HD Webcam"])
        XCTAssertEqual(devices.defaultCamera?.uniqueID, "\(usb)/1-2/1-2:1.0")
        let camera = try XCTUnwrap(devices.defaultCamera)
        XCTAssertTrue(camera.capturesVideo && camera.isConnected)
        XCTAssertFalse(camera.isSuspended || camera.capturesMuxedMedia)
    }

    func testMetadataNodesAreNotListed() throws {
        try addNode(0, "Camera", at: "\(usb)/1-2/1-2:1.0", index: 1)
        XCTAssertEqual(cameras, [])
        try addNode(1, "Camera", at: "\(usb)/1-2/1-2:1.0")
        XCTAssertEqual(cameras, ["\(usb)/1-2/1-2:1.0 = Camera"])
    }

    func testCapabilitiesFromUdevDecide() throws {
        try addNode(0, "Decoder", at: "sys/devices/platform/codec", capabilities: ":")
        try addNode(1, "Sensor", at: "sys/devices/platform/sensor", index: 1, capabilities: ":capture:")
        try addNode(2, "Sensor", at: "sys/devices/platform/sensor", index: 2, capabilities: ":capture:")
        try addNode(3, "Screen", at: "sys/devices/platform/screen", capabilities: ":video_output:")
        XCTAssertEqual(cameras, ["sys/devices/platform/sensor = Sensor"])
    }

    func testVirtualCamerasKeepTheirNode() throws {
        for number in [8, 9] { try addNode(number, "OBS: Camera", at: "sys/devices/virtual") }
        XCTAssertEqual(cameras, [8, 9].map { "sys/devices/virtual/video4linux/video\($0) = OBS: Camera" })
    }

    func testCameraNamesAreCleaned() throws {
        for (number, name) in ["Integrated Camera: Integrated C", "Camera: Infrared", "", "ab: a: c"].enumerated() { try addNode(number, name, at: "sys/devices/\(number)") }
        XCTAssertEqual(devices.cameras(includingMuxed: false).map(\.localizedName), ["Integrated Camera", "Camera: Infrared", "video2", "ab: a: c"])
    }

    func testBrokenCameraFoldersAreSkipped() throws {
        try write("Radio\n", to: "sys/class/video4linux/radio0/name")
        try write("0\n", to: "sys/class/video4linux/videoX/index")
        try write("0\n", to: "sys/class/video4linux/video1/index")
        try write("Camera\n", to: "sys/class/video4linux/video2/name")
        XCTAssertEqual(cameras, [])
    }

    func testMicrophonesAndSpeakers() throws {
        try addLaptopAndWebcam()
        XCTAssertEqual(devices.microphones.map(\.uniqueID), ["hw:CARD=PCH,DEV=0", "hw:CARD=C920,DEV=0"])
        XCTAssertEqual(devices.microphones.map(\.localizedName), ["HDA Intel PCH", "HD Pro Webcam C920"])
        XCTAssertFalse(devices.microphones.contains { $0.capturesVideo })
        XCTAssertEqual(devices.defaultMicrophone?.uniqueID, "hw:CARD=PCH,DEV=0")
        XCTAssertEqual(devices.audioOutputs, [
            PlatformAudioOutput(id: 0, uniqueID: "hw:CARD=PCH,DEV=0", localizedName: "HDA Intel PCH, ALC269VC Analog"),
            PlatformAudioOutput(id: 3, uniqueID: "hw:CARD=PCH,DEV=3", localizedName: "HDA Intel PCH, LG Monitor"),
            PlatformAudioOutput(id: 7, uniqueID: "hw:CARD=PCH,DEV=7", localizedName: "HDA Intel PCH, HDMI 1"),
        ])
        XCTAssertEqual(devices.defaultAudioOutputID, "hw:CARD=PCH,DEV=0")
    }

    func testSoundNodesWithoutProcListings() throws {
        try write("USB\n", to: "sys/class/sound/card10/id")
        try write("PCH\n", to: "sys/class/sound/card2/id")
        for node in ["pcmC10D0c", "pcmC2D7p", "pcmC2D0c", "pcmC2D0p", "controlC2", "pcmC1D0p", "pcmC2D256p"] {
            try write("", to: "sys/class/sound/\(node)/uevent")
        }
        XCTAssertEqual(devices.microphones.map(\.uniqueID), ["hw:CARD=PCH,DEV=0", "hw:CARD=USB,DEV=0"])
        XCTAssertEqual(devices.audioOutputs, [
            PlatformAudioOutput(id: 512, uniqueID: "hw:CARD=PCH,DEV=0", localizedName: "PCH, PCM 0"),
            PlatformAudioOutput(id: 519, uniqueID: "hw:CARD=PCH,DEV=7", localizedName: "PCH, PCM 7"),
        ])
        try addLaptopAndWebcam()
        XCTAssertEqual(devices.defaultAudioOutputID, "hw:CARD=PCH,DEV=0")
        XCTAssertEqual(devices.defaultMicrophone?.localizedName, "HDA Intel PCH")
    }

    func testSoundDevicesAreSortedAndNumbered() throws {
        try addSound(cards: " 0 [A              ]: X - First\n10 [B              ]: X - Second - Hand\n", pcm: "10-01: b : : playback 1\n00-02: a : a : playback 1\n")
        XCTAssertEqual(devices.audioOutputs.map(\.id), [2, 2561])
        XCTAssertEqual(devices.audioOutputs.map(\.localizedName), ["First", "Second - Hand"])
    }

    func testBrokenSoundListsAreSkipped() throws {
        try addSound(cards: "--- no soundcards ---\n", pcm: "00-00: a : a : playback 1\n")
        XCTAssertEqual(devices.audioOutputs, [])
        try addSound(cards: " 0 [A              ]: X\n x [B              ]: X - B\n 2 [               ]: X - C\n256 [E              ]: X - E\n 3 [D", pcm: "\n:\n00\n00-: a : a : playback 1\n0-1-2: a : a : playback 1\n00-999: a : a : playback 1\n256-00: e : e : playback 1\n02-00: c : c : playback 1\n03-00: d : d : playback 1\n00-00: a : a\n00-01: a : a : playback 1\n")
        XCTAssertEqual(devices.audioOutputs, [PlatformAudioOutput(id: 1, uniqueID: "hw:CARD=A,DEV=1", localizedName: "A")])
    }

    func testObserversHearOnlyAboutChanges() throws {
        try addLaptopAndWebcam()
        let queue = DispatchQueue(label: "devices"), changed = DispatchSemaphore(value: 0)
        let observation = devices.observeChanges(on: queue) {
            dispatchPrecondition(condition: .onQueue(queue))
            changed.signal()
        }
        XCTAssertEqual(changed.wait(timeout: .now() + 0.3), .timedOut)
        try addNode(0, "Camera", at: "\(usb)/1-2/1-2:1.0", capabilities: ":capture:")
        XCTAssertEqual(changed.wait(timeout: .now() + 5), .success)
        while changed.wait(timeout: .now() + 0.3) == .success {}
        try addSound(cards: "", pcm: "")
        XCTAssertEqual(changed.wait(timeout: .now() + 5), .success)
        while changed.wait(timeout: .now() + 0.3) == .success {}
        observation.cancel()
        try addLaptopAndWebcam()
        XCTAssertEqual(changed.wait(timeout: .now() + 0.3), .timedOut)
    }

    func testPlaybackRateChanges() throws {
        try addSound(cards: " 1 [USB            ]: USB - Headset\n", pcm: "01-03: USB : USB : playback 2\n01-04: DAC : DAC : playback 1\n")
        let selected = "proc/asound/card1/pcm3p/sub1/hw_params"
        let other = "proc/asound/card1/pcm4p/sub0/hw_params"
        let initial = "channels: 2\nrate: 48000 (48000/1)\n"
        let next = "channels: 2\nrate: 44100 (44100/1)\n"
        try write(initial, to: selected)
        try write(initial, to: other)
        var event = expectation(description: "Ignore idle and unselected streams")
        event.isInverted = true
        let observation = devices.observeSampleRates(of: [try XCTUnwrap(devices.audioOutputs.first)]) {
            XCTAssertTrue(Thread.isMainThread)
            event.fulfill()
        }
        try write(next, to: other)
        try write("closed\n", to: selected)
        wait(for: [event], timeout: 0.3)
        event = expectation(description: "Playback rate changed")
        try write(next, to: selected)
        wait(for: [event], timeout: 5)
        event = expectation(description: "No repeats or callbacks after cancellation")
        event.isInverted = true
        observation.cancel()
        try write(initial, to: selected)
        wait(for: [event], timeout: 0.3)
    }

    func testTheRealSystemCanBeRead() {
        let devices = LinuxCaptureDevices()
        XCTAssertEqual(Set(devices.cameras(includingMuxed: true).map(\.uniqueID)).count, devices.cameras(includingMuxed: true).count)
        XCTAssertEqual(devices.audioOutputs.first?.uniqueID ?? "", devices.defaultAudioOutputID)
    }
}
#endif
