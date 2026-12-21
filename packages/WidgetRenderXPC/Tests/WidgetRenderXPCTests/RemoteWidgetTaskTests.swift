import AppKit
import XCTest
import WidgetSandbox
import WidgetSandboxProtocol
import TwidgetRenderer
@testable import WidgetRenderXPC

final class RemoteWidgetTaskTests: XCTestCase {
    private func withTaskService(_ body: (RemoteWidgetRenderer, TaskRenderer, StubRenderService, LiteHTMLWidgetRenderer, XCTestExpectation) throws -> Void) throws {
        _ = NSApplication.shared
        let completed = expectation(description: "task reached native renderer")
        let native = LiteHTMLWidgetRenderer(theme: "light", width: 320)
        native.load()
        defer { native.destroy() }
        let service = StubRenderService()
        service.onSend = { json in
            DispatchQueue.main.async {
                native.send(json)
                if json == "{\"type\":\"endTask\"}" { completed.fulfill() }
            }
        }
        defer { service.listener.invalidate() }
        let renderer = RemoteWidgetRenderer(connection: NSXPCConnection(listenerEndpoint: service.listener.endpoint), theme: "light", width: 320, selectsTextByDefault: false)
        defer { renderer.destroy() }
        try body(renderer, try XCTUnwrap(renderer as? TaskRenderer), service, native, completed)
    }

    func testTaskBoundariesSurroundOperationsAndQueriesOverXPC() throws {
        try withTaskService { renderer, task, service, _, completed in
            task.beginTask()
            renderer.send(ops: [WidgetOp(["op": "el", "id": 1, "tag": "p", "attrs": []])])
            renderer.send("{\"type\":\"query\",\"qid\":7,\"query\":{\"q\":\"viewport\"}}")
            task.endTask()
            wait(for: [completed], timeout: 2)
            let types = service.messages.compactMap { (try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any])?["type"] as? String }
            XCTAssertEqual(types, ["beginTask", "ops", "query", "endTask"])
        }
    }

    func testTaskBatchCoalescesNativeLayoutAcrossXPC() throws {
        try withTaskService { renderer, task, _, native, completed in
            let before = native.layoutCount
            task.beginTask()
            renderer.send(ops: [
                WidgetOp(["op": "el", "id": 1, "tag": "body", "adopt": "body", "attrs": []]),
                WidgetOp(["op": "el", "id": 2, "tag": "p", "attrs": []]),
                WidgetOp(["op": "ins", "id": 2, "parent": 1]),
            ])
            for height in 40 ..< 56 {
                renderer.send(ops: [WidgetOp(["op": "style", "id": 2, "name": "height", "value": "\(height)px"])])
            }
            task.endTask()
            wait(for: [completed], timeout: 2)
            XCTAssertEqual(native.layoutCount - before, 1)
        }
    }
}
