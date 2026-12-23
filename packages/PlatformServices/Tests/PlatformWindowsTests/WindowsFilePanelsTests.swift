import Dispatch
import Foundation
import PlatformServices
import PlatformWindows
import XCTest

final class WindowsFilePanelsTests: XCTestCase {
    private let driver = FakeDriver()
    private var results: [String] = []
    private lazy var panels = WindowsFilePanels(driver: driver, deliver: { $0() })

    func testOpenFolderAndSaveDialogs() {
        open(PlatformOpenPanelRequest(allowsMultipleSelection: true))
        XCTAssertEqual(driver.requests.map(\.mode), [.open])
        driver.respond(.chosen(["C:\\b.txt", "C:\\а.txt", "C:\\b.txt"]))
        driver.respond(.cancelled)

        open(PlatformOpenPanelRequest(canChooseFiles: false, canChooseDirectories: true))
        XCTAssertEqual(driver.requests.last?.options.contains(.pickFolders), true)
        driver.respond(.chosen(["C:\\Folder"]))

        panels.save(PlatformSavePanelRequest(nameFieldStringValue: "a.txt", allowedFileExtensions: ["txt"]), host: .modal) { [self] in
            results.append(describe($0) { $0.absoluteString })
        }
        XCTAssertEqual(driver.requests.last?.mode, .save)
        XCTAssertEqual(driver.requests.last?.fileName, "a.txt")
        driver.respond(.chosen(["C:\\a.txt"]))
        XCTAssertEqual(results, ["file:///C:/b.txt,file:///C:/%D0%B0.txt,file:///C:/b.txt", "file:///C:/Folder/", "file:///C:/a.txt"])
        XCTAssertEqual(driver.cancelledSessions, 0)
    }

    func testSynchronousCompletionCancelDuringPresentAndFailures() {
        driver.immediateResponse = .chosen(["C:\\sync.txt"])
        open()
        driver.immediateResponse = nil

        var panelRef: PlatformPanel?
        driver.onPresent = { panelRef?.cancel() }
        _ = panels.open(PlatformOpenPanelRequest(), host: .modal, willPresent: { panelRef = $0 }) { [self] in
            results.append(describe($0) { "\($0)" })
        }
        driver.onPresent = nil

        driver.returnsNilSession = true
        open()
        driver.returnsNilSession = false
        open()
        driver.respond(.chosen(["relative\\bad.txt"]))
        XCTAssertEqual(results, ["file:///C:/sync.txt", "cancelled", "failed", "failed"])
        XCTAssertEqual(driver.cancelledSessions, 1)
    }

    func testCancelledPanelIsReleasedWhileDriverRetainsLateCompletion() {
        weak var cancelledPanel: PlatformPanel?
        do {
            let panel = open()
            cancelledPanel = panel
            panel.cancel()
        }
        XCTAssertNil(cancelledPanel)
        driver.respond(.chosen(["C:\\late.txt"]))
        XCTAssertEqual(results, ["cancelled"])
        XCTAssertEqual(driver.cancelledSessions, 1)
    }

    func testFireAndForgetPanelLivesUntilTheDriverCompletes() {
        weak var activePanel: PlatformPanel?
        panels.open(PlatformOpenPanelRequest(), host: .modal, willPresent: { activePanel = $0 }) { [self] in
            results.append(describe($0) { $0.map(\.absoluteString).joined(separator: ",") })
        }
        XCTAssertNotNil(activePanel)
        driver.respond(.chosen(["C:\\selected.txt"]))
        XCTAssertNil(activePanel)
        driver.respond(.cancelled)
        XCTAssertEqual(results, ["file:///C:/selected.txt"])
        XCTAssertEqual(driver.cancelledSessions, 0)
    }

    func testSheetOwnerHandleAndParentClose() {
        let window = FakeWindow(windowHandle: 42)
        panels.open(PlatformOpenPanelRequest(), host: .sheet(window: window)) { [self] in
            results.append(describe($0) { _ in "sheet" })
        }
        XCTAssertEqual(driver.requests.last?.ownerWindowHandle, 42)
        window.close()
        XCTAssertEqual(results, ["cancelled"])
        XCTAssertEqual(driver.cancelledSessions, 1)
        XCTAssertEqual(window.observers, 0)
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
    private var handlers: [UUID: () -> Void] = [:]
    init(windowHandle: UInt64) { self.windowHandle = windowHandle }
    var observers: Int { handlers.count }
    func observeClose(_ handler: @escaping () -> Void) -> PlatformObservation {
        let id = UUID()
        handlers[id] = handler
        return PlatformBlockObservation { [weak self] in self?.handlers[id] = nil }
    }
    func close() { Array(handlers.values).forEach { $0() } }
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
        return FakeSession { [self] in lock.withLock { cancelCount += 1 } }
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
