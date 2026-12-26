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
        let environment = LoomUIEnvironment {
            var context = LoomUIContext(theme: .light, localize: { $0 })
            context.libraries = libraries
            return context
        }
        InputDataUIHooks.install(mainWindow: { [window] in window }, loomEnvironment: { _ in environment })
    }

    override func tearDown() {
        window.contentHost?.subhosts.compactMap { $0 as? LoomView }.forEach { $0.removeFromSuperview() }
        super.tearDown()
    }

    private var overlays: [LoomView] { window.contentHost?.subhosts.compactMap { $0 as? LoomView } ?? [] }

    private func texts(_ view: LoomView) -> [String] {
        view.updateNow()
        var texts: [String] = []
        view.runtime.root.forEachDescendant { if $0.kind == .text, !$0.style.text.isEmpty { texts.append($0.style.text) } }
        return texts
    }

    func testTheProgressIsShownInOneOverlayUntilTheUpgradeIsDone() throws {
        DatabaseUpgradeOverlay.show(0, in: window)
        let view = try XCTUnwrap(overlays.first)
        XCTAssertFalse(texts(view).contains { $0.hasSuffix("%") })
        DatabaseUpgradeOverlay.show(0.4, in: window)
        XCTAssertEqual(overlays.count, 1)
        XCTAssertTrue(overlays.first === view)
        XCTAssertEqual(view.frame.size, CGSize(width: 420, height: 420))
        XCTAssertTrue(texts(view).contains("40%"), "\(texts(view))")

        DatabaseUpgradeOverlay.existing(in: window)?.dismiss()
        let limit = Date(timeIntervalSinceNow: 5)
        while view.window != nil, Date() < limit { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.02)) }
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
