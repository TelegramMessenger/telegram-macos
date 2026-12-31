import LoomTelegram
import XCTest
@testable import InputDataUI

final class DatabaseUpgradeOverlayTests: XCTestCase {
    private let window = UITestBootstrap.window(420, 420)

    override func setUp() {
        UITestBootstrap.install()
        let previous = (InputDataUIHooks.mainWindow, InputDataUIHooks.loomEnvironment)
        addTeardownBlock { InputDataUIHooks.install(mainWindow: previous.0, loomEnvironment: previous.1) }
        let libraries = LoomTelegramLibraries.registry()
        let environment = LoomUIEnvironment { var context = LoomUIContext(theme: .light, localize: { $0 }); context.libraries = libraries; return context }
        InputDataUIHooks.install(mainWindow: { [window] in window }, loomEnvironment: { _ in environment })
    }

    override func tearDown() {
        window.contentHost?.subhosts.compactMap { $0 as? any LoomPageView }.forEach { $0.removeFromSuperview() }
    }

    private var overlays: [any LoomPageView] { window.contentHost?.subhosts.compactMap { $0 as? any LoomPageView } ?? [] }

    func testTheProgressIsShownInOneOverlayUntilTheUpgradeIsDone() throws {
        DatabaseUpgradeOverlay.show(0, in: window)
        let view = try XCTUnwrap(overlays.first)
        XCTAssertFalse(view.shownTexts.contains { $0.hasSuffix("%") })
        DatabaseUpgradeOverlay.show(0.4, in: window)
        XCTAssertEqual(overlays.count, 1)
        XCTAssertTrue(overlays.first === view)
        XCTAssertEqual(view.frame.size, CGSize(width: 420, height: 420))
        XCTAssertTrue(view.shownTexts.contains("40%"), "\(view.shownTexts)")

        DatabaseUpgradeOverlay.existing(in: window)?.dismiss()
        wait { view.window == nil }
        XCTAssertNil(view.window)
        XCTAssertNil(DatabaseUpgradeOverlay.existing(in: window))
    }

    func testAnOpenThatFailedTakesTheOverlayAwayAndAZeroDoesNotShowIt() throws {
        DatabaseUpgradeOverlay.update(0, upgrading: false, in: window)
        XCTAssertNil(DatabaseUpgradeOverlay.existing(in: window))
        DatabaseUpgradeOverlay.update(0.3, upgrading: true, in: window)
        let overlay = try XCTUnwrap(DatabaseUpgradeOverlay.existing(in: window))
        XCTAssertFalse(overlay.isDismissing)
        DatabaseUpgradeOverlay.update(0.5, upgrading: false, in: window)
        XCTAssertTrue(overlay.isDismissing, "an open that failed after progress takes the overlay away")
    }
}
