import AppKit
import XCTest
import InputDataUI
import LoomUI
@testable import PrivateCallScreen

final class PeerCallChromePrewarmTests: XCTestCase {
    static let behaviors = [
        "Prewarming loads the one bundled call document and renders an empty connecting call off-window through the same library update the window uses, so the document draws what the window draws first: the background and avatar group in the window's own mode (hosted Metal layers on arm64, drawn gradient and VoiceBlob elsewhere), the connecting status and the chrome, with no status tooltip, micro tooltips, actions or videos; the Media slots lay out but no hosted layer is made, so no CallBackgroundLayer, CallBlobsLayer or Metal device is created.",
        "Prewarming releases its controller, views, library and runtime before returning.",
    ]

    override class func setUp() {
        super.setUp()
        UITestBootstrap.install()
    }

    func testEmptyChromeRendersOffWindowAndIsReleased() {
        let environment = LoomUIEnvironment { LoomUIContext(theme: .light, localize: { $0 }) }
        weak var controller: LoomScreenController?
        weak var view: NSView?
        weak var loomView: LoomView?
        weak var library: PeerCallSurfaceLibrary?
        weak var runtime: AnyObject?
        var didLoad = false

        PeerCallChromePrewarm.run(dark: false, environment: environment) { loadedController, loadedLibrary in
            didLoad = true
            XCTAssertEqual(loadedController.screenId, "call.peer")
            XCTAssertTrue(loadedController.isLoaded())
            XCTAssertTrue(loadedController.didSetReady)
            XCTAssertNil(loadedController.account)
            XCTAssertNil(loadedController.view.window)
            controller = loadedController
            view = loadedController.view
            library = loadedLibrary

            guard let loadedLoomView = loadedController.loomView else {
                XCTFail("The call document did not load its Loom view")
                return
            }
            XCTAssertNil(loadedLoomView.window)
            XCTAssertGreaterThan(loadedLoomView.metrics.liveLayers, 0)
            guard case let .record(data)? = loadedLoomView.runtime.value(of: "data") else {
                XCTFail("The call document has no data record")
                return
            }
            XCTAssertEqual(data["title"], .string(""))
            XCTAssertEqual(data["statusKind"], .string("text"))
            XCTAssertEqual(data["metal"], .bool(PeerCallBackdropMedia.isAvailable))
            XCTAssertEqual(data["avatarVisible"], .bool(true))
            XCTAssertEqual(data["statusTooltip"], .string(""))
            XCTAssertEqual(data["tooltips"], .list([]))
            XCTAssertEqual(data["actions"], .list([]))
            XCTAssertEqual(loadedLoomView.element(id: "callTitle")?.style.text, "")
            XCTAssertNil(loadedLoomView.element(id: "callDuration"))
            XCTAssertNotNil(loadedLoomView.element(id: "callStatus"))
            XCTAssertNil(loadedLoomView.element(id: "statusTooltip"))
            XCTAssertNotNil(loadedLoomView.element(id: "callAvatarGroup"))
            XCTAssertNil(loadedLoomView.element(id: "videoHandle"))
            XCTAssertNotNil(loadedLoomView.element(id: "callChrome"))
            XCTAssertNotNil(loadedLoomView.element(id: "callBackground"))
            XCTAssertEqual(loadedLoomView.element(id: "callBackground")?.kind == .media, PeerCallBackdropMedia.isAvailable)
            guard case let .record(video)? = loadedLoomView.runtime.value(of: "video") else {
                XCTFail("The call document has no video record")
                return
            }
            XCTAssertEqual(video["videos"], .list([]))
            XCTAssertFalse(loadedLibrary.createdNativeBackdrop, Self.behaviors[0])
            XCTAssertFalse(loadedLibrary.hasNativeBlob, Self.behaviors[0])
            loomView = loadedLoomView
            runtime = loadedLoomView.runtime
        }

        XCTAssertTrue(didLoad)
        XCTAssertNil(controller)
        XCTAssertNil(view)
        XCTAssertNil(loomView)
        XCTAssertNil(library)
        XCTAssertNil(runtime)
    }
}
