import Foundation
import PlatformServices

public enum WindowsCursorResource: UInt32, Equatable {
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
            case .topLeft, .bottomRight:
                self = .sizeNWSE
            case .topRight, .bottomLeft:
                self = .sizeNESW
            case .left, .right:
                self = .sizeWE
            case .top, .bottom:
                self = .sizeNS
            }
        case .arrow, .contextualMenu:
            self = .arrow
        case .pointingHand, .openHand, .closedHand, .dragCopy:
            self = .hand
        case .iBeam:
            self = .iBeam
        case .crosshair:
            self = .crosshair
        case .resizeLeftRight:
            self = .sizeWE
        case .resizeUpDown:
            self = .sizeNS
        case .operationNotAllowed:
            self = .no
        }
    }
}

public protocol WindowsCursorHost: AnyObject {
    func applyCursor(_ resource: WindowsCursorResource)
    func setCursorVisible(_ visible: Bool)
}

public typealias WindowsHapticsHost = DesktopHapticsHost
public typealias WindowsSoundPlayback = PlatformSound
public typealias WindowsSound = DesktopSound
public typealias WindowsFeedback = DesktopFeedback<WindowsCursorResource>

public protocol WindowsSoundHost: AnyObject {
    func isAudible(_ output: PlatformSoundOutput) -> Bool
    func beep()
    func playSystemSound(fileURL: URL) -> Bool
    func makeSound(named name: String) -> WindowsSoundPlayback?
    func makeSound(fileURL: URL, byReference: Bool) -> WindowsSoundPlayback?
    func makeSound(data: Data) -> WindowsSoundPlayback?
}

public extension DesktopFeedback where Cursor == WindowsCursorResource {
    convenience init(
        cursorHost: WindowsCursorHost,
        soundHost: WindowsSoundHost,
        hapticsHost: WindowsHapticsHost? = nil,
        maxSoundDataBytes: Int = defaultMaxSoundDataBytes
    ) {
        self.init(
            defaultCursor: .arrow,
            mapCursor: WindowsCursorResource.init,
            applyCursor: cursorHost.applyCursor,
            setCursorVisible: cursorHost.setCursorVisible,
            hapticsHost: hapticsHost,
            isAudible: soundHost.isAudible,
            beep: soundHost.beep,
            playSystemSound: soundHost.playSystemSound,
            makeNamedSound: soundHost.makeSound(named:),
            makeFileSound: soundHost.makeSound(fileURL:byReference:),
            makeDataSound: soundHost.makeSound(data:),
            maxSoundDataBytes: maxSoundDataBytes
        )
    }
}
