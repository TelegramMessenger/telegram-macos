import PlatformServices; import Foundation
import InputDataUI
import LoomApp

public extension ChatInputPartScreen {
    var hostWindow: PlatformWindow? { menuView?.hostWindow }
}

extension ChatInputPartScreen {
    func pressEvent(rect: NSRect, acceptsClick: Bool = true) -> PlatformInputEvent? {
        guard let view = menuView, let window = view.hostWindow else { return nil }
        if let menuEvent { return menuEvent }
        guard acceptsClick else { return view.centeredMenuEvent(in: rect) }
        return Platform.current.input.pressEvent(in: window, at: view.point(CGPoint(x: rect.midX, y: rect.midY), toHost: nil))
    }
}
