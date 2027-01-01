import PlatformServices; import Foundation
import InputDataUI
import LoomApp

public extension ChatInputPartScreen {
    var hostWindow: PlatformWindow? { menuView?.hostWindow }

    static func iconButton(environment: LoomUIEnvironment, role: String, frame: NSRect) -> ChatInputPartScreen? {
        ChatInputPartScreen(.bundled(id: "chat.input.iconbutton", bundle: ChatInputPanelBundle.bundle), environment: environment, frame: frame, state: ["s": ["role": .string(role), "off": .bool(role == "ai")]])
    }
}

extension ChatInputPartScreen {
    func pressEvent(rect: NSRect, acceptsClick: Bool = true) -> PlatformInputEvent? {
        guard let view = menuView, let window = view.hostWindow else { return nil }
        if let menuEvent { return menuEvent }
        if acceptsClick, let event = Platform.current.input.currentEvent, event.hostWindow === window,
           [.mouseDown, .mouseUp, .rightMouseDown, .rightMouseUp].contains(event.kind) {
            return event
        }
        return view.centeredMenuEvent(in: rect)
    }
}
