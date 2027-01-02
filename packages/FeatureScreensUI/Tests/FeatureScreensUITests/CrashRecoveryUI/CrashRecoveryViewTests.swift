import ColorPalette
import SwiftSignalKit
import XCTest
@testable import FeatureScreensUI

final class CrashRecoveryViewTests: XCTestCase {
    override func setUp() { super.setUp(); FeatureScreensTestTheme.install() }

    func testUpdateSourcesAndStatusFieldsReachThePage() throws {
        let view = try XCTUnwrap(CrashRecoveryView(palette: whitePalette))
        let updater = CrashRecoveryUpdate.updater(CrashRecoveryUpdater(state: .never(), check: {}, install: {}))
        for (source, key) in [(updater, "updater"), (.appStore, "appStore"), (.website, "website")] {
            view.update(update: source, state: .checking, openedExternal: false, animated: false)
            XCTAssertEqual(view.page.value(of: "updateKind")?.asString, key)
        }
        for (state, kind) in [(CrashRecoveryUpdateState.checking, "checking"), (.installing, "installing"), (.upToDate, "upToDate"), (.failed, "failed")] {
            view.update(update: updater, state: state, openedExternal: false, animated: false)
            XCTAssertEqual(view.page.value(of: "status"), ["kind": .string(kind)])
        }
        for (state, kind) in [(CrashRecoveryUpdateState.preparing(version: "11.2"), "preparing"), (.readyToInstall(version: "11.2"), "readyToInstall")] {
            view.update(update: updater, state: state, openedExternal: false, animated: false)
            XCTAssertEqual(view.page.value(of: "status"), ["kind": .string(kind), "version": "11.2"])
        }
        for total in [1024, 0, -1] {
            view.update(update: updater, state: .downloading(version: "11.3", current: 512, total: total), openedExternal: false, animated: false)
            XCTAssertEqual(view.page.value(of: "status"), [
                "kind": "downloading", "version": "11.3", "current": 512, "total": .int(total),
                "currentSize": .string(total > 0 ? ByteCountFormatter.string(fromByteCount: 512, countStyle: .file) : ""),
                "totalSize": .string(total > 0 ? ByteCountFormatter.string(fromByteCount: 1024, countStyle: .file) : "")
            ])
        }
    }

    func testTheRecoveryWindowFindsItsDocumentAndFollowsTheUpdate() throws {
        let view = try XCTUnwrap(CrashRecoveryView(palette: whitePalette), "the package's resources are next to the program")
        var events: [String] = []
        view.page.onEvent = { event, _ in events.append(event) }
        view.update(update: .updater(CrashRecoveryUpdater(state: .never(), check: {}, install: {})), state: .downloading(version: "12.1", current: 1_000_000, total: 4_000_000), openedExternal: false, animated: false)
        XCTAssertGreaterThan(view.requiredHeight, 100)
        guard case let .record(status)? = view.page.value(of: "status") else { return XCTFail("the window has no status") }
        XCTAssertEqual(status["kind"], "downloading")
        XCTAssertEqual(status["version"], "12.1")
        view.page.handle("performPrimary")
        XCTAssertEqual(events, [])
        view.update(update: .updater(CrashRecoveryUpdater(state: .never(), check: {}, install: {})), state: .readyToInstall(version: "12.1"), openedExternal: false, animated: false)
        view.page.handle("performPrimary")
        view.update(update: .website, state: .checking, openedExternal: false, animated: false)
        view.page.handle("performPrimary")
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
        guard case let .record(status)? = window.content.value(of: "status") else { return XCTFail("the window has no status") }
        XCTAssertEqual(status["kind"], "readyToInstall")
    }
}
