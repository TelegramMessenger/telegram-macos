import AppKit
import XCTest
import WidgetSandbox
import WidgetSandboxProtocol
import WidgetSandboxNova
@testable import WidgetEngineXPC
@testable import WidgetEngineServer
@testable import WidgetRenderXPC
@testable import WidgetRenderServer
@testable import WidgetServiceServer

func pumpWidgetMain(_ seconds: TimeInterval = 10, until condition: () -> Bool) {
    let deadline = Date().addingTimeInterval(seconds)
    while !condition() && Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.005)) }
}

final class WidgetServiceTestRig {
    let service: WidgetService
    let listener = NSXPCListener.anonymous()
    var endpoint: NSXPCListenerEndpoint { listener.endpoint }

    init(installFactories: Bool = true) {
        QuickJSBackend.useNovaEverywhere()
        let engines = WidgetEngineService(resources: .shared); engines.requiresSandbox = false; engines.requiredBackend = .nova
        let renders = WidgetRenderService(); renders.requiresSandbox = false
        service = WidgetService(engines: engines, renders: renders)
        listener.delegate = service; listener.resume()
        if installFactories {
            let ep = listener.endpoint
            SandboxEngine.remoteChannelFactory = { WidgetEngineXPCChannel(endpoint: ep, features: $0, backend: $1) }
            WidgetValidators.factory = { theme, _, shared, onDiag in RemoteWidgetValidator(endpoint: ep, theme: theme, shared: shared, onDiag: onDiag) }
            RemoteWidgetRenderer.endpoint = ep
        }
    }

    func tearDown() {
        SandboxEngine.remoteChannelFactory = nil; WidgetValidators.factory = nil; RemoteWidgetRenderer.endpoint = nil
        service.invalidateAll(); listener.invalidate()
    }

    static func offscreenWindow(rect: NSRect = NSRect(x: 0, y: 0, width: 360, height: 400)) -> NSWindow {
        let w = NSWindow(contentRect: rect, styleMask: [.borderless], backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false; w.alphaValue = 0.01; w.orderFrontRegardless()
        return w
    }
}

final class ServiceRendererProbe: Renderer {
    let view = PlatformView(frame: CGRect(x: 0, y: 0, width: 300, height: 100))
    var onMessage: ((String) -> Void)?, onDiag: ((String, String) -> Void)?, log = ""
    func load() { onMessage?("{\"type\":\"ready\"}") }
    func send(_ json: String) {
        log += json
        guard let msg = try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any],
              msg["type"] as? String == "query", let id = msg["qid"] as? Int else { return }
        onMessage?("{\"type\":\"result\",\"qid\":\(id),\"result\":{\"x\":0,\"y\":0,\"width\":100,\"height\":20,\"offsetHeight\":20}}")
    }
    func setTheme(_ theme: String) {}; func evaluate(_ script: String, completion: @escaping (String?) -> Void) { completion(nil) }; func destroy() {}
}

final class StubValidatorService: NSObject, NSXPCListenerDelegate, WidgetValidatorServiceXPC {
    var reply: WidgetValidatorReply?, held: [Any] = []
    let listener = NSXPCListener.anonymous()
    var endpoint: NSXPCListenerEndpoint { listener.endpoint }
    init(reply: WidgetValidatorReply? = nil) { self.reply = reply; super.init(); listener.delegate = self; listener.resume() }
    func invalidate() { listener.invalidate() }
    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection c: NSXPCConnection) -> Bool {
        c.exportedInterface = WidgetValidatorXPCInterface.service(); c.exportedObject = self; c.resume(); return true
    }
    func validatorOpen(theme: String, shared: Bool, icons: Bool, reply: @escaping (String?) -> Void) { reply(nil) }
    func validatorSend(_ request: Data) {}
    func validatorCall(_ request: Data, reply: @escaping (Data) -> Void) {
        if let fixed = self.reply { reply(WidgetValidatorXPCInterface.encode(fixed)) } else { held.append(reply) }
    }
}
