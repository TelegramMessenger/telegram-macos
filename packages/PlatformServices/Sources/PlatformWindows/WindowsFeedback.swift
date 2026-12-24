import Foundation
import PlatformServices

public enum WindowsCursorResource: UInt32, DesktopCursor {
    case arrow = 32512
    case iBeam = 32513
    case crosshair = 32515
    case sizeNWSE = 32642
    case sizeNESW = 32643
    case sizeWE = 32644
    case sizeNS = 32645
    case no = 32648
    case hand = 32649

    public init(_ shape: PlatformCursorShape) {
        switch shape {
        case let .frameResize(position):
            switch position {
            case .topLeft, .bottomRight: self = .sizeNWSE
            case .topRight, .bottomLeft: self = .sizeNESW
            case .left, .right: self = .sizeWE
            case .top, .bottom: self = .sizeNS
            }
        case .arrow, .contextualMenu: self = .arrow
        case .pointingHand, .openHand, .closedHand, .dragCopy: self = .hand
        case .iBeam: self = .iBeam
        case .crosshair: self = .crosshair
        case .resizeLeftRight: self = .sizeWE
        case .resizeUpDown: self = .sizeNS
        case .operationNotAllowed: self = .no
        }
    }
}

public protocol WindowsCursorHost: AnyObject {
    func applyCursor(_ resource: WindowsCursorResource)
    func setCursorVisible(_ visible: Bool)
}

public typealias WindowsHapticsHost = DesktopHapticsHost
public typealias WindowsSoundPlayback = PlatformSound
public typealias WindowsSoundHost = DesktopSoundHost
public typealias WindowsSound = DesktopSound
public typealias WindowsFeedback = DesktopFeedback<WindowsCursorResource>

public extension DesktopFeedback where Cursor == WindowsCursorResource {
    convenience init(cursorHost: WindowsCursorHost, soundHost: WindowsSoundHost, hapticsHost: WindowsHapticsHost? = nil, maxSoundDataBytes: Int = defaultMaxSoundDataBytes) {
        self.init(applyCursor: cursorHost.applyCursor, setCursorVisible: cursorHost.setCursorVisible, soundHost: soundHost, hapticsHost: hapticsHost, localSoundsOnly: false, maxSoundDataBytes: maxSoundDataBytes)
    }
}
