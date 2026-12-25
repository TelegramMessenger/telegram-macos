import Foundation
import PlatformServices
import XCTest

final class PortableCameraPreviewTests: XCTestCase {
    private final class Surface: PlatformVideoSurface {
        var frame: PlatformVideoFrame?
        var fills: Bool?

        func show(_ frame: PlatformVideoFrame) { self.frame = frame }
        func clear() { frame = nil }
        func setAspectFill(_ fill: Bool) { fills = fill }
    }

    private final class Camera {
        var opened = 0
        var closed = 0
        var receivers: [(PlatformCameraEvent) -> Void] = []
        var sessions: [PlatformCameraSession] = []

        func session(_ permissions: PlatformCapturePermissions) -> PlatformCameraSession {
            sessions.append(PlatformCameraStream(permissions: permissions) { [unowned self] receive in
                self.opened += 1
                self.receivers.append(receive)
                return PlatformBlockObservation { self.closed += 1 }
            })
            return sessions[sessions.count - 1]
        }

        func send(_ frame: PlatformVideoFrame, at time: Int64) { receivers.forEach { $0(.frame(frame, timestampNanoseconds: time)) } }
    }

    private final class Permissions: PlatformCapturePermissions {
        var replies: [(Bool) -> Void] = []

        func status(of device: PlatformCaptureDevice) -> PlatformPermissionStatus { .undetermined }
        func request(_ device: PlatformCaptureDevice, completion: @escaping (Bool) -> Void) { replies.append(completion) }
    }

    private let previous = Platform.current
    private let devices = HeadlessCaptureDevices()
    private let camera = Camera()
    private var surfaces: [Surface] = []

    override func setUp() {
        devices.cameras = [HeadlessMicrophoneInput(uniqueID: "front")]
        Platform.makeCameraSurface = { [unowned self] in
            self.surfaces.append(Surface())
            return self.surfaces[self.surfaces.count - 1]
        }
        install(HeadlessCapturePermissions(statuses: [.video: .granted]))
    }

    override func tearDown() {
        Platform.makeCameraSurface = nil
        Platform.install(previous)
    }

    private func install(_ permissions: PlatformCapturePermissions) {
        Platform.install(Platform.headless(capturePermissions: permissions, captureDevices: devices, cameraSession: { [camera] id, permissions in
            id == "front" ? camera.session(permissions) : nil
        }))
    }

    private func makePreview(mirrored: Bool? = true, fills: Bool = true) throws -> (PlatformCameraPreview, Surface) {
        let preview = try XCTUnwrap(devices.cameraPreview(uniqueID: "front", mirrored: mirrored, fills: fills))
        return (preview, try XCTUnwrap(preview.layer as? Surface))
    }

    private func frame(_ planes: [UInt8] = [1, 2, 3, 4, 5, 6, 7, 8, 21, 22, 31, 32]) throws -> PlatformVideoFrame {
        try XCTUnwrap(PlatformVideoFrame(width: 4, height: 2, planes: planes))
    }

    func testThePictureIsMirroredAndTheCameraIsOpenOnlyWhileThePreviewRuns() throws {
        let (preview, surface) = try makePreview()
        XCTAssertEqual(surface.fills, true)
        XCTAssertEqual(camera.opened, 0)
        preview.setRunning(true)
        preview.setRunning(true)
        XCTAssertEqual(camera.opened, 1)
        camera.send(try frame(), at: 1)
        XCTAssertEqual(surface.frame?.planes, [4, 3, 2, 1, 8, 7, 6, 5, 22, 21, 32, 31])
        XCTAssertEqual(camera.closed, 0)
        preview.setRunning(false)
        XCTAssertEqual(camera.closed, 1)
        XCTAssertNil(surface.frame)
        camera.send(try frame(), at: 2)
        XCTAssertNil(surface.frame)
        preview.setRunning(false)
        preview.setRunning(true)
        XCTAssertEqual([camera.opened, camera.closed], [2, 1])
        camera.send(try frame(), at: 3)
        XCTAssertNotNil(surface.frame)
    }

    func testAPreviewThatNamesNoSideIsMirroredAndAPlainOneIsNot() throws {
        for (mirrored, first) in [(nil, 4), (true, 4), (false, 1)] as [(Bool?, UInt8)] {
            let (preview, surface) = try makePreview(mirrored: mirrored, fills: false)
            XCTAssertEqual(surface.fills, false)
            preview.setRunning(true)
            camera.send(try frame(), at: 1)
            XCTAssertEqual(surface.frame?.planes.first, first)
        }
    }

    func testThereIsNoPreviewWithoutTheCameraItsSessionOrALayer() {
        XCTAssertNil(devices.cameraPreview(uniqueID: "back", mirrored: true, fills: true))
        devices.cameras.append(HeadlessMicrophoneInput(uniqueID: "back"))
        XCTAssertNil(devices.cameraPreview(uniqueID: "back", mirrored: true, fills: true))
        devices.cameras = []
        XCTAssertNil(devices.cameraPreview(uniqueID: "front", mirrored: true, fills: true))
        devices.cameras = [HeadlessMicrophoneInput(uniqueID: "front")]
        Platform.makeCameraSurface = nil
        XCTAssertNil(devices.cameraPreview(uniqueID: "front", mirrored: true, fills: true))
        XCTAssertEqual(camera.opened, 0)
    }

    func testAPreviewThatGoesAwayClosesTheCamera() throws {
        var preview = devices.cameraPreview(uniqueID: "front", mirrored: true, fills: true)
        preview?.setRunning(true)
        camera.send(try frame(), at: 1)
        XCTAssertNotNil(surfaces.first?.frame)
        preview = nil
        XCTAssertEqual([camera.opened, camera.closed], [1, 1])
        XCTAssertNil(surfaces.first?.frame)
    }

    func testAnAnswerThatComesAfterTheStopOpensNothing() throws {
        let permissions = Permissions()
        install(permissions)
        let (preview, _) = try makePreview()
        preview.setRunning(true)
        preview.setRunning(false)
        permissions.replies.forEach { $0(true) }
        XCTAssertEqual(camera.opened, 0)
        preview.setRunning(true)
        permissions.replies.last?(true)
        XCTAssertEqual(camera.opened, 1)
    }

    func testTwoPreviewsOfOneCameraStopOnTheirOwn() throws {
        let (first, tile) = try makePreview(), (second, picture) = try makePreview(mirrored: false, fills: false)
        first.setRunning(true)
        second.setRunning(true)
        camera.send(try frame(), at: 1)
        XCTAssertEqual([tile.frame?.planes.first, picture.frame?.planes.first], [4, 1])
        first.setRunning(false)
        camera.send(try frame([9, 9, 9, 9, 9, 9, 9, 9, 21, 22, 31, 32]), at: 2)
        XCTAssertNil(tile.frame)
        XCTAssertEqual(picture.frame?.planes.first, 9)
        XCTAssertEqual([camera.opened, camera.closed], [2, 1])
    }

    func testACameraThatIsPulledOutClearsThePictureAndCanStartAgain() throws {
        let (preview, surface) = try makePreview()
        preview.setRunning(true)
        camera.send(try frame(), at: 1)
        camera.receivers[0](.failed(.deviceRemoved))
        XCTAssertNil(surface.frame)
        XCTAssertEqual(camera.closed, 1)
        preview.setRunning(true)
        camera.send(try frame(), at: 1)
        XCTAssertNotNil(surface.frame)
        XCTAssertEqual([camera.opened, camera.closed], [2, 1])
    }

    func testTheCallTakesTheCameraAfterThePreviewHasClosedIt() throws {
        let (preview, _) = try makePreview(), taken = expectation(description: "camera free")
        preview.setRunning(true)
        preview.setRunning(false)
        devices.afterCameraPreviewChanges { [camera] in
            XCTAssertEqual(camera.closed, 1)
            taken.fulfill()
        }
        wait(for: [taken], timeout: 5)
    }

    func testThePictureOfATurnedCameraIsUpright() throws {
        let luma: [UInt8] = [16, 16, 235, 235, 16, 16, 235, 235, 126, 126, 126, 126, 126, 126, 126, 126]
        let corners: [(PlatformVideoFrame.Turn, [UInt8])] = [(.none, [0, 255, 128, 128]), (.quarter, [128, 0, 128, 255]), (.half, [128, 128, 255, 0]), (.threeQuarters, [255, 128, 0, 128])]
        for (turn, expected) in corners {
            let frame = try XCTUnwrap(PlatformVideoFrame(width: 4, height: 4, look: .init(turn: turn), planes: luma + [UInt8](repeating: 128, count: 8)))
            let picture = try XCTUnwrap(frame.picture), bytes = [UInt8](try XCTUnwrap(picture.pixels).premultipliedRGBA)
            XCTAssertEqual([0, 3, 12, 15].map { bytes[$0 * 4] }, expected, "\(turn)")
        }
        let wide = try XCTUnwrap(PlatformVideoFrame(width: 4, height: 2, look: .init(turn: .quarter), planes: [UInt8](repeating: 128, count: 12)))
        XCTAssertEqual([wide.picture?.width, wide.picture?.height], [2, 4])
    }
}
