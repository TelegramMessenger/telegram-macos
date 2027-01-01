import XCTest
import InputDataUI
import LoomUI
@testable import PrivateCallScreen

final class PeerCallChromePrewarmTests: XCTestCase {
    static let behaviors = [
        "Prewarming loads the one bundled call document and renders an empty connecting call off-window through the same media update the window uses, so the document draws what the window draws first: the background and avatar group in the window's own mode (the meshGradient MetalViews over the drawn gradient on arm64, drawn gradient and VoiceBlob elsewhere), the connecting status and the chrome, with no status tooltip, micro tooltips, actions or videos; no hosted layer or native view is made.",
        "Prewarming releases its controller, views, media and runtime before returning.",
    ]

    override class func setUp() {
        super.setUp()
        UITestBootstrap.install()
    }

    func testEmptyChromeRendersOffWindowAndIsReleased() {
        let environment = LoomUIEnvironment { LoomUIContext(theme: .light, localize: { $0 }) }
        weak var controller: LoomScreenController?
        weak var view: AnyObject?
        weak var pageView: (any LoomPageView)?
        weak var media: PeerCallMedia?
        weak var application: LoomApplicationPage?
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
            media = loadedLibrary

            guard let page = loadedController.platformView else {
                XCTFail("The call document did not load its page view")
                return
            }
            #if canImport(AppKit)
            XCTAssertEqual(String(describing: type(of: page)), "LoomMacPageView")
            XCTAssertGreaterThan(page.renderPasses, 0)
            #endif
            XCTAssertNil(page.window)
            guard case let .record(data)? = page.value(of: "data") else {
                XCTFail("The call document has no data record")
                return
            }
            XCTAssertNil(data["peer"])
            guard case let .record(callStatus) = data["callStatus"] else { return XCTFail("Missing raw call status") }
            XCTAssertEqual(callStatus["phase"], .string("connecting"))
            XCTAssertEqual(data["metal"], .bool(PeerCallBackdropMedia.isAvailable))
            XCTAssertEqual(data["mouseInside"], .bool(true))
            XCTAssertEqual(data["remoteBatteryLow"], .bool(false))
            XCTAssertEqual(page.rowText("callTitle") ?? "", "")
            XCTAssertNil(page.pageRect(id: "callDuration"))
            XCTAssertNotNil(page.pageRect(id: "callStatus"))
            XCTAssertNil(page.pageRect(id: "statusTooltip"))
            XCTAssertNotNil(page.pageRect(id: "callAvatarGroup"))
            XCTAssertNil(page.pageRect(id: "videoHandle"))
            XCTAssertNotNil(page.pageRect(id: "callChrome"))
            XCTAssertNotNil(page.pageRect(id: "callBackground"))
            XCTAssertNotEqual(page.row("callBackground")?["kind"] as? String, "media")
            XCTAssertEqual(page.pageRect(id: "callMeshGradient") != nil, PeerCallBackdropMedia.isAvailable)
            XCTAssertEqual(data["videos"], .list([]))
            pageView = page
            application = loadedController.application
        }

        XCTAssertTrue(didLoad)
        XCTAssertNil(controller)
        XCTAssertNil(view)
        XCTAssertNil(pageView)
        XCTAssertNil(media)
        XCTAssertNil(application)
    }
}
