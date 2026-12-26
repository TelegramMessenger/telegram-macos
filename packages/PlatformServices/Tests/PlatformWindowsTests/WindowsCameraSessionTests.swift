import PlatformServices
import PlatformWindows
import XCTest

final class WindowsCameraSessionTests: XCTestCase {
    private final class Host: WindowsCaptureHost, WindowsCameraHost, WindowsCaptureSource {
        var status = WindowsCapabilityAccess.userPromptRequired
        var answer: ((Int32?) -> Void)?
        var opened = [String]()
        var sample: ((PlatformVideoFrame, Int64) -> Void)?
        var failed: ((PlatformCameraFailure) -> Void)?
        var closed = 0
        var enumerated = 0
        var links = ["Camera-Link#{first}"]

        func audioEndpoints(_ flow: WindowsAudioFlow) -> [WindowsAudioEndpoint] { [] }
        func communicationsEndpoint(_ flow: WindowsAudioFlow) -> String? { nil }
        func cameras() -> [WindowsCamera] {
            enumerated += 1
            return links.map { WindowsCamera(link: $0, name: "Camera") }
        }
        func observeDeviceChanges(_ handler: @escaping () -> Void) -> PlatformObservation { PlatformBlockObservation({}) }

        func access(to device: PlatformCaptureDevice) -> Int32? { status.rawValue }
        func requestAccess(to device: PlatformCaptureDevice, reply: @escaping (Int32?) -> Void) {
            XCTAssertEqual(device, .video)
            answer = reply
        }

        func openMediaFoundationCamera(symbolicLink: String, sample: @escaping (PlatformVideoFrame, Int64) -> Void, failed: @escaping (PlatformCameraFailure) -> Void) -> PlatformObservation? {
            opened.append(symbolicLink)
            self.sample = sample
            self.failed = failed
            return PlatformBlockObservation { [weak self] in self?.closed += 1 }
        }
    }

    private final class Surface: PlatformVideoSurface {
        var frame: PlatformVideoFrame?
        func show(_ frame: PlatformVideoFrame) { self.frame = frame }
        func clear() { frame = nil }
    }

    private let host = Host()
    private lazy var devices = WindowsCaptureDevices(source: host)
    private lazy var permissions = WindowsCapturePermissions(host: host, deliver: { $0() })

    func testTheSourceReaderOnlyOpensAfterAPositiveReply() {
        let session = devices.makeCameraSession(uniqueID: "camera-link", permissions: permissions, host: host)
        var events: [PlatformCameraEvent] = []
        session.start { events.append($0) }
        XCTAssertTrue(host.opened.isEmpty)
        host.answer?(WindowsCapabilityAccess.deniedByUser.rawValue)
        XCTAssertTrue(host.opened.isEmpty)
        XCTAssertEqual(events, [.failed(.permissionDenied)])
        session.start { events.append($0) }
        session.stop()
        host.answer?(WindowsCapabilityAccess.allowed.rawValue)
        XCTAssertTrue(host.opened.isEmpty)
        XCTAssertEqual(host.enumerated, 0)
    }

    func testThePreviewOfACameraReadsItsLinkWhileItIsShown() throws {
        host.status = .allowed
        let id = try XCTUnwrap(devices.defaultCamera?.uniqueID), previous = Platform.current, surface = Surface()
        Platform.install(Platform.headless(capturePermissions: permissions, captureDevices: devices, cameraSession: { [devices, host] in
            devices.makeCameraSession(uniqueID: $0, permissions: $1, host: host)
        }))
        Platform.makeCameraSurface = { surface }
        defer {
            Platform.makeCameraSurface = nil
            Platform.install(previous)
        }
        XCTAssertNil(devices.cameraPreview(uniqueID: "other", mirrored: true, fills: true))
        let preview = try XCTUnwrap(devices.cameraPreview(uniqueID: id, mirrored: nil, fills: true))
        XCTAssertTrue(host.opened.isEmpty)
        preview.setRunning(true)
        XCTAssertEqual(host.opened, ["Camera-Link#{first}"])
        host.sample?(try XCTUnwrap(PlatformVideoFrame(width: 2, height: 1, planes: [21, 22, 90, 100])), 44)
        XCTAssertEqual(surface.frame?.planes, [22, 21, 90, 100])
        preview.setRunning(false)
        XCTAssertEqual(host.closed, 1)
        XCTAssertNil(surface.frame)
    }

    func testAMissingOrInvalidLinkDoesNotOpenTheDefaultCamera() {
        host.status = .allowed
        for link in ["other-link", "Camera-Link#{bad\u{0}}", ""] {
            host.links = [link]
            let session = devices.makeCameraSession(uniqueID: "camera-link", permissions: permissions, host: host)
            var events: [PlatformCameraEvent] = []
            session.start { events.append($0) }
            XCTAssertEqual(events, [.failed(.deviceRemoved)])
        }
        XCTAssertTrue(host.opened.isEmpty)
    }

    func testReaderTimestampsAreCheckedAndConvertedFromHundredNanoseconds() throws {
        host.status = .allowed
        let id = try XCTUnwrap(devices.defaultCamera?.uniqueID)
        let session = devices.makeCameraSession(uniqueID: id, permissions: permissions, host: host)
        host.links = ["other", "CAMERA-Link#{replugged}", "Camera-Link#{duplicate}"]
        let look = PlatformVideoFrame.Look(matrix: .bt709, turn: .threeQuarters)
        let frame = try XCTUnwrap(PlatformVideoFrame(width: 2, height: 2, look: look, nv12: [1, 2, 0, 3, 4, 0, 5, 6], stride: 3))
        XCTAssertEqual(frame.planes, [1, 2, 3, 4, 5, 6])
        var events: [PlatformCameraEvent] = []
        session.start { events.append($0) }
        XCTAssertEqual(host.opened, ["CAMERA-Link#{replugged}"])
        for time: Int64 in [.min, -1, 0, 333_333, 1, .max, .max / 100 + 1] { host.sample?(frame, time) }
        host.failed?(.deviceRemoved)
        host.sample?(frame, 666_666)
        session.stop()
        XCTAssertEqual(events, [.frame(frame, timestampNanoseconds: 0), .frame(frame, timestampNanoseconds: 33_333_300), .failed(.deviceRemoved)])
        XCTAssertEqual(host.closed, 1)
    }
}
