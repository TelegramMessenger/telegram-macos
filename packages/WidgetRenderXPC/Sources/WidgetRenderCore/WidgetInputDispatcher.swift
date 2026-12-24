import Foundation
import PlatformServices
import WidgetRenderContract

public final class WidgetInputDispatcher {
    private static let modifiers: PlatformModifierFlags = [.shift, .control, .option, .command, .capsLock]
    private static let maximumClickCount = 3

    private var pressed: PlatformHost?

    public init() {}

    public func dispatch(_ input: WidgetRemoteInput, on stage: PlatformWidgetStage) -> Bool {
        let location = stage.windowPoint(CGPoint(x: input.x, y: input.y))
        func pointer(_ kind: PlatformEventKind) -> PlatformInputEvent? {
            return stage.event(PlatformStagePointer(kind, at: location, modifiers: PlatformModifierFlags(rawValue: input.modifiers).intersection(Self.modifiers), clickCount: max(0, min(input.clickCount, Self.maximumClickCount))))
        }
        switch input.kind {
        case .down:
            pressed = stage.hit(location)
            pointer(.mouseDown).map { pressed?.deliver($0) }
            return true
        case .drag:
            pointer(.mouseDragged).map { (pressed ?? stage.hit(location))?.deliver($0) }
        case .up:
            let target = pressed ?? stage.hit(location)
            pressed = nil
            pointer(.mouseUp).map { target?.deliver($0) }
            return true
        case .move:
            pointer(.mouseMoved).map { stage.hit(location)?.deliver($0) }
        case .exit:
            pointer(.mouseExited).map { event in Self.hosts(in: stage.content).forEach { $0.deliver(event) } }
        case .scroll:
            guard input.deltaX.isFinite, input.deltaY.isFinite else { return false }
            stage.event(PlatformStageScroll(at: location, deltaX: input.deltaX, deltaY: input.deltaY, isPrecise: input.precise, phase: UInt8(clamping: input.phase), momentumPhase: UInt8(clamping: input.momentumPhase))).map {
                stage.hit(location)?.deliver($0)
            }
        }
        return false
    }

    private static func hosts(in host: PlatformHost) -> [PlatformHost] {
        return [host] + host.subhosts.flatMap { hosts(in: $0) }
    }
}
