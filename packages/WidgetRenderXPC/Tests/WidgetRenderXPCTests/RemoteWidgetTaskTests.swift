import AppKit
import XCTest
import WidgetSandbox
import WidgetSandboxProtocol
import TwidgetRenderer
@testable import WidgetRenderXPC

final class RemoteWidgetTaskTests: XCTestCase {
    private final class Service: NSObject, NSXPCListenerDelegate, WidgetRenderServiceXPC {
        let lock = NSLock()
        var messages: [String] = []
        let completed: XCTestExpectation
        let native = LiteHTMLWidgetRenderer(theme: "light", width: 320)
        init(completed: XCTestExpectation) { self.completed = completed; super.init(); native.load() }
        func listener(_ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
            connection.exportedInterface = WidgetRenderXPCInterface.service()
            connection.exportedObject = self
            connection.resume()
            return true
        }
        func open(theme: String, width: Double, scale: Double, settings: Data, reply: @escaping (String?) -> Void) { reply(nil) }
        func prewarm(width: Double, scale: Double) {}
        func load() {}
        func send(_ json: String) {
            lock.lock()
            messages.append(json)
            lock.unlock()
            DispatchQueue.main.async {
                self.native.send(json)
                if json == "{\"type\":\"endTask\"}" { self.completed.fulfill() }
            }
        }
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

    func testTaskBoundariesSurroundOperationsAndQueriesOverXPC() throws {
        _ = NSApplication.shared
        let completed = expectation(description: "task reached native renderer")
        let service = Service(completed: completed)
        defer { service.native.destroy() }
        let listener = NSXPCListener.anonymous()
        listener.delegate = service
        listener.resume()
        defer { listener.invalidate() }
        let renderer = RemoteWidgetRenderer(connection: NSXPCConnection(listenerEndpoint: listener.endpoint), theme: "light", width: 320, selectsTextByDefault: false)
        defer { renderer.destroy() }
        let task = try XCTUnwrap(renderer as? TaskRenderer)
        task.beginTask()
        renderer.send(ops: [WidgetOp(["op": "el", "id": 1, "tag": "p", "attrs": []])])
        renderer.send("{\"type\":\"query\",\"qid\":7,\"query\":{\"q\":\"viewport\"}}")
        task.endTask()
        wait(for: [completed], timeout: 2)
        service.lock.lock()
        let types = service.messages.compactMap { (try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any])?["type"] as? String }
        service.lock.unlock()
        XCTAssertEqual(types, ["beginTask", "ops", "query", "endTask"])
    }

    func testTaskBatchCoalescesNativeLayoutAcrossXPC() throws {
        _ = NSApplication.shared
        let completed = expectation(description: "batched native layout completed")
        let service = Service(completed: completed)
        defer { service.native.destroy() }
        let listener = NSXPCListener.anonymous()
        listener.delegate = service
        listener.resume()
        defer { listener.invalidate() }
        let renderer = RemoteWidgetRenderer(connection: NSXPCConnection(listenerEndpoint: listener.endpoint), theme: "light", width: 320, selectsTextByDefault: false)
        defer { renderer.destroy() }
        let before = service.native.layoutCount
        let task = try XCTUnwrap(renderer as? TaskRenderer)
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
        XCTAssertEqual(service.native.layoutCount - before, 1)
    }
}
