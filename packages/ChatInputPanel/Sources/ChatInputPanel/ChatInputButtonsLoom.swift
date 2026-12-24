import PlatformServices; import Foundation
import InputDataUI
import LoomCore
import LoomUI

public enum ChatInputButtonsLoomMotion {
    public static func record(_ transition: ContainedViewLayoutTransition) -> Value {
        if case let .animated(duration, .spring) = transition {
            return ["mass": 3.0, "stiffness": 1000.0, "damping": 500.0, "springDuration": 0.5, "duration": .double(duration)]
        }
        guard transition.isAnimated else { return ["duration": .double(0)] }
        return ChatInputDocumentMotion(transition).record
    }

    public static func value(_ transition: ContainedViewLayoutTransition) -> Value { transition.isAnimated ? record(transition) : .double(0) }
}

enum ChatInputButtonsLoomForward {
    static func drag(_ arguments: [Value]) -> (dx: CGFloat, dy: CGFloat, ended: Bool) {
        func number(_ i: Int) -> CGFloat { i < arguments.count ? CGFloat(arguments[i].asDouble ?? 0) : 0 }
        return (number(0), number(1), arguments.count > 2 && arguments[2] == .bool(true))
    }
}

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
