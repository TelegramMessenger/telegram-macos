import XCTest
import LoomCore
import LoomCompiler
import LoomTelegram

final class GigagroupLandingFlowTests: XCTestCase {
    private final class Calls {
        var converts: [[Value]] = []
        var confirmations: [[Value]] = []
        var alerts: [Value] = []
        var toasts: [Value] = []
        var done = 0
    }

    private func screen(_ calls: Calls) throws -> LoomRuntime {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let source = try String(contentsOf: root.appendingPathComponent("GigagroupUI/Sources/GigagroupUI/Loom/gigagroup.landing.loom"), encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        libraries.implementAction("gigagroup.convert") { args, _ in calls.converts.append(args) }
        libraries.implementAction("ui.confirm") { args, _ in calls.confirmations.append(args) }
        libraries.implementAction("ui.info") { args, _ in calls.alerts.append(args[0]) }
        libraries.implementAction("ui.toast") { args, _ in calls.toasts.append(args[0]) }
        libraries.implementAction("ui.done") { _, _ in calls.done += 1 }
        let document = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        XCTAssertEqual(document.meta["presentation"], .string("modal"))
        XCTAssertEqual(document.meta["button"], .string("BroadcastGroups.Convert"))
        XCTAssertEqual(document.meta["analytics"], .string("peer_info.broadcast_group_intro"))
        let runtime = LoomRuntime(document: document, libraries: libraries, trust: .app)
        runtime.activateSources()
        _ = runtime.flush()
        return runtime
    }

    func testConfirmThenConvertOnce() throws {
        let calls = Calls()
        let runtime = try screen(calls)
        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertEqual(calls.confirmations.count, 1)
        XCTAssertEqual(calls.confirmations.first?.first, .string("confirmed"))
        XCTAssertTrue(calls.converts.isEmpty)
        XCTAssertTrue(runtime.handle("confirmed"))
        XCTAssertTrue(runtime.handle("confirmed"))
        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertEqual(calls.converts, [[.string("converted")]])
        XCTAssertEqual(calls.confirmations.count, 1)
        XCTAssertTrue(runtime.handle("converted", [.bool(true)]))
        XCTAssertEqual(calls.toasts.count, 1)
        XCTAssertEqual(calls.done, 1)
        XCTAssertTrue(calls.alerts.isEmpty)
        XCTAssertTrue(runtime.handle("converted", [.bool(true)]))
        XCTAssertEqual(calls.done, 1)
    }

    func testErrorShowsAlertAndAllowsRetry() throws {
        let calls = Calls()
        let runtime = try screen(calls)
        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertTrue(runtime.handle("confirmed"))
        XCTAssertTrue(runtime.handle("converted", [.bool(false)]))
        XCTAssertEqual(calls.alerts.count, 1)
        XCTAssertEqual(calls.done, 0)
        XCTAssertTrue(calls.toasts.isEmpty)
        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertTrue(runtime.handle("confirmed"))
        XCTAssertEqual(calls.converts.count, 2)
    }

    func testCancelledConfirmationConvertsNothing() throws {
        let calls = Calls()
        let runtime = try screen(calls)
        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertEqual(calls.confirmations.count, 2)
        XCTAssertTrue(calls.converts.isEmpty)
        XCTAssertEqual(calls.done, 0)
    }
}
