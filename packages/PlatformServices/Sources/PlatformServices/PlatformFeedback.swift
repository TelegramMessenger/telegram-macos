import Foundation

public enum PlatformCursorShape: Hashable {
    public enum ResizePosition: Hashable {
        case topLeft, topRight, bottomLeft, bottomRight, left, right, top, bottom
    }

    case frameResize(ResizePosition)
    case arrow, pointingHand, iBeam, openHand, closedHand, crosshair
    case resizeLeftRight, resizeUpDown, operationNotAllowed, dragCopy, contextualMenu
}

public protocol PlatformCursor: AnyObject {
    func set(_ shape: PlatformCursorShape)
    func push(_ shape: PlatformCursorShape)
    func pop()
    func hide()
    func unhide()
}

public enum PlatformHapticPattern: Hashable {
    case generic, alignment, levelChange
}

public enum PlatformHapticTime: Hashable {
    case `default`, now, drawCompleted
}

public protocol PlatformHaptics: AnyObject {
    func perform(_ pattern: PlatformHapticPattern, performanceTime: PlatformHapticTime)
}

public protocol PlatformSound: AnyObject {
    var volume: Float { get set }
    @discardableResult func play() -> Bool
    @discardableResult func stop() -> Bool
}

public enum PlatformSoundOutput: Hashable {
    case system, playback
}

public protocol PlatformSounds: AnyObject {
    func isAudible(_ output: PlatformSoundOutput) -> Bool
    var outputLatency: TimeInterval { get }
    func beep()
    func playSystemSound(contentsOf url: URL) -> Bool
    func sound(named name: String) -> PlatformSound?
    func sound(contentsOf url: URL, byReference: Bool) -> PlatformSound?
    func sound(data: Data) -> PlatformSound?
    func repeatingSound(contentsOf url: URL, repeats: Int) -> PlatformSound?
}

public extension PlatformSounds {
    var outputLatency: TimeInterval { 0 }
    func repeatingSound(contentsOf url: URL, repeats: Int) -> PlatformSound? { nil }

    func playInterfaceEffect(contentsOf url: URL) {
        guard isAudible(.system), !playSystemSound(contentsOf: url), isAudible(.playback) else { return }
        sound(contentsOf: url, byReference: true)?.play()
    }

    func playInterfaceBeep() {
        guard isAudible(.system) else { return }
        beep()
    }
}
