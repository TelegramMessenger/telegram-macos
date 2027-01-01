import InputDataUI
import LoomApp
import LoomUI
import UITestSupport
import XCTest
@testable import LockdownDialogs

final class LockdownConfirmationProgressTests: XCTestCase {
    func testSlideWithoutAWindowLandsAtOnce() {
        _ = TestTheme.systemGlassOnce
        let slider = ConfirmationSlider()
        var landed = 0
        slider.slide(to: 1, duration: 0.3) { landed += 1 }
        XCTAssertEqual(landed, 1)
        slider.slide(to: 0.25, duration: 0) { landed += 1 }
        XCTAssertEqual(landed, 2)
        XCTAssertNil(slider.releaseCenter)
    }

    func testDocumentFollowsTheDisplayedProgressEveryFrame() throws {
        _ = TestTheme.systemGlassOnce
        let environment = LoomUIEnvironment { LoomUIContext(theme: .light, localize: { $0 }) }
        let modal = try XCTUnwrap(LoomScreens.modal("alerts.lockdown_confirm", environment: environment, state: ["title": "Title", "information": "Information", "action": "Turn On"], native: ["session": LockdownConfirmationSession { _ in }]))
        modal.view.frame = CGRect(x: 0, y: 0, width: 400, height: 500)
        let view = try XCTUnwrap(modal.screen.platformView)
        view.updateNow()
        XCTAssertNotNil(view.pageRect(id: "slider"))
        let frames = 600
        for frame in 0..<frames {
            _ = modal.screen.handle("sliderShown", [.double(Double(frame % 120) / 120)])
            view.updateNow()
        }
        XCTAssertEqual(modal.screen.slotValue("shown"), .double(Double((frames - 1) % 120) / 120))
    }
}
