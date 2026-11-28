import AppKit
import XCTest
import WidgetSandboxProtocol
import WidgetSandboxNova
@testable import WidgetSandbox
@testable import WidgetRenderXPC

final class RemoteWidgetOutboundTests: XCTestCase {
    private final class Channel: SandboxRemoteChannel {
        var sink: SandboxRemoteSink?
        var closed = false
        func attach(_ sink: SandboxRemoteSink) { self.sink = sink }
        func prewarm(features: Set<String>) {}
        func start(html: String, config: SandboxConfig) {}
        func event(_ json: String) {}
        func activationEvent(_ json: String, gesture: Int) {}
        func frame(_ time: Double) {}
        func viewport(innerWidth: Double, innerHeight: Double, dpr: Double) {}
        func resize(_ entriesJson: String) {}
        func theme(_ theme: String, params: [String: String]) {}
        func contentSafeArea(_ area: WidgetContentSafeArea) {}
        func setData(_ data: WidgetData) {}
        func setVisible(_ visible: Bool) {}
        func pressBegan() {}
        func pressEnded() {}
        func stop(reason: String) {}
        func answer(request id: Int, outcome: SandboxRemoteOutcome) {}
        func morph(html: String, completion: @escaping (Bool) -> Void) { completion(true) }
        func evaluateTrusted(_ code: String, completion: @escaping (String?) -> Void) { completion(nil) }
        func collectGarbage() {}
        func close() { closed = true }
    }

    private final class Service: NSObject, NSXPCListenerDelegate, WidgetRenderServiceXPC {
        private let lock = NSLock()
        private var received: [String] = []
        var messages: [String] { lock.lock(); defer { lock.unlock() }; return received }
        func listener(_ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
            connection.exportedInterface = WidgetRenderXPCInterface.service()
            connection.exportedObject = self
            connection.resume()
            return true
        }
        func open(theme: String, width: Double, scale: Double, settings: Data, reply: @escaping (String?) -> Void) { reply(nil) }
        func prewarm(width: Double, scale: Double) {}
        func load() {}
        func send(_ json: String) { lock.lock(); received.append(json); lock.unlock() }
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

    private func drain(until condition: () -> Bool) {
        let deadline = Date().addingTimeInterval(3)
        while !condition(), Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.001))
        }
        XCTAssertTrue(condition())
    }

    private func withHost(asyncValidation: Bool = false, _ body: (Channel, WidgetHost, SandboxEngine, RemoteWidgetRenderer, DispatchQueue, Service) throws -> Void) throws {
        _ = NSApplication.shared
        QuickJSBackend.useNovaEverywhere()
        let channel = Channel()
        SandboxEngine.remoteChannelFactory = { _, _ in channel }
        defer { SandboxEngine.remoteChannelFactory = nil }
        let service = Service()
        let listener = NSXPCListener.anonymous()
        listener.delegate = service
        listener.resume()
        defer { listener.invalidate() }
        let renderer = RemoteWidgetRenderer(connection: NSXPCConnection(listenerEndpoint: listener.endpoint), theme: "light", width: 320, selectsTextByDefault: false)
        var options = WidgetHost.Options()
        options.asyncValidation = asyncValidation
        let host = try WidgetHost(html: "<p>x</p>", options: options, rendererFactory: { _, _, _ in renderer })
        defer { host.destroy() }
        let engine = try XCTUnwrap(Mirror(reflecting: host).children.first { $0.label == "engine" }?.value as? SandboxEngine)
        let outbound = try XCTUnwrap(Mirror(reflecting: renderer).children.first { $0.label == "outbound" }?.value as? DispatchQueue)
        renderer.onMessage?("{\"type\":\"ready\"}")
        channel.sink?.remoteLog(level: "log", text: "ready")
        _ = engine.queue.sync { true }
        drain { host.diagnostics.logs.count == 1 }
        outbound.sync {}
        try body(channel, host, engine, renderer, outbound, service)
    }

    func testStalledOutboundRetainsCountAdmissionWhileUpstreamDrains() throws {
        try checkStalledAdmission(payload: "[]", batchSize: 16, batches: 80, exhaustsBytes: false)
    }

    func testStalledOutboundRetainsByteAdmissionWhileUpstreamDrains() throws {
        try checkStalledAdmission(payload: "[]" + String(repeating: " ", count: (1 << 20) - 2), batchSize: 2, batches: 20, exhaustsBytes: true)
    }

    private func checkStalledAdmission(payload: String, batchSize: Int, batches: Int, exhaustsBytes: Bool) throws {
        try withHost(asyncValidation: exhaustsBytes) { channel, host, engine, _, outbound, _ in
            let before = RemoteCallbackBudget.usage
            outbound.suspend()
            defer { outbound.resume(); outbound.sync {} }
            var delivered = 0
            for batch in 0 ..< batches {
                for _ in 0 ..< batchSize { channel.sink?.remoteListen(payload) }
                channel.sink?.remoteLog(level: "log", text: "batch \(batch)")
                _ = engine.queue.sync { true }
                if channel.closed { break }
                drain { host.diagnostics.logs.count == batch + 2 }
                delivered += batchSize
                XCTAssertEqual(RemoteCallbackBudget.usage.count - before.count, delivered)
                RunLoop.main.run(until: Date().addingTimeInterval(exhaustsBytes ? 0.04 : 0.005))
            }
            XCTAssertTrue(channel.closed)
            drain { host.diagnostics.dead != nil }
            let retained = RemoteCallbackBudget.usage
            XCTAssertGreaterThan(retained.count - before.count, 0)
            XCTAssertLessThanOrEqual(retained.count - before.count, RemoteCallbackBudget.maximumCount)
            XCTAssertLessThanOrEqual(retained.bytes - before.bytes, RemoteCallbackBudget.maximumBytes)
            if exhaustsBytes { XCTAssertGreaterThan(retained.bytes - before.bytes, 60 << 20) }
            host.destroy()
            XCTAssertEqual(RemoteCallbackBudget.usage.count, retained.count)
        }
        XCTAssertEqual(RemoteCallbackBudget.usage.count, 0)
        XCTAssertEqual(RemoteCallbackBudget.usage.bytes, 0)
    }

    func testOutboundDrainReleasesAdmissionAndPreservesTaskOrder() throws {
        try withHost { channel, host, engine, _, outbound, service in
            let before = RemoteCallbackBudget.usage
            outbound.suspend()
            channel.sink?.remoteTaskStarted()
            channel.sink?.remoteListen("[]")
            channel.sink?.remotePreventDefault("[]")
            channel.sink?.remoteTaskCompleted()
            channel.sink?.remoteLog(level: "log", text: "drained")
            _ = engine.queue.sync { true }
            drain { host.diagnostics.logs.count == 2 }
            XCTAssertEqual(RemoteCallbackBudget.usage.count - before.count, 4)
            outbound.resume()
            outbound.sync {}
            drain { service.messages.last == "{\"type\":\"endTask\"}" }
            let types = service.messages.compactMap { (try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any])?["type"] as? String }
            XCTAssertEqual(types.suffix(4), ["beginTask", "listen", "preventDefault", "endTask"])
            XCTAssertEqual(RemoteCallbackBudget.usage.count, before.count)
            XCTAssertEqual(RemoteCallbackBudget.usage.bytes, before.bytes)
            XCTAssertFalse(channel.closed)
            XCTAssertNil(host.diagnostics.dead)
        }
    }
}
