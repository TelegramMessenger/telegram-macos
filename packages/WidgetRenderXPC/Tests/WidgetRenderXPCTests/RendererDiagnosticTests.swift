import AppKit
import XCTest
import WidgetSandbox
import WidgetSandboxNova
@testable import WidgetRenderXPC
@testable import WidgetRenderServer

final class RendererDiagnosticTests: XCTestCase {
    private func withRenderer(_ body: (RemoteWidgetRenderer) -> Void) {
        _ = NSApplication.shared
        let service = StubRenderService()
        defer { service.listener.invalidate() }
        let renderer = RemoteWidgetRenderer(connection: NSXPCConnection(listenerEndpoint: service.listener.endpoint), theme: "light", width: 32, selectsTextByDefault: false)
        defer { renderer.destroy() }
        withExtendedLifetime(service) { body(renderer) }
    }

    private func drain(_ receiver: Receiver) {
        XCTAssertTrue(spinMain(until: { receiver.budget.pending.blocks == 0 }, timeout: 2, step: 0.001))
        XCTAssertEqual(receiver.budget.pending.blocks, 0)
        XCTAssertEqual(receiver.budget.pending.bytes, 0)
    }

    private func residentBytes() -> UInt64 {
        widgetTaskBytes(mach_task_basic_info_data_t.self, flavor: task_flavor_t(MACH_TASK_BASIC_INFO), field: \.resident_size)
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

    func testDiagRateLimitCapsDelivery() {
        withRenderer { renderer in
            var diags = 0
            renderer.onDiag = { _, _ in diags += 1 }
            let receiver = renderer.receiver
            let detail = String(repeating: "x", count: 4096)
            for _ in 0 ..< (Receiver.maxDiagsPerSecond * 4) {
                receiver.diag("k", detail: detail)
            }
            drain(receiver)
            XCTAssertLessThanOrEqual(diags, Receiver.maxDiagsPerSecond + Receiver.maxPendingDiags)
        }
    }

    func testDiagKindsCapHostState() throws {
        QuickJSBackend.useNovaEverywhere()
        let service = StubRenderService()
        defer { service.listener.invalidate() }
        var made: RemoteWidgetRenderer?
        let host = try WidgetHost(html: "<div>a</div>", theme: WidgetTheme(), width: 320, options: WidgetHost.Options(), rendererFactory: { _, theme, width in
            let renderer = RemoteWidgetRenderer(connection: NSXPCConnection(listenerEndpoint: service.listener.endpoint), theme: theme, width: width, selectsTextByDefault: false)
            made = renderer
            return renderer
        })
        defer { host.destroy() }
        let renderer = try XCTUnwrap(made)
        let detail = String(repeating: "x", count: 4000)
        for i in 0 ..< (WidgetHost.maxDiagKinds + 64) {
            renderer.receiver.diag("k\(i)", detail: detail)
            if i % 16 == 15 { drain(renderer.receiver) }
        }
        drain(renderer.receiver)
        XCTAssertLessThanOrEqual(host.diagnostics.diags.count, WidgetHost.maxDiagKinds + 8)
    }
}
