import QuartzCore
import InputDataUI
import LoomCore
import LoomUI
import TelegramTheme
import TelegramUtils
import PlatformServices

public final class ChatAgentGlow {
    private let screen: LoomEmbeddedScreen
    private var finished = false

    var view: LoomView { screen.view }

    public init?(host: LoomView, rect: NSRect, cornerRadius: CGFloat, environment: LoomUIEnvironment) {
        let facts = Value.record(LoomRecord([
            "w": .double(Double(rect.width)),
            "h": .double(Double(rect.height)),
            "r": .double(Double(cornerRadius)),
            "dark": .bool(theme.colors.isDark),
            "reduced": .bool(ChatAgentGlow.isReduced),
        ]))
        guard let screen = LoomEmbeddedScreen(.bundled(id: "chat.agent-glow", bundle: .module), environment: environment, account: nil, frame: rect, state: ["g": facts]) else {
            return nil
        }
        self.screen = screen
        screen.view.passesThroughNonInteractive = true
        screen.view.layer?.zPosition = 1000
        host.addSubview(screen.view)
    }

    public convenience init?(layer: CALayer, rect: NSRect, cornerRadius: CGFloat, environment: LoomUIEnvironment) {
        guard let host = layer.delegate as? LoomView else {
            return nil
        }
        self.init(host: host, rect: rect, cornerRadius: cornerRadius, environment: environment)
    }

    static var isReduced: Bool {
        return TelegramUtilsHooks.shared.isLite(.animations) || Platform.current.accessibility.reduceMotion
    }

    public func finish() {
        guard !finished else {
            return
        }
        finished = true
        screen.onEvent = { [self] name, _ in
            guard name == "finished" else {
                return
            }
            view.removeFromSuperview()
            screen.onEvent = nil
        }
        _ = screen.handle("finish", [])
    }
}
