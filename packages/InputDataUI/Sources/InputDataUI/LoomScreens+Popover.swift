import Foundation
import LoomCore
import TelegramContext
import LoomAppKit; import Colors

public extension LoomScreens {
    @discardableResult
    static func popover(_ id: String, for anchor: LoomPresentationHost, context: any AccountContextProtocol, state: [String: Value] = [:], native: [String: Any] = [:]) -> LoomScreenController? {
        guard LoomPopovers.active(for: anchor) == nil, let screen = controller(id, context: context, state: state, native: native) as? LoomScreenController else { return nil }
        presentPopover(screen, for: anchor)
        return screen
    }

    internal static func presentPopover(_ screen: LoomScreenController, for anchor: LoomPresentationHost) {
        let number: (String, Double) -> CGFloat = { CGFloat(screen.meta[$0]?.asDouble.flatMap { $0.isFinite ? $0 : nil } ?? $1) }
        screen.barHeight = 0
        screen._frameRect = NSRect(x: 0, y: 0, width: max(1, number("width", 300)), height: max(1, number("height", 300)))
        LoomPopovers.show(screen, for: anchor, edge: .maxY, inset: NSPoint(x: number("popoverInsetX", 0), y: number("popoverInsetY", 0)), isStatic: true, animation: .reveal)
    }
}
