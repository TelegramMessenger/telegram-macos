import Dispatch
import Foundation
import PlatformServices
import PlatformWindows
import XCTest

final class WindowsFilePanelsTests: XCTestCase {
    private let driver = FakeDriver()
    private var results: [String] = []
    private lazy var panels = WindowsFilePanels(driver: driver, deliver: { $0() })

    func testChosenFilesPreserveOrderAndIgnoreLateReplies() {
        open(PlatformOpenPanelRequest(allowsMultipleSelection: true))
        XCTAssertEqual(driver.requests.map(\.mode), [.open])
        driver.respond(.chosen(["C:\\b.txt", "C:\\а.txt", "C:\\b.txt"]))
        driver.respond(.cancelled)
        XCTAssertEqual(results, ["file:///C:/b.txt,file:///C:/%D0%B0.txt,file:///C:/b.txt"])
        XCTAssertEqual(driver.cancelledSessions, 0)
    }

    func testFolderAndSaveDialogs() {
        open(PlatformOpenPanelRequest(canChooseFiles: false, canChooseDirectories: true))
        XCTAssertEqual(driver.requests.last?.options.contains(.pickFolders), true)
        driver.respond(.chosen(["C:\\Folder"]))

        panels.save(PlatformSavePanelRequest(nameFieldStringValue: "a.txt", allowedFileExtensions: ["txt"]), host: .modal) { [self] in
            results.append(describe($0) { $0.absoluteString })
        }
        XCTAssertEqual(driver.requests.last?.mode, .save)
        XCTAssertEqual(driver.requests.last?.fileName, "a.txt")
        driver.respond(.chosen(["C:\\a.txt"]))
        XCTAssertEqual(results, ["file:///C:/Folder/", "file:///C:/a.txt"])
    }

    func testSynchronousCompletionInsidePresentDoesNotCancelSession() {
        driver.immediateResponse = .chosen(["C:\\sync.txt"])
        open()
        XCTAssertEqual(results, ["file:///C:/sync.txt"])
        XCTAssertEqual(driver.cancelledSessions, 0)
    }

    func testCancelClosesSessionOnceAndIgnoresLateResponse() {
        let panel = open()
        panel.cancel()
        panel.cancel()
        driver.respond(.chosen(["C:\\late.txt"]))
        XCTAssertEqual(results, ["cancelled"])
        XCTAssertEqual(driver.cancelledSessions, 1)
    }

    func testCancelledPanelIsReleasedWhileDriverRetainsLateCompletion() {
        weak var cancelledPanel: AnyObject?
        do {
            let panel = open()
            cancelledPanel = panel as AnyObject
            panel.cancel()
        }
        XCTAssertNil(cancelledPanel)
        driver.respond(.chosen(["C:\\late.txt"]))
        XCTAssertEqual(results, ["cancelled"])
    }

    func testCancelWhilePresentingNeverInvokesDriver() {
        panels.open(PlatformOpenPanelRequest(), host: .modal, willPresent: { $0.cancel() }) { [self] in
            results.append(describe($0) { "\($0)" })
        }
        XCTAssertEqual(results, ["cancelled"])
        XCTAssertTrue(driver.requests.isEmpty)
        XCTAssertEqual(driver.cancelledSessions, 0)
    }

    func testCancelDuringDriverPresentCancelsReturnedSession() {
        var panelRef: PlatformPanel?
        driver.onPresent = { panelRef?.cancel() }
        _ = panels.open(PlatformOpenPanelRequest(), host: .modal, willPresent: { panelRef = $0 }) { [self] in
            results.append(describe($0) { "\($0)" })
        }
        XCTAssertEqual(results, ["cancelled"])
        XCTAssertEqual(driver.cancelledSessions, 1)
    }

    func testUnavailableDriverAndInvalidPathsFail() {
        driver.returnsNilSession = true
        open()
        driver.returnsNilSession = false
        open()
        driver.respond(.chosen(["relative\\bad.txt"]))
        XCTAssertEqual(results, ["failed", "failed"])
        XCTAssertEqual(driver.cancelledSessions, 0)
    }

    func testTeardownCancelsOutstandingPanels() {
        var owner: WindowsFilePanels? = WindowsFilePanels(driver: driver, deliver: { $0() })
        owner?.open(PlatformOpenPanelRequest(), host: .modal) { [self] in
            results.append(describe($0) { "\($0)" })
        }
        owner = nil
        XCTAssertEqual(results, ["cancelled"])
        XCTAssertEqual(driver.cancelledSessions, 1)
    }

    func testClosingParentWindowCancelsOnlyItsSheetPanel() {
        let window = FakeWindow(windowHandle: 42)
        panels.open(PlatformOpenPanelRequest(), host: .sheet(window: window)) { [self] in
            results.append(describe($0) { _ in "sheet" })
        }
        XCTAssertEqual(driver.requests.last?.ownerWindowHandle, 42)
        open()
        window.close()
        window.close()
        XCTAssertEqual(results, ["cancelled"])
        XCTAssertEqual(driver.cancelledSessions, 1)
        XCTAssertEqual(window.observers, 0)
        driver.respond(.chosen(["C:\\modal.txt"]), at: 1)
        XCTAssertEqual(results, ["cancelled", "file:///C:/modal.txt"])
    }

    func testCancelRacingCompletionCompletesExactlyOnce() {
        for _ in 0..<500 {
            let driver = FakeDriver()
            let panels = WindowsFilePanels(driver: driver, deliver: { $0() })
            let lock = NSLock()
            var outcomes: [String] = []
            let panel = panels.open(PlatformOpenPanelRequest(), host: .modal) { result in
                lock.withLock { outcomes.append(describe(result) { _ in "chosen" }) }
            }
            DispatchQueue.concurrentPerform(iterations: 2) { index in
                if index == 0 {
                    panel.cancel()
                } else {
                    driver.respond(.chosen(["C:\\race.txt"]))
                }
            }
            XCTAssertEqual(outcomes.count, 1)
            XCTAssertEqual(driver.cancelledSessions, outcomes == ["cancelled"] ? 1 : 0)
        }
    }

    @discardableResult
    private func open(_ request: PlatformOpenPanelRequest = PlatformOpenPanelRequest()) -> PlatformPanel {
        panels.open(request, host: .modal) { [self] in
            results.append(describe($0) { $0.map(\.absoluteString).joined(separator: ",") })
        }
    }
}

private func describe<Value>(_ result: PlatformPanelResult<Value>, _ value: (Value) -> String) -> String {
    switch result {
    case let .chosen(chosen): return value(chosen)
    case .cancelled: return "cancelled"
    case .failed: return "failed"
    }
}

private final class FakeWindow: WindowsParentWindow {
    let windowHandle: UInt64
    private let lock = NSLock()
    private var handlers: [UInt64: () -> Void] = [:]
    private var nextID: UInt64 = 0

    init(windowHandle: UInt64) { self.windowHandle = windowHandle }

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

private final class FakeSession: WindowsFileDialogSession {
    private let onCancel: () -> Void
    init(onCancel: @escaping () -> Void) { self.onCancel = onCancel }
    func cancel() { onCancel() }
}

private final class FakeDriver: WindowsFileDialogDriver {
    private let lock = NSLock()
    var requests: [WindowsFileDialogRequest] = []
    private var completions: [(WindowsFileDialogResponse) -> Void] = []
    private var cancelCount = 0
    var returnsNilSession = false
    var immediateResponse: WindowsFileDialogResponse?
    var onPresent: (() -> Void)?

    var cancelledSessions: Int { lock.withLock { cancelCount } }

    func present(_ request: WindowsFileDialogRequest, completion: @escaping (WindowsFileDialogResponse) -> Void) -> WindowsFileDialogSession? {
        let (returnsNil, immediate, hook) = lock.withLock { () -> (Bool, WindowsFileDialogResponse?, (() -> Void)?) in
            requests.append(request)
            completions.append(completion)
            return (returnsNilSession, immediateResponse, onPresent)
        }
        if let hook { hook() }
        if returnsNil { return nil }
        if let immediate { completion(immediate) }
        return FakeSession { [self] in
            lock.withLock { cancelCount += 1 }
        }
    }

    func respond(_ response: WindowsFileDialogResponse, at index: Int? = nil) {
        let completion: ((WindowsFileDialogResponse) -> Void)? = lock.withLock {
            guard !completions.isEmpty else { return nil }
            let target = index ?? (completions.count - 1)
            return completions.indices.contains(target) ? completions[target] : nil
        }
        completion?(response)
    }
}
