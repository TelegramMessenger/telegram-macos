import Foundation
import PlatformServices

open class StandInInputEvent: PlatformInputEvent {
    public let kind: PlatformEventKind, hostWindow: PlatformWindow?, characters: String?, keyPress: UInt16?, modifiers: PlatformModifierFlags
    public let isARepeat: Bool, isFromHardware: Bool, clickCount: Int, locationInWindow: CGPoint
    public let timestamp: TimeInterval = 0, stage = 0, hasPreciseScrollingDeltas = false
    public let scrollingDeltaX: CGFloat = 0, scrollingDeltaY: CGFloat = 0, deltaX: CGFloat = 0, deltaY: CGFloat = 0
    public let scrollPhase = PlatformScrollPhase.none, momentumScrollPhase = PlatformScrollPhase.none
    public var charactersIgnoringModifiers: String? { characters }

    public init(_ kind: PlatformEventKind, window: PlatformWindow? = nil, characters: String? = nil, keyPress: UInt16? = nil, modifiers: PlatformModifierFlags = [],
                isARepeat: Bool = false, isFromHardware: Bool = false, clickCount: Int = 1, at point: CGPoint = CGPoint()) {
        (self.kind, hostWindow, self.characters, self.keyPress, self.modifiers) = (kind, window, characters, keyPress, modifiers)
        (self.isARepeat, self.isFromHardware, self.clickCount, locationInWindow) = (isARepeat, isFromHardware, clickCount, point)
    }
}
