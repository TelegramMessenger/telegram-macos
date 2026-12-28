import ColorPalette
import LoomCore
import LoomUI
import SwiftSignalKit
import XCTest
@testable import FeatureScreensUI

final class CrashRecoveryViewTests: XCTestCase {
    override func setUp() { super.setUp(); FeatureScreensTestTheme.install() }

    func testTheRecoveryWindowFindsItsDocumentAndFollowsTheUpdate() throws {
        let view = try XCTUnwrap(CrashRecoveryView(palette: whitePalette), "the package's resources are next to the program")
        var events: [String] = []
        view.loomView.onEmit = { event, _ in events.append(event) }
        view.update(update: .updater(CrashRecoveryUpdater(state: .never(), check: {}, install: {})), state: .downloading(version: "12.1", current: 1_000_000, total: 4_000_000), openedExternal: false, animated: false)
        XCTAssertGreaterThan(view.requiredHeight, 100)
        guard case let .record(status)? = view.loomView.runtime.value(of: "status") else { return XCTFail("the window has no status") }
        XCTAssertEqual(status["kind"], "downloading")
        XCTAssertEqual(status["version"], "12.1")
        view.loomView.runtime.handle("performPrimary", [])
        XCTAssertEqual(events, [])
        view.update(update: .updater(CrashRecoveryUpdater(state: .never(), check: {}, install: {})), state: .readyToInstall(version: "12.1"), openedExternal: false, animated: false)
        view.loomView.runtime.handle("performPrimary", [])
        view.update(update: .website, state: .checking, openedExternal: false, animated: false)
        view.loomView.runtime.handle("performPrimary", [])
        XCTAssertEqual(events, ["install", "external"])
    }

    func testTheLastStateIsShownInTheTurnOfTheLoopThatBringsIt() throws {
        let states = ValuePipe<CrashRecoveryUpdateState>(), came = Atomic(value: false)
        let window = try XCTUnwrap(CrashRecoveryWindowController(update: .updater(CrashRecoveryUpdater(state: states.signal(), check: {}, install: {})), palette: whitePalette))
        DispatchQueue.main.async {
            states.putNext(.preparing(version: "12.1"))
            states.putNext(.readyToInstall(version: "12.1"))
            _ = came.swap(true)
        }
        for _ in 0 ..< 16 where !came.with({ $0 }) { _ = RunLoop.main.run(mode: .default, before: .distantPast) }
        guard case let .record(status)? = window.content.runtime.value(of: "status") else { return XCTFail("the window has no status") }
        XCTAssertEqual(status["kind"], "readyToInstall")
    }
}
