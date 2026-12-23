import Foundation
import PlatformLinux
import PlatformServices
import XCTest

final class PortalFilePanelsTests: XCTestCase {
    private let bus = FakeBus()
    private var results: [String] = []
    private lazy var panels = PortalFilePanels(bus: bus, deliver: { $0() })

    func testChosenFilesFolderAndSaveRequests() {
        open(PlatformOpenPanelRequest(allowsMultipleSelection: true))
        XCTAssertEqual(bus.sent.map(\.method), [.open])
        bus.reply()
        bus.respond(PortalFileChooserResponse(code: 0, uris: ["file:///b", "file:///%D0%B0", "file:///b"]))
        bus.respond(PortalFileChooserResponse(code: 1, uris: []))

        open(PlatformOpenPanelRequest(canChooseFiles: false, canChooseDirectories: true))
        XCTAssertEqual(bus.sent.last?.options["directory"], .flag(true))
        bus.reply()
        bus.respond(PortalFileChooserResponse(code: 0, uris: ["file:///folder"]))

        panels.save(PlatformSavePanelRequest(nameFieldStringValue: "a.txt"), host: .modal) { [self] in results.append(describe($0) { $0.path }) }
        XCTAssertEqual(bus.sent.last?.method, .save)
        bus.reply()
        bus.respond(PortalFileChooserResponse(code: 0, uris: ["file:///a.txt"]))
        XCTAssertEqual(results, ["/b,/а,/b", "/folder", "/a.txt"])
        XCTAssertEqual(bus.closed, [])
        XCTAssertEqual(bus.observers, 0)
    }

    func testEarlyResponseUnexpectedHandleAndStaleCallback() {
        open()
        bus.respond(PortalFileChooserResponse(code: 0, uris: ["file:///early"]))
        bus.reply()

        let panel = open()
        let stale = bus.captureHandler()
        bus.reply(handle: "/other")
        stale(PortalFileChooserResponse(code: 0, uris: ["file:///stale"]))
        bus.respond(PortalFileChooserResponse(code: 0, uris: ["file:///a"]), handle: "/other")
        panel.cancel()
        XCTAssertEqual(results, ["/early", "/a"])
        XCTAssertEqual(bus.closed, [])
        XCTAssertEqual(bus.observers, 0)
    }

    func testCancelBeforeAndAfterReplyAndServiceLossAndUnsupportedScheme() {
        let active = open()
        bus.reply(handle: "/request")
        active.cancel()
        bus.respond(PortalFileChooserResponse(code: 0, uris: ["file:///late"]), handle: "/request")

        open().cancel()
        bus.reply(handle: "/late")

        open()
        bus.reply(handle: nil)
        open()
        bus.reply()
        open()
        bus.lose()

        open()
        bus.reply()
        bus.respond(PortalFileChooserResponse(code: 0, uris: ["https://example.com/a"]))
        XCTAssertEqual(results, ["cancelled", "cancelled", "failed", "failed", "failed", "failed"])
        XCTAssertEqual(bus.closed, ["/request", "/late"])
        XCTAssertEqual(bus.observers, 0)
    }

    func testSheetParentIdentifierAndCloseCancellation() {
        let window = Window()
        panels.open(PlatformOpenPanelRequest(), host: .sheet(window: window)) { [self] in results.append(describe($0) { _ in "sheet" }) }
        XCTAssertEqual(bus.sent.last?.parent, "x11:2b")
        bus.reply(handle: "/sheet")
        window.close()
        XCTAssertEqual(results, ["cancelled"])
        XCTAssertEqual(bus.closed, ["/sheet"])
        XCTAssertEqual(window.observers, 0)
        XCTAssertEqual(bus.observers, 0)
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
        return PlatformBlockObservation { [self] in lock.withLock { responses[id] = nil } }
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

    func captureHandler() -> (PortalFileChooserResponse) -> Void {
        let target = expectedHandle
        return lock.withLock { responses.values.first { $0.handle == target }?.handler } ?? { _ in }
    }

    func respond(_ response: PortalFileChooserResponse, handle: String? = nil) {
        let target = handle ?? expectedHandle
        lock.withLock { responses.values.filter { $0.handle == target }.map(\.handler) }.forEach { $0(response) }
    }

    func lose() { lock.withLock { Array(losses.values) }.forEach { $0() } }
}
