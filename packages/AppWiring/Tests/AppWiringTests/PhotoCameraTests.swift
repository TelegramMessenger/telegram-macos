import Foundation
import LoomCore
import LoomNavigation
import LoomUI
import PlatformServices
import XCTest
@testable import FeatureNavigation
@testable import InputDataUI

private final class Webcam: PlatformCaptureInput {
    let uniqueID: String, localizedName = "Webcam", isConnected = true, isSuspended = false, capturesVideo = true, capturesMuxedMedia = false
    init(_ id: String) { uniqueID = id }
}

private final class PreviewLayer: SimpleLayer, PlatformVideoSurface {
    private(set) var shown = 0, isCleared = false
    func show(_ frame: PlatformVideoFrame) { (shown, isCleared) = (shown + 1, false) }
    func clear() { isCleared = true }
}

final class PhotoCameraTests: WiringTestCase {
    private let layer = PreviewLayer(), devices = HeadlessCaptureDevices(), permissions = HeadlessCapturePermissions(statuses: [.video: .granted])
    private let session = HeadlessCameraSession(width: 8, height: 6)!
    private var opened: [String] = [], answers: [Data?] = [], time: Int64 = 0
    private var modal: LoomScreenModal? { LoomModals.controllers(in: window).last as? LoomScreenModal }
    private var status: String? { modal?.screen.slotValue("camera")?.asString }

    override func setUp() {
        super.setUp()
        Platform.install(Platform.headless(filePanels: panels, capturePermissions: permissions))
        LoomInterfaceActions.install(libraries, host: LoomInterfaceHost(window: { [window] _ in window }, account: { _ in nil }, menu: { [environment] _ in (environment.context, nil) }))
        let pages = LoomUIEnvironment { [libraries] in
            var context = LoomUIContext(theme: .light, localize: { $0 })
            context.libraries = libraries
            return context
        }
        InputDataUIHooks.install(InputDataUIHooks(mainWindow: { [window] in window }, loomEnvironment: { _ in pages }))
    }

    private func open(cameras: [String]) {
        devices.cameras = cameras.map(Webcam.init)
        let camera = PortableStoryCamera(previewLayer: layer, surface: layer, devices: devices, permissions: permissions, makeSession: { [unowned self] in
            opened.append($0)
            return session
        }, makePhoto: { Data([UInt8($0.width), UInt8($0.height)]) })
        PhotoCamera.open(for: window, analyticsContext: nil, camera: camera) { [unowned self] in answers.append($0) }
    }

    private func tick() {
        time += 40_000_000
        session.tick(timestampNanoseconds: time)
    }

    private func wait(_ what: String, _ condition: () -> Bool) {
        waitUntil(what) {
            LoomHostMotion.advance(to: LoomHostMotion.now())
            return condition()
        }
    }

    private func press(_ name: String) { _ = modal?.screen.handle(name) }

    func testWithoutACameraTheWindowSaysSoAndClosingItGivesNoPicture() {
        var pictures: [Bool] = []
        FeatureFilePanelsHooks.pickImage(for: window, analyticsContext: nil) { pictures.append($0 != nil) }
        wait("says that there is no camera") { status == "unavailable" }
        XCTAssertGreaterThan(modal?.frame.height ?? 0, 300)
        XCTAssertEqual(pictures, [])
        FeatureFilePanelsHooks.pickImage(for: window, analyticsContext: nil) { pictures.append($0 != nil) }
        XCTAssertEqual(pictures, [false])
        press("primary")
        modal?.close()
        wait("answered") { pictures.count > 1 }
        settle()
        XCTAssertEqual(pictures, [false, false])
    }

    func testTheButtonTakesTheNextPictureOfTheCameraAndClosesTheWindow() {
        open(cameras: ["front", "back"])
        wait("shows the camera") { status == "ready" }
        tick()
        XCTAssertEqual(layer.shown, 1)
        settle()
        press("primary")
        settle()
        XCTAssertEqual(answers, [])
        tick()
        wait("answered") { !answers.isEmpty }
        settle()
        XCTAssertEqual(answers, [Data([8, 6])])
        XCTAssertNil(modal)
        wait("stopped") { layer.isCleared }
        XCTAssertEqual(opened, ["front"])
    }

    func testClosingTheWindowStopsTheCameraAndGivesNoPicture() {
        open(cameras: ["front"])
        wait("shows the camera") { status == "ready" }
        tick()
        modal?.close()
        wait("answered") { !answers.isEmpty }
        wait("stopped") { layer.isCleared }
        tick()
        XCTAssertEqual(layer.shown, 1)
        XCTAssertEqual(answers, [nil])
    }

    func testTheWindowSaysThatTheCameraIsForbiddenOrGone() {
        permissions.statuses[.video] = .denied
        open(cameras: ["front"])
        wait("says that access is off") { status == "accessDenied" }
        XCTAssertEqual(opened, [])
        modal?.close()
        wait("closed") { modal == nil }
        permissions.statuses[.video] = .granted
        open(cameras: ["front"])
        wait("shows the camera") { status == "ready" }
        session.removeDevice()
        wait("says that the camera is gone") { status == "unavailable" }
    }
}
