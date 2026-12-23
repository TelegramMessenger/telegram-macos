import Foundation
import ChatModeTypes
import PlatformServices
import TelegramTheme
import TelegramContext
import InputDataUI
import LoomCore
import LoomUI
import Colors

public final class ChatVoiceTranscriptionLoom {
    public let screen: ChatInputPartScreen
    private let context: any AccountContextProtocol
    private var size: NSSize = .zero
    private(set) var state = LoomRecord()
    private var animator: LoomFrameLink?

    public init?(context: any AccountContextProtocol) {
        guard let environment = (context as? LoomUIContextProviding)?.loomUI,
              let screen = ChatInputPartScreen(.bundled(id: "chat.input.transcription.aura", bundle: ChatInputPanelBundle.bundle),
                  environment: environment, frame: .zero), screen.canAttach else { return nil }
        self.context = context
        self.screen = screen
        screen.role = "transcription"
    }

    deinit { animator?.invalidate() }

    public func show(in document: ChatInputDocumentHost) { screen.attach(to: document, role: "transcription") }

    func setListening(_ listening: Bool, animated: Bool) { update(listening ? "listen" : "stop", animated: animated) }

    func updateLevel(_ level: CGFloat) { update("level", level.isFinite ? level : 0) }

    public func updateLayout(frame: NSRect, transition: ContainedViewLayoutTransition) {
        screen.updateStandaloneFrame(frame, transition: transition)
        guard size != frame.size else { return }
        size = frame.size
        update("layout")
    }

    public func hide(animated: Bool) {
        let remove = {
            self.screen.handle("update", [["on": false, "w": 0, "h": 0]])
            self.screen.detach()
        }
        guard animated else { return remove() }
        update("hide", animated: true)
        guard let duration = state["fade"]?.asDouble, duration > 0 else { return remove() }
        DispatchQueue.main.asyncAfter(deadline: .now() + duration, execute: remove)
    }

    private func update(_ event: String, _ value: CGFloat = 0, animated: Bool = false) {
        let accessibility = Platform.current.accessibility, accent = theme.colors.accent.sRGB.hsb
        let next = ChatInputRootPlanner.shared.resolve("auraStep", [
            .record(state), .string(event), loomD(value), .bool(animated),
            .bool(accessibility.reduceMotion || context.isLite(.animations)), .bool(context.isLite(.blur) || accessibility.reduceTransparency),
            ["w": loomD(size.width), "h": loomD(size.height), "dark": .bool(theme.colors.isDark), "accent": [loomD(accent.hue), loomD(accent.saturation), loomD(accent.brightness)]]
        ], document: screen.documentHost, cache: false)
        guard let flow = next["flow"] else { return }
        state = next
        if flow == .bool(true), animator == nil {
            animator = LoomScreenFrames.shared.link(maxFps: 30, paused: true, { [weak self] dt in self?.update("tick", dt) })
        }
        animator?.isPaused = flow != .bool(true)
        if let aura = next["aura"], aura != .null { screen.handle("update", [aura], timing: .coalesced) }
    }
}
