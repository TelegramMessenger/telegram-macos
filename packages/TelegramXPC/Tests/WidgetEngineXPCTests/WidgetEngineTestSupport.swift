import XCTest
import WidgetSandbox
import WidgetSandboxProtocol
@testable import WidgetEngineXPC

func pumpMain(_ seconds: TimeInterval = 5, until condition: () -> Bool) {
    let deadline = Date().addingTimeInterval(seconds)
    while !condition() && Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.005)) }
}

final class TestRendererProbe: Renderer {
    let view = PlatformView(frame: CGRect(x: 0, y: 0, width: 300, height: 100))
    var onMessage: ((String) -> Void)?, onDiag: ((String, String) -> Void)?
    var ready = true, answerQueries = true, log = "", queries = 0, renderAcknowledgements = 0
    func load() { if ready { onMessage?("{\"type\":\"ready\"}") } }
    func send(_ json: String) {
        log += json
        if json.contains("\"qid\":-1") { renderAcknowledgements += 1 }
        guard answerQueries, let msg = try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any],
              msg["type"] as? String == "query", let id = msg["qid"] as? Int else { return }
        queries += 1
        onMessage?("{\"type\":\"result\",\"qid\":\(id),\"result\":{\"x\":0,\"y\":0,\"width\":100,\"height\":20,\"offsetHeight\":20}}")
    }
    func setTheme(_ theme: String) {}
    func evaluate(_ script: String, completion: @escaping (String?) -> Void) { completion(nil) }
    func destroy() {}
}

class StubWidgetEngineService: NSObject, NSXPCListenerDelegate, WidgetEngineServiceXPC {
    private let lock = NSLock()
    private var accepted: [NSXPCConnection] = [], ended: Set<ObjectIdentifier> = [], heldPings: [(Int32) -> Void] = []
    var answersPings = false, answersOperations = true, answeredProcessIdentifier = ProcessInfo.processInfo.processIdentifier
    var count: Int { lock.lock(); defer { lock.unlock() }; return accepted.count }
    func isEnded(_ index: Int) -> Bool { lock.lock(); defer { lock.unlock() }; return ended.contains(ObjectIdentifier(accepted[index])) }
    private func connection(_ index: Int) -> NSXPCConnection { lock.lock(); defer { lock.unlock() }; return accepted[index] }
    func client(_ index: Int) -> WidgetEngineClientXPC? { connection(index).remoteObjectProxy as? WidgetEngineClientXPC }
    func crash(_ index: Int) { connection(index).invalidate() }

    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
        connection.exportedInterface = WidgetEngineXPCInterface.service()
        connection.remoteObjectInterface = WidgetEngineXPCInterface.client()
        connection.exportedObject = self
        let key = ObjectIdentifier(connection)
        connection.invalidationHandler = { [weak self] in guard let self else { return }; self.lock.lock(); self.ended.insert(key); self.lock.unlock() }
        lock.lock(); accepted.append(connection); lock.unlock()
        connection.resume()
        return true
    }

    func ping(_ reply: @escaping (Int32) -> Void) {
        lock.lock(); let a = answersPings, pid = answeredProcessIdentifier; if !a { heldPings.append(reply) }; lock.unlock()
        if a { reply(pid) }
    }
    func open(features: String, backend: String, reply: @escaping (String?) -> Void) { reply(nil) }
    func prewarm() {}; func start(html: String, config: SandboxConfigWire) {}; func event(_ json: String) {}
    func activationEvent(_ json: String, gesture: Int) {}; func frame(_ time: Double) {}; func viewport(width: Double, height: Double, dpr: Double) {}
    func resize(_ json: String) {}; func theme(_ theme: String, params: NSDictionary) {}; func contentSafeArea(_ area: Data) {}
    func setData(chatData: String?, publicData: String?) {}; func setVisible(_ visible: Bool) {}; func press(began: Bool) {}
    func stop(_ reason: String) {}; func answer(request id: Int, answered: Bool, result: String?, failure: String?) {}
    func morph(_ html: String, reply: @escaping (Bool) -> Void) { if answersOperations { reply(false) } }
    func evaluate(_ code: String, reply: @escaping (String?) -> Void) { if answersOperations { reply(nil) } }
    func collectGarbage() {}; func holdPriority(_ reply: @escaping () -> Void) { reply() }; func releasePriority() {}
}
