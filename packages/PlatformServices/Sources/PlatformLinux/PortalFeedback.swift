import Foundation
import PlatformServices

public enum LinuxCursorName: String, DesktopCursor {
    case `default`
    case pointer
    case text
    case grab
    case grabbing
    case crosshair
    case ewResize = "ew-resize"
    case nsResize = "ns-resize"
    case nwseResize = "nwse-resize"
    case neswResize = "nesw-resize"
    case notAllowed = "not-allowed"
    case copy
    case contextMenu = "context-menu"

    public init(_ shape: PlatformCursorShape) {
        switch shape {
        case let .frameResize(position):
            switch position {
            case .topLeft, .bottomRight: self = .nwseResize
            case .topRight, .bottomLeft: self = .neswResize
            case .left, .right: self = .ewResize
            case .top, .bottom: self = .nsResize
            }
        case .arrow: self = .default
        case .pointingHand: self = .pointer
        case .iBeam: self = .text
        case .openHand: self = .grab
        case .closedHand: self = .grabbing
        case .crosshair: self = .crosshair
        case .resizeLeftRight: self = .ewResize
        case .resizeUpDown: self = .nsResize
        case .operationNotAllowed: self = .notAllowed
        case .dragCopy: self = .copy
        case .contextualMenu: self = .contextMenu
        }
    }
}

public protocol LinuxCursorHost: AnyObject {
    func applyCursor(_ cursor: LinuxCursorName)
    func setCursorVisible(_ visible: Bool)
}

public typealias LinuxHapticsHost = DesktopHapticsHost
public typealias LinuxSoundPlayback = PlatformSound
public typealias LinuxSound = DesktopSound
public typealias LinuxFeedback = DesktopFeedback<LinuxCursorName>

public protocol LinuxSoundHost: DesktopSoundHost {
    func bell()
}

public extension LinuxSoundHost {
    func beep() { bell() }
}

public extension DesktopFeedback where Cursor == LinuxCursorName {
    convenience init(cursorHost: LinuxCursorHost, soundHost: LinuxSoundHost, hapticsHost: LinuxHapticsHost? = nil, maxSoundDataBytes: Int = defaultMaxSoundDataBytes) {
        self.init(applyCursor: cursorHost.applyCursor, setCursorVisible: cursorHost.setCursorVisible, soundHost: soundHost, hapticsHost: hapticsHost, localSoundsOnly: true, maxSoundDataBytes: maxSoundDataBytes)
    }
}
