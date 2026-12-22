import Foundation
import PlatformLinux
import PlatformServices
import XCTest

final class PortalFilePanelsTests: XCTestCase {
    private let bus = FakeBus()
    private var results: [String] = []
    private lazy var panels = PortalFilePanels(bus: bus, deliver: { $0() })

    func testChosenFilesKeepTheirOrder() {
        open(PlatformOpenPanelRequest(allowsMultipleSelection: true))
        XCTAssertEqual(bus.sent.map(\.method), [.open])
        bus.reply()
        bus.respond(PortalFileChooserResponse(code: 0, uris: ["file:///b", "file:///%D0%B0", "file:///b"]))
        bus.respond(PortalFileChooserResponse(code: 1, uris: []))
        XCTAssertEqual(results, ["/b,/а,/b"])
        XCTAssertEqual(bus.closed, [])
        XCTAssertEqual(bus.observers, 0)
    }

    func testFolderAndSaveRequests() {
        open(PlatformOpenPanelRequest(canChooseFiles: false, canChooseDirectories: true))
        XCTAssertEqual(bus.sent.last?.options["directory"], .flag(true))
        bus.reply()
        bus.respond(PortalFileChooserResponse(code: 0, uris: ["file:///folder"]))
        panels.save(PlatformSavePanelRequest(nameFieldStringValue: "a.txt"), host: .modal) { [self] in results.append(describe($0) { $0.path }) }
        XCTAssertEqual(bus.sent.last?.method, .save)
        bus.reply()
        bus.respond(PortalFileChooserResponse(code: 0, uris: ["file:///a.txt"]))
        XCTAssertEqual(results, ["/folder", "/a.txt"])
        XCTAssertEqual(bus.observers, 0)
    }

    func testAResponseBeforeTheReplyIsKept() {
        open()
        bus.respond(PortalFileChooserResponse(code: 0, uris: ["file:///a"]))
        bus.reply()
        XCTAssertEqual(results, ["/a"])
        XCTAssertEqual(bus.closed, [])
        XCTAssertEqual(bus.observers, 0)
    }

    func testAnUnexpectedHandleIsFollowed() {
        let panel = open()
        bus.reply(handle: "/other")
        bus.respond(PortalFileChooserResponse(code: 0, uris: ["file:///a"]), handle: "/other")
        panel.cancel()
        XCTAssertEqual(results, ["/a"])
        XCTAssertEqual(bus.closed, [])
        XCTAssertEqual(bus.observers, 0)
    }

    func testActualResponseDuringPredictedHandleRemovalIsDelivered() {
        bus.onResponseRemoved = { [weak bus] handle in
            if handle != "/actual" {
                bus?.respond(PortalFileChooserResponse(code: 0, uris: ["file:///chosen"]), handle: "/actual")
            }
        }
        open()
        bus.reply(handle: "/actual")
        XCTAssertEqual(results, ["/chosen"])
        XCTAssertEqual(bus.observers, 0)
        XCTAssertEqual(bus.closed, [])
    }

    func testQueuedCallbackForPredictedHandleIsIgnoredAfterActualHandleArrives() throws {
        open()
        let stale = try XCTUnwrap(bus.captureHandler())
        bus.reply(handle: "/other")
        XCTAssertEqual(bus.observers, 2)
        stale(PortalFileChooserResponse(code: 0, uris: ["file:///stale"]))
        XCTAssertEqual(results, [])
        bus.respond(PortalFileChooserResponse(code: 0, uris: ["file:///a"]), handle: "/other")
        XCTAssertEqual(results, ["/a"])
        XCTAssertEqual(bus.observers, 0)
    }

    func testCancelClosesTheRequestOnce() {
        let panel = open()
        bus.reply(handle: "/request")
        panel.cancel()
        panel.cancel()
        bus.respond(PortalFileChooserResponse(code: 0, uris: ["file:///a"]), handle: "/request")
        XCTAssertEqual(results, ["cancelled"])
        XCTAssertEqual(bus.closed, ["/request"])
        XCTAssertEqual(bus.observers, 0)
    }

    func testCancelBeforeTheReplyClosesTheRequestWhenItArrives() {
        open().cancel()
        XCTAssertEqual(results, ["cancelled"])
        XCTAssertEqual(bus.closed, [])
        bus.reply(handle: "/late")
        XCTAssertEqual(bus.closed, ["/late"])
        XCTAssertEqual(bus.observers, 0)
    }

    func testCancelWhilePresentingSendsNothing() {
        panels.open(PlatformOpenPanelRequest(), host: .modal, willPresent: { $0.cancel() }) { [self] in results.append(describe($0) { "\($0)" }) }
        XCTAssertEqual(results, ["cancelled"])
        XCTAssertTrue(bus.sent.isEmpty)
        XCTAssertEqual(bus.observers, 0)
    }

    func testARejectedCallAndServiceLossFail() {
        open()
        bus.reply(handle: nil)
        open()
        bus.reply()
        open()
        bus.lose()
        XCTAssertEqual(results, ["failed", "failed", "failed"])
        XCTAssertEqual(bus.closed, [])
        XCTAssertEqual(bus.observers, 0)
    }

    func testUnsupportedSchemesFail() {
        open()
        bus.reply()
        bus.respond(PortalFileChooserResponse(code: 0, uris: ["https://example.com/a"]))
        XCTAssertEqual(results, ["failed"])
    }

    func testTeardownClosesOutstandingRequests() {
        var owner: PortalFilePanels? = PortalFilePanels(bus: bus, deliver: { $0() })
        owner?.open(PlatformOpenPanelRequest(), host: .modal) { [self] in results.append(describe($0) { "\($0)" }) }
        bus.reply(handle: "/request")
        owner = nil
        XCTAssertEqual(results, ["cancelled"])
        XCTAssertEqual(bus.closed, ["/request"])
        XCTAssertEqual(bus.observers, 0)
    }

    func testClosingTheParentCancelsItsPanelOnly() {
        let window = Window()
        panels.open(PlatformOpenPanelRequest(), host: .sheet(window: window)) { [self] in results.append(describe($0) { _ in "sheet" }) }
        XCTAssertEqual(bus.sent.last?.parent, "x11:2b")
        bus.reply(handle: "/sheet")
        open()
        bus.reply()
        window.close()
        window.close()
        XCTAssertEqual(results, ["cancelled"])
        XCTAssertEqual(bus.closed, ["/sheet"])
        XCTAssertEqual(window.observers, 0)
        bus.respond(PortalFileChooserResponse(code: 0, uris: ["file:///a"]))
        XCTAssertEqual(results, ["cancelled", "/a"])
        XCTAssertEqual(bus.observers, 0)
    }

    func testCancelRacingAResponseCompletesOnce() {
        for _ in 0..<500 {
            let bus = FakeBus()
            let panels = PortalFilePanels(bus: bus, deliver: { $0() })
            let lock = NSLock()
            var outcomes: [String] = []
            let panel = panels.open(PlatformOpenPanelRequest(), host: .modal) { result in
                lock.withLock { outcomes.append(describe(result) { _ in "chosen" }) }
            }
            bus.reply(handle: "/request")
            DispatchQueue.concurrentPerform(iterations: 2) { index in
                if index == 0 { panel.cancel() } else { bus.respond(PortalFileChooserResponse(code: 0, uris: ["file:///a"]), handle: "/request") }
            }
            XCTAssertEqual(outcomes.count, 1)
            XCTAssertEqual(bus.closed, outcomes == ["cancelled"] ? ["/request"] : [])
            XCTAssertEqual(bus.observers, 0)
        }
    }

    @discardableResult private func open(_ request: PlatformOpenPanelRequest = PlatformOpenPanelRequest()) -> PlatformPanel {
        panels.open(request, host: .modal) { [self] in results.append(describe($0) { $0.map(\.path).joined(separator: ",") }) }
    }
}

private func describe<Value>(_ result: PlatformPanelResult<Value>, _ value: (Value) -> String) -> String {
    switch result {
    case let .chosen(chosen): return value(chosen)
    case .cancelled: return "cancelled"
    case .failed: return "failed"
    }
}

private final class Window: PortalParentWindow {
    let portalIdentifier = "x11:2b"
    private var handlers: [UUID: () -> Void] = [:]

    var observers: Int { handlers.count }

    func observeClose(_ handler: @escaping () -> Void) -> PlatformObservation {
        let id = UUID()
        handlers[id] = handler
        return PlatformBlockObservation { [weak self] in self?.handlers[id] = nil }
    }

    func close() { Array(handlers.values).forEach { $0() } }
}

private final class FakeBus: PortalBus {
    let uniqueName = ":1.7"
    private let lock = NSLock()
    var onResponseRemoved: ((String) -> Void)?
    private var responses: [UUID: (handle: String, handler: (PortalFileChooserResponse) -> Void)] = [:]
    private var losses: [UUID: () -> Void] = [:]
    private var replies: [(String?) -> Void] = []
    private(set) var sent: [PortalFileChooserRequest] = []
    private(set) var closed: [String] = []

    var observers: Int { lock.withLock { responses.count + losses.count } }

    private var expectedHandle: String? {
        guard case let .string(token)? = sent.last?.options["handle_token"] else { return nil }
        return PortalFileChooserRequest.handlePath(sender: uniqueName, token: token)
    }

    func onResponse(handle: String, _ handler: @escaping (PortalFileChooserResponse) -> Void) -> PlatformObservation {
        let id = UUID()
        lock.withLock { responses[id] = (handle, handler) }
        return PlatformBlockObservation { [self] in
            lock.withLock { responses[id] = nil }
            onResponseRemoved?(handle)
        }
    }

    func onServiceLoss(_ handler: @escaping () -> Void) -> PlatformObservation {
        let id = UUID()
        lock.withLock { losses[id] = handler }
        return PlatformBlockObservation { [self] in lock.withLock { losses[id] = nil } }
    }

    func send(_ request: PortalFileChooserRequest, reply: @escaping (String?) -> Void) {
        sent.append(request)
        replies.append(reply)
    }

    func close(handle: String) { lock.withLock { closed.append(handle) } }

    func reply() { reply(handle: expectedHandle) }
    func reply(handle: String?) { replies.removeLast()(handle) }

    func captureHandler() -> ((PortalFileChooserResponse) -> Void)? {
        let target = expectedHandle
        return lock.withLock { responses.values.first { $0.handle == target }?.handler }
    }

    func respond(_ response: PortalFileChooserResponse, handle: String? = nil) {
        let target = handle ?? expectedHandle
        lock.withLock { responses.values.filter { $0.handle == target }.map(\.handler) }.forEach { $0(response) }
    }

    func lose() { lock.withLock { Array(losses.values) }.forEach { $0() } }
}
