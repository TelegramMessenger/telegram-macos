import Foundation
import FoundationUtils
import PlatformServices
import TelegramTheme
import TelegramContext
import InputDataUI
import LoomCore
import LoomUI

public final class ChatDictationEnhanceLoom {
    public let screen: ChatInputPartScreen
    var onEnhance: (() -> Void)?
    var onStyles: ((PlatformInputEvent) -> Void)?
    public var anchor: ((PlatformHost) -> CGFloat?)?
    private(set) var accentColor: PlatformColor = .accent
    private var pill = LoomRecord()
    var isWorking: Bool { pill["working"] == .bool(true) }
    private var flowing: Bool { pill["hideAfter"]?.asDouble != nil }

    public init?(context: any AccountContextProtocol) {
        guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
        guard let screen = ChatInputPartScreen(.bundled(id: "chat.input.dictation.enhance", bundle: ChatInputPanelBundle.bundle), environment: environment, frame: .zero, state: [:]), screen.canAttach else { return nil }
        self.screen = screen
        screen.role = "dictation.enhance"
        screen.onEvent = { [weak self] name, _ in
            guard let self, !isWorking else { return }
            if name == "partStyles", let onStyles, let event = self.screen.menuEvent ?? Platform.current.input.currentEvent {
                onStyles(event)
            } else if name == "partEnhance" || name == "partStyles" {
                onEnhance?()
            }
        }
        updateLocalizationAndTheme(theme: theme)
    }

    var surfaceWindow: HandlerWindow? { screen.presenter?.view.handlerWindow }

    private weak var host: ChatInputView?
    var midX: CGFloat { host?.document.placement("dictation.enhance")?.inputFrame("frame").midX ?? 0 }

    var container: LoomView? { screen.isAttached ? host?.view : nil }

    public var isShown: Bool { screen.isAttached }

    public func show(in inputView: ChatInputView) {
        host = inputView
        screen.attach(to: inputView.document, role: "dictation.enhance")
    }

    private func windowRect() -> NSRect? {
        if let presenter = screen.presenter, presenter.view.window != nil, let element = presenter.view.element(id: presenter.prefix + "enhance.root") {
            return presenter.view.convert(presenter.view.rect(of: element), to: nil)
        }
        return nil
    }

    var isMouseInside: Bool {
        guard let window = surfaceWindow, let rect = windowRect() else { return false }
        return rect.contains(window.pointerLocation)
    }

    func containsWindowPoint(_ point: NSPoint) -> Bool { windowRect()?.contains(point) ?? false }

    public func updateLocalizationAndTheme(theme: PresentationTheme) {
        guard let theme = theme as? TelegramPresentationTheme else { return }
        accentColor = theme.colors.accent
        push("theme")
    }

    public func animateIn() { push("show") }

    public func remove(animated: Bool) {
        guard !flowing else { return }
        guard animated else { return screen.detach() }
        push("remove")
        scheduleRemoval()
    }

    func startWorking() { push("work") }

    public func flow(into target: NSRect?) -> TimeInterval {
        guard container != nil, let target, target.width > 0, target.height > 0 else {
            remove(animated: true)
            return 0
        }
        push("flow", target: target)
        if let delay = pill["hideAfter"]?.asDouble {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { self.push("hide") }
        }
        scheduleRemoval()
        return pill["impact"]?.asDouble ?? 0
    }

    private func scheduleRemoval() {
        DispatchQueue.main.asyncAfter(deadline: .now() + (pill["detachAfter"]?.asDouble ?? 0)) { self.screen.detach() }
    }

    private func push(_ event: String, target: NSRect? = nil) {
        pill = ChatInputRootPlanner.shared.resolve("dictationPill", [
            .record(pill), .string(event), loomD(System.backingScale),
            target.map(ChatInputRootPlanner.rectValue) ?? .null
        ], document: screen.documentHost, cache: false)
        screen.handle("update", [.record(pill)])
    }
}
