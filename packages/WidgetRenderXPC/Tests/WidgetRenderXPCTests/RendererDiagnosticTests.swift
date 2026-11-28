import AppKit
import XCTest
@testable import WidgetRenderXPC

final class RendererDiagnosticTests: XCTestCase {
    private final class Service: NSObject, NSXPCListenerDelegate, WidgetRenderServiceXPC {
        func listener(_ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
            connection.exportedInterface = WidgetRenderXPCInterface.service()
            connection.exportedObject = self
            connection.resume()
            return true
        }
        func open(theme: String, width: Double, scale: Double, settings: Data, reply: @escaping (String?) -> Void) { reply(nil) }
        func prewarm(width: Double, scale: Double) {}
        func load() {}
        func send(_ json: String) {}
        func setTheme(_ theme: String) {}
        func setVisible(_ visible: Bool) {}
        func setSize(width: Double, height: Double, scale: Double) {}
        func setViewport(top: Double, height: Double) {}
        func update(settings: Data) {}
        func input(_ event: Data) {}
        func ask(_ request: Data, reply: @escaping (Data) -> Void) { reply(Data()) }
        func shown(frame: Int) {}
        func destroy() {}
    }

    private func withRenderer(_ body: (RemoteWidgetRenderer) -> Void) {
        _ = NSApplication.shared
        let service = Service()
        let listener = NSXPCListener.anonymous()
        listener.delegate = service
        listener.resume()
        defer { listener.invalidate() }
        let renderer = RemoteWidgetRenderer(connection: NSXPCConnection(listenerEndpoint: listener.endpoint), theme: "light", width: 32, selectsTextByDefault: false)
        defer { renderer.destroy() }
        withExtendedLifetime(service) { body(renderer) }
    }

    private func drain(_ receiver: Receiver) {
        let deadline = Date().addingTimeInterval(2)
        while receiver.budget.pending.blocks > 0, Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.001))
        }
        XCTAssertEqual(receiver.budget.pending.blocks, 0)
        XCTAssertEqual(receiver.budget.pending.bytes, 0)
    }

    private func residentBytes() -> UInt64 {
        var info = mach_task_basic_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<mach_task_basic_info_data_t>.size / MemoryLayout<natural_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(MACH_TASK_BASIC_INFO), $0, &count) }
        }
        return result == KERN_SUCCESS ? UInt64(info.resident_size) : 0
    }

    func testStalledMainQueueGraphemeFloodBoundsRetainedBytes() {
        checkStalledMainQueueGraphemeFlood(bridged: false)
    }

    func testStalledMainQueueBridgedGraphemeFloodBoundsRetainedBytes() {
        checkStalledMainQueueGraphemeFlood(bridged: true)
    }

    private func checkStalledMainQueueGraphemeFlood(bridged: Bool) {
        withRenderer { renderer in
            let receiver = renderer.receiver
            let callback: (String, String) -> Void = bridged ? { (receiver as WidgetRenderClientXPC).diag($0, detail: $1) } : { receiver.diag($0, detail: $1) }
            var delivered = 0
            var retainedBytes = 0
            renderer.onDiag = { kind, detail in
                delivered += 1
                retainedBytes += kind.utf8.count + detail.utf8.count
                XCTAssertLessThanOrEqual(kind.utf8.count, 128)
                XCTAssertLessThanOrEqual(detail.utf8.count, 4096)
                XCTAssertFalse(kind.contains("\u{fffd}"))
                XCTAssertFalse(detail.contains("\u{fffd}"))
            }
            let finished = DispatchSemaphore(value: 0)
            let before = residentBytes()
            DispatchQueue.global().async {
                for index in 0 ..< 48 {
                    autoreleasepool {
                        callback("k\(index)" + String(repeating: "\u{301}", count: 1 << 20), "d\(index)" + String(repeating: "\u{302}", count: 1 << 20))
                    }
                }
                finished.signal()
            }
            XCTAssertEqual(finished.wait(timeout: .now() + 10), .success)
            let growth = Int64(residentBytes()) - Int64(before)
            let pending = receiver.budget.pending
            print("Renderer diagnostic flood: \(pending.blocks) pending, \(pending.bytes) charged bytes, \(growth) resident growth bytes")
            XCTAssertGreaterThan(pending.blocks, 0)
            XCTAssertLessThanOrEqual(pending.blocks, 32)
            XCTAssertGreaterThan(pending.bytes, pending.blocks * Receiver.smallBlock)
            XCTAssertLessThanOrEqual(pending.bytes, 32 * (128 + 4096 + Receiver.smallBlock))
            XCTAssertLessThanOrEqual(growth, 32 << 20)
            drain(receiver)
            XCTAssertEqual(delivered, pending.blocks)
            XCTAssertGreaterThanOrEqual(pending.bytes, retainedBytes + delivered * Receiver.smallBlock)
        }
    }

    func testNormalUnicodeDiagnosticsPreserveOrderAndChargePayloadBytes() {
        withRenderer { renderer in
            let messages = [("layout", "height 42"), ("警告", "café 👩🏽‍💻"), ("", "")]
            var received: [(String, String)] = []
            renderer.onDiag = { received.append(($0, $1)) }
            for (kind, detail) in messages { renderer.receiver.diag(kind, detail: detail) }
            let payloadBytes = messages.reduce(0) { $0 + $1.0.utf8.count + $1.1.utf8.count }
            XCTAssertEqual(renderer.receiver.budget.pending.bytes, payloadBytes + messages.count * Receiver.smallBlock)
            drain(renderer.receiver)
            XCTAssertEqual(received.map { $0.0 }, messages.map { $0.0 })
            XCTAssertEqual(received.map { $0.1 }, messages.map { $0.1 })
        }
    }

    func testDestroyDropsAdmittedDiagnosticsAndReleasesBudget() {
        withRenderer { renderer in
            renderer.onDiag = { _, _ in XCTFail("diagnostic after destruction") }
            renderer.receiver.diag("layout", detail: "pending")
            renderer.destroy()
            drain(renderer.receiver)
            renderer.receiver.diag("layout", detail: "late")
            XCTAssertEqual(renderer.receiver.budget.pending.blocks, 0)
        }
    }
}
