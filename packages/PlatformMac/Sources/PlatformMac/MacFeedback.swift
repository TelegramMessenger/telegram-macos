import AppKit
import AudioToolbox
import PlatformServices

public extension PlatformCursorShape {
    var nativeCursor: NSCursor { MacFeedback.native(self) }
}

final class MacFeedback: PlatformCursor, PlatformHaptics, PlatformSounds {
    static func native(_ shape: PlatformCursorShape) -> NSCursor {
        switch shape {
        case let .frameResize(edge):
            if #available(macOS 15.0, *) {
                let position: NSCursor.FrameResizePosition
                switch edge {
                case .topLeft: position = .topLeft
                case .topRight: position = .topRight
                case .bottomLeft: position = .bottomLeft
                case .bottomRight: position = .bottomRight
                case .left: position = .left
                case .right: position = .right
                case .top: position = .top
                case .bottom: position = .bottom
                }
                return .frameResize(position: position, directions: .all)
            }
            switch edge {
            case .left, .right: return .resizeLeftRight
            case .top, .bottom: return .resizeUpDown
            default: return .crosshair
            }
        case .arrow:
            return .arrow
        case .pointingHand:
            return .pointingHand
        case .iBeam:
            return .iBeam
        case .openHand:
            return .openHand
        case .closedHand:
            return .closedHand
        case .crosshair:
            return .crosshair
        case .resizeLeftRight:
            return .resizeLeftRight
        case .resizeUpDown:
            return .resizeUpDown
        case .operationNotAllowed:
            return .operationNotAllowed
        case .dragCopy:
            return .dragCopy
        case .contextualMenu:
            return .contextualMenu
        }
    }

    func set(_ shape: PlatformCursorShape) {
        MacFeedback.native(shape).set()
    }

    func push(_ shape: PlatformCursorShape) {
        MacFeedback.native(shape).push()
    }

    func pop() {
        NSCursor.pop()
    }

    func hide() {
        NSCursor.hide()
    }

    func unhide() {
        NSCursor.unhide()
    }

    func perform(_ pattern: PlatformHapticPattern, performanceTime: PlatformHapticTime) {
        let nativePattern: NSHapticFeedbackManager.FeedbackPattern
        switch pattern {
        case .generic:
            nativePattern = .generic
        case .alignment:
            nativePattern = .alignment
        case .levelChange:
            nativePattern = .levelChange
        }
        let nativeTime: NSHapticFeedbackManager.PerformanceTime
        switch performanceTime {
        case .default:
            nativeTime = .default
        case .now:
            nativeTime = .now
        case .drawCompleted:
            nativeTime = .drawCompleted
        }
        NSHapticFeedbackManager.defaultPerformer.perform(nativePattern, performanceTime: nativeTime)
    }

    func beep() {
        NSSound.beep()
    }

    func playSystemSound(contentsOf url: URL) -> Bool {
        var sound = SystemSoundID(0)
        guard AudioServicesCreateSystemSoundID(url as CFURL, &sound) == noErr else { return false }
        var followsInterfaceSoundSetting = UInt32(0)
        AudioServicesSetProperty(kAudioServicesPropertyIsUISound, UInt32(MemoryLayout<SystemSoundID>.size), &sound,
                                 UInt32(MemoryLayout<UInt32>.size), &followsInterfaceSoundSetting)
        AudioServicesPlaySystemSoundWithCompletion(sound) { [sound] in AudioServicesDisposeSystemSoundID(sound) }
        return true
    }

    func sound(named name: String) -> PlatformSound? {
        return (NSSound(named: NSSound.Name(name))?.copy() as? NSSound).map(MacSound.init)
    }

    func sound(contentsOf url: URL, byReference: Bool) -> PlatformSound? {
        return NSSound(contentsOf: url, byReference: byReference).map(MacSound.init)
    }

    func sound(data: Data) -> PlatformSound? {
        return NSSound(data: data).map(MacSound.init)
    }
}

final class MacSound: PlatformSound {
    let sound: NSSound

    init(_ sound: NSSound) {
        self.sound = sound
    }

    var volume: Float {
        get { return sound.volume }
        set { sound.volume = newValue }
    }

    func play() -> Bool {
        return sound.play()
    }

    func stop() -> Bool {
        return sound.stop()
    }
}
