import AppWiring
import InputDataUI
import LoomCompiler
import LoomCore
import LoomUI
import PlatformServices
import XCTest

private final class PictureLayer: SimpleLayer, PlatformVideoSurface {
    func setAspectFill(_ fill: Bool) { contentsGravity = fill ? .resizeAspectFill : .resizeAspect }
    func show(_ frame: PlatformVideoFrame) { contents = "picture" }
    func clear() { contents = nil }
}

final class CallCameraWiringTests: XCTestCase {
    func testTheCallSettingsShowTheCameraUntilThePageCloses() throws {
        let previous = Platform.current, devices = HeadlessCaptureDevices()
        var send: ((PlatformCameraEvent) -> Void)?, closed = 0
        devices.cameras = [HeadlessMicrophoneInput(uniqueID: "front")]
        Platform.install(Platform.headless(capturePermissions: HeadlessCapturePermissions(statuses: [.video: .granted]), captureDevices: devices, cameraSession: { _, permissions in
            PlatformCameraStream(permissions: permissions) {
                send = $0
                return PlatformBlockObservation { closed += 1 }
            }
        }))
        Platform.makeCameraSurface = { PictureLayer() }
        defer {
            Platform.makeCameraSurface = nil
            Platform.install(previous)
        }

        AppHooks.install { nil }
        let layers = try XCTUnwrap(LoomScreenConfiguration.layerSources["callCamera"])
        var shown: SimpleLayer?
        var page: LoomView? = LoomView(document: try LoomCompiler.compile("Media(\"camera:front\").frame(width: 200, height: 100)"), frame: CGRect(x: 0, y: 0, width: 200, height: 100), layers: { element in
            let hosted = layers(element)
            shown = (hosted as? LoomLayerProvider)?.nativeContent as? SimpleLayer
            return hosted
        }, trust: .app)
        page?.updateNow()
        XCTAssertEqual(shown?.bounds.size, CGSize(width: 200, height: 100))
        XCTAssertEqual(shown?.contentsGravity, .resizeAspectFill)

        send?(.frame(try XCTUnwrap(PlatformVideoFrame(width: 2, height: 2, planes: [16, 235, 16, 235, 128, 128])), timestampNanoseconds: 1))
        XCTAssertNotNil(shown?.contents)
        XCTAssertEqual(closed, 0)

        shown = nil
        page = nil
        XCTAssertEqual(closed, 1)
    }
}
