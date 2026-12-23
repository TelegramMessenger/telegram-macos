import Foundation
import PlatformServices

public enum LinuxCursorName: String, Equatable {
    case `default` = "default"
    case pointer = "pointer"
    case text = "text"
    case grab = "grab"
    case grabbing = "grabbing"
    case crosshair = "crosshair"
    case ewResize = "ew-resize"
    case nsResize = "ns-resize"
    case nwseResize = "nwse-resize"
    case neswResize = "nesw-resize"
    case notAllowed = "not-allowed"
    case copy = "copy"
    case contextMenu = "context-menu"

    public init(_ shape: PlatformCursorShape) {
        switch shape {
        case let .frameResize(position):
            switch position {
            case .topLeft, .bottomRight:
                self = .nwseResize
            case .topRight, .bottomLeft:
                self = .neswResize
            case .left, .right:
                self = .ewResize
            case .top, .bottom:
                self = .nsResize
            }
        case .arrow:
            self = .default
        case .pointingHand:
            self = .pointer
        case .iBeam:
            self = .text
        case .openHand:
            self = .grab
        case .closedHand:
            self = .grabbing
        case .crosshair:
            self = .crosshair
        case .resizeLeftRight:
            self = .ewResize
        case .resizeUpDown:
            self = .nsResize
        case .operationNotAllowed:
            self = .notAllowed
        case .dragCopy:
            self = .copy
        case .contextualMenu:
            self = .contextMenu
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

public protocol LinuxSoundHost: AnyObject {
    func isAudible(_ output: PlatformSoundOutput) -> Bool
    func bell()
    func playSystemSound(fileURL: URL) -> Bool
    func makeSound(named name: String) -> LinuxSoundPlayback?
    func makeSound(fileURL: URL, byReference: Bool) -> LinuxSoundPlayback?
    func makeSound(data: Data) -> LinuxSoundPlayback?
}

public extension DesktopFeedback where Cursor == LinuxCursorName {
    convenience init(
        cursorHost: LinuxCursorHost,
        soundHost: LinuxSoundHost,
        hapticsHost: LinuxHapticsHost? = nil,
        maxSoundDataBytes: Int = defaultMaxSoundDataBytes
    ) {
        self.init(
            defaultCursor: .default,
            mapCursor: LinuxCursorName.init,
            applyCursor: cursorHost.applyCursor,
            setCursorVisible: cursorHost.setCursorVisible,
            hapticsHost: hapticsHost,
            isAudible: soundHost.isAudible,
            beep: soundHost.bell,
            playSystemSound: soundHost.playSystemSound,
            makeNamedSound: soundHost.makeSound(named:),
            makeFileSound: soundHost.makeSound(fileURL:byReference:),
            makeDataSound: soundHost.makeSound(data:),
            validateSoundName: { !$0.isEmpty && !$0.utf8.contains(0) && !$0.utf8.contains(47) },
            validateSoundURL: Self.isLocalSoundFile,
            maxSoundDataBytes: maxSoundDataBytes
        )
    }

    private static func isLocalSoundFile(_ url: URL) -> Bool {
        url.isFileURL && ["", "localhost"].contains(url.host?.lowercased() ?? "")
            && url.user == nil && url.password == nil && url.port == nil
            && url.path.unicodeScalars.first == "/" && !url.path.utf8.contains(0) && !url.absoluteString.contains("%00")
    }
}
