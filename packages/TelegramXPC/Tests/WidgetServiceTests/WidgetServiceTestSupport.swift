import AppKit
import PlatformServices
import WidgetEngineContract
import WidgetRenderContract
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
    let helpers = HeadlessIsolatedHelpers()
    let transport: IsolatedService
    let channels: IsolatedChannels
    var launches: Int { helpers.launchCount(of: WidgetServiceHelper.name) }

    init(installFactories: Bool = true) {
        QuickJSBackend.useNovaEverywhere()
        let transport = IsolatedTransport(helper: WidgetServiceHelper.helper, backend: helpers)
        self.transport = transport
        channels = WidgetServiceHelper.channels { transport }
        helpers.handleChannels(WidgetServiceHelper.name) {
            let engines = WidgetEngineService(resources: .shared), renders = WidgetRenderService()
            engines.requiresSandbox = false
            engines.requiredBackend = .nova
            renders.requiresSandbox = false
            return WidgetService.host(engines: engines, renders: renders)
        }
        helpers.handle(WidgetServiceHelper.name) { request, answer in
            DispatchQueue.global(qos: .userInitiated).async {
                switch WidgetService.decodePayload(request, { false }) {
                case let .success(reply): answer(.reply(reply))
                case let .failure(code): answer(.failure(code))
                }
            }
        }
        if installFactories {
            WidgetEngineXPC.install(channels: channels)
            RemoteWidgetRenderer.channels = channels
        }
    }

    func crash() { helpers.crash(WidgetServiceHelper.name) }

    func tearDown() {
        SandboxEngine.remoteChannelFactory = nil
        WidgetValidators.factory = nil
        RemoteWidgetRenderer.channels = nil
        crash()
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

final class StubValidatorService {
    private let reply: WidgetValidatorReply?
    private let helpers = HeadlessIsolatedHelpers()
    private var held: [(Data) -> Void] = []
    let channels: IsolatedChannels

    init(reply: WidgetValidatorReply? = nil) {
        self.reply = reply
        let transport = IsolatedTransport(helper: WidgetServiceHelper.helper, backend: helpers)
        channels = WidgetServiceHelper.channels { transport }
        helpers.handleChannels(WidgetServiceHelper.name) { [weak self] in
            WidgetServiceHelper.host { _, _ in IsolatedChannel.Handlers(onMessage: { self?.receive($0) }, onEnd: {}) }
        }
    }

    private func receive(_ message: IsolatedChannel.Message) {
        guard let answer = message.reply else { return }
        if message.kind == WidgetValidatorCall.open.rawValue { return answer(WidgetEngineWire.encode(text: nil)) }
        if let reply { answer(WidgetValidatorXPCInterface.encode(reply)) } else { held.append(answer) }
    }
}
