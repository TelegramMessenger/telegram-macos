import Foundation
import PlatformServices
@_spi(WidgetRenderCore) import WidgetRenderContract

public final class WidgetInputDispatcher {
    private var pressed: PlatformHost?

    public init() {}

    public func dispatch(_ input: WidgetRemoteInput, on stage: PlatformWidgetStage) -> Bool {
        guard let plan = WidgetRustRule.planInputDispatch(input) else { return false }
        let location = stage.windowPoint(CGPoint(x: input.x, y: input.y))
        func pointer(_ kind: PlatformEventKind) -> PlatformInputEvent? {
            stage.event(PlatformStagePointer(kind, at: location, modifiers: PlatformModifierFlags(rawValue: plan.modifiers), clickCount: plan.clicks))
        }
        switch plan.action {
        case 1:
            pressed = stage.hit(location)
            pointer(.mouseDown).map { pressed?.deliver($0) }
        case 2:
            pointer(.mouseDragged).map { (pressed ?? stage.hit(location))?.deliver($0) }
        case 3:
            let target = pressed ?? stage.hit(location)
            pressed = nil
            pointer(.mouseUp).map { target?.deliver($0) }
        case 4:
            pointer(.mouseMoved).map { stage.hit(location)?.deliver($0) }
        case 5:
            pointer(.mouseExited).map { event in Self.hosts(in: stage.content).forEach { $0.deliver(event) } }
        case 6:
            stage.event(PlatformStageScroll(at: location, deltaX: input.deltaX, deltaY: input.deltaY, isPrecise: input.precise, phase: plan.phase, momentumPhase: plan.momentum)).map {
                stage.hit(location)?.deliver($0)
            }
        default:
            return false
        }
        return plan.reports
    }

    private static func hosts(in host: PlatformHost) -> [PlatformHost] {
        [host] + host.subhosts.flatMap { hosts(in: $0) }
    }
}
