import Dispatch
import Foundation
import PlatformServices
import XCTest

final class DesktopFilePanelsTests: XCTestCase {
    private var results: [String] = []
    private var started = 0
    private var cancelled = 0

    private func makeRegistry() -> DesktopFilePanelRegistry {
        DesktopFilePanelRegistry(deliver: { $0() }) { window, cancel in
            (window as? FakeCloseableWindow)?.observeClose(cancel)
        }
    }

    func testCancelWhilePresentingSkipsStart() {
        let registry = makeRegistry()
        _ = registry.present(host: .modal, willPresent: { $0.cancel() }, completion: { [self] (result: PlatformPanelResult<String>) in
            results.append(describe(result))
        }) { _ in
            started += 1
        }
        XCTAssertEqual(results, ["cancelled"])
        XCTAssertEqual(started, 0)
    }

    func testTeardownAndSheetCloseCancelOnlyMatchingPanels() {
        var registry: DesktopFilePanelRegistry? = makeRegistry()
        let window = FakeCloseableWindow()
        var modalPanel: DesktopFilePanel<String>?
        _ = registry?.present(host: .sheet(window: window), willPresent: nil, completion: { [self] (result: PlatformPanelResult<String>) in
            results.append("sheet:" + describe(result))
        }) { panel in
            panel.setCancelHandler { [self] in cancelled += 1 }
        }
        _ = registry?.present(host: .modal, willPresent: nil, completion: { [self] (result: PlatformPanelResult<String>) in
            results.append("modal:" + describe(result))
        }) { panel in
            modalPanel = panel
            panel.setCancelHandler { [self] in cancelled += 1 }
        }
        window.close()
        window.close()
        XCTAssertEqual(results, ["sheet:cancelled"])
        XCTAssertEqual(cancelled, 1)
        XCTAssertEqual(window.observers, 0)
        registry = nil
        modalPanel?.complete(.chosen("late"))
        XCTAssertEqual(results, ["sheet:cancelled", "modal:cancelled"])
        XCTAssertEqual(cancelled, 2)
    }

    func testDeferredCancelHandlerRunsWhenCancelledEarlyAndSkipsAfterCompletion() {
        let registry = makeRegistry()
        var earlyPanel: DesktopFilePanel<String>?
        let p1 = registry.present(host: .modal, willPresent: nil, completion: { [self] (result: PlatformPanelResult<String>) in
            results.append(describe(result))
        }) { earlyPanel = $0 }
        p1.cancel()
        p1.cancel()
        earlyPanel?.setCancelHandler { [self] in cancelled += 1 }
        XCTAssertEqual(results, ["cancelled"])
        XCTAssertEqual(cancelled, 1)

        var donePanel: DesktopFilePanel<String>?
        _ = registry.present(host: .modal, willPresent: nil, completion: { [self] (result: PlatformPanelResult<String>) in
            results.append(describe(result))
        }) { panel in
            donePanel = panel
            panel.complete(.chosen("sync"))
            panel.setCancelHandler { [self] in cancelled += 1 }
        }
        donePanel?.complete(.failed)
        XCTAssertEqual(results, ["cancelled", "sync"])
        XCTAssertEqual(cancelled, 1)
    }

    func testReleasingADialogCanCancelItsPanel() {
        for replace in [false, true] {
            let done = expectation(description: "Dialog finished")
            let panel = DesktopFilePanel<String> { _, result in
                XCTAssertEqual(describe(result), replace ? "cancelled" : "chosen")
                done.fulfill()
            }
            weak var owner = panel
            panel.setCancelHandler { [session = PlatformBlockObservation { owner?.cancel() }] in
                XCTFail("The retired handler ran")
                session.cancel()
            }
            DispatchQueue.global().async {
                if replace {
                    panel.setCancelHandler {}
                } else {
                    panel.complete(.chosen("chosen"))
                }
            }
            wait(for: [done], timeout: 3)
        }
    }

    func testCancelRacingCompletionCompletesExactlyOnce() {
        for _ in 0..<500 {
            let registry = makeRegistry()
            let lock = NSLock()
            var outcomes: [String] = []
            var cancelCalls = 0
            var active: DesktopFilePanel<String>?
            let panel = registry.present(host: .modal, willPresent: nil, completion: { (result: PlatformPanelResult<String>) in
                lock.withLock { outcomes.append(describe(result)) }
            }) { created in
                active = created
                created.setCancelHandler { lock.withLock { cancelCalls += 1 } }
            }
            DispatchQueue.concurrentPerform(iterations: 2) { index in
                if index == 0 { panel.cancel() } else { active?.complete(.chosen("ok")) }
            }
            XCTAssertEqual(outcomes.count, 1)
            XCTAssertEqual(cancelCalls, outcomes == ["cancelled"] ? 1 : 0)
        }
    }
}

private func describe(_ result: PlatformPanelResult<String>) -> String {
    switch result {
    case let .chosen(value): return value
    case .cancelled: return "cancelled"
    case .failed: return "failed"
    }
}

private final class FakeCloseableWindow {
    private let lock = NSLock()
    private var handlers: [UInt64: () -> Void] = [:]
    private var nextID: UInt64 = 0

    var observers: Int { lock.withLock { handlers.count } }

    func observeClose(_ handler: @escaping () -> Void) -> PlatformObservation {
        let id: UInt64 = lock.withLock {
            nextID += 1
            handlers[nextID] = handler
            return nextID
        }
        return PlatformBlockObservation { [self] in
            _ = lock.withLock { handlers.removeValue(forKey: id) }
        }
    }

    func close() {
        let current = lock.withLock { Array(handlers.values) }
        current.forEach { $0() }
    }
}
