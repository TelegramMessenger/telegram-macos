import Foundation
import WidgetSandbox
import WidgetRenderXPC

final class FloodChannel: SandboxRemoteChannel {
    var sink: SandboxRemoteSink?
    var calls: [String] = []
    var answers: [(Int, SandboxRemoteOutcome)] = []
    var closed = false
    func attach(_ sink: SandboxRemoteSink) { self.sink = sink }
    func prewarm(features: Set<String>) { calls.append("prewarm") }
    func start(html: String, config: SandboxConfig) { calls.append("start") }
    func event(_ json: String) { calls.append("event") }
    func activationEvent(_ json: String, gesture: Int) { calls.append("activation:\(gesture)") }
    func frame(_ time: Double) { calls.append("frame") }
    func viewport(innerWidth: Double, innerHeight: Double, dpr: Double) { calls.append("viewport") }
    func resize(_ entriesJson: String) { calls.append("resize") }
    func theme(_ theme: String, params: [String: String]) { calls.append("theme") }
    func contentSafeArea(_ area: WidgetContentSafeArea) { calls.append("safeArea") }
    func setData(_ data: WidgetData) { calls.append("data") }
    func setVisible(_ visible: Bool) { calls.append("visible:\(visible)") }
    func pressBegan() { calls.append("press") }
    func pressEnded() { calls.append("release") }
    func stop(reason: String) { calls.append("stop:\(reason)") }
    func answer(request id: Int, outcome: SandboxRemoteOutcome) { answers.append((id, outcome)) }
    func morph(html: String, completion: @escaping (Bool) -> Void) { completion(true) }
    func evaluateTrusted(_ code: String, completion: @escaping (String?) -> Void) { completion("{\"ok\":true}") }
    func collectGarbage() {}
    func close() { closed = true }
}

final class OutboundFloodService: NSObject, NSXPCListenerDelegate, WidgetRenderServiceXPC {
    private let lock = NSLock()
    private var received = 0
    private var marked = false
    var messages: Int { lock.lock(); defer { lock.unlock() }; return received }
    var hasMarker: Bool { lock.lock(); defer { lock.unlock() }; return marked }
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
        received += 1
        if json == "outbound-marker" { marked = true }
        lock.unlock()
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


