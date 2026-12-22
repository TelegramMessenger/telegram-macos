import Foundation
import PlatformServices

public struct LinuxCursorName: RawRepresentable, Hashable {
    public let rawValue: String

    public init(rawValue: String) {
        self.rawValue = rawValue
    }

    public static let `default` = LinuxCursorName(rawValue: "default")
    public static let pointer = LinuxCursorName(rawValue: "pointer")
    public static let text = LinuxCursorName(rawValue: "text")
    public static let grab = LinuxCursorName(rawValue: "grab")
    public static let grabbing = LinuxCursorName(rawValue: "grabbing")
    public static let crosshair = LinuxCursorName(rawValue: "crosshair")
    public static let ewResize = LinuxCursorName(rawValue: "ew-resize")
    public static let nsResize = LinuxCursorName(rawValue: "ns-resize")
    public static let nwseResize = LinuxCursorName(rawValue: "nwse-resize")
    public static let neswResize = LinuxCursorName(rawValue: "nesw-resize")
    public static let notAllowed = LinuxCursorName(rawValue: "not-allowed")
    public static let copy = LinuxCursorName(rawValue: "copy")
    public static let contextMenu = LinuxCursorName(rawValue: "context-menu")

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
        case .contextualMenu:
            self = .contextMenu
        case .pointingHand:
            self = .pointer
        case .openHand:
            self = .grab
        case .closedHand:
            self = .grabbing
        case .dragCopy:
            self = .copy
        case .iBeam:
            self = .text
        case .crosshair:
            self = .crosshair
        case .resizeLeftRight:
            self = .ewResize
        case .resizeUpDown:
            self = .nsResize
        case .operationNotAllowed:
            self = .notAllowed
        }
    }
}

public protocol LinuxCursorHost: AnyObject {
    func applyCursor(_ name: LinuxCursorName)
    func setCursorVisible(_ visible: Bool)
}

public protocol LinuxHapticsHost: AnyObject {
    func trigger(_ pattern: PlatformHapticPattern, performanceTime: PlatformHapticTime)
}

public protocol LinuxSoundPlayback: AnyObject {
    var volume: Float { get set }
    @discardableResult func play() -> Bool
    @discardableResult func stop() -> Bool
}

public protocol LinuxSoundHost: AnyObject {
    func beep()
    func playSystemSound(fileURL: URL) -> Bool
    func makeSound(named name: String) -> LinuxSoundPlayback?
    func makeSound(fileURL: URL, byReference: Bool) -> LinuxSoundPlayback?
    func makeSound(data: Data) -> LinuxSoundPlayback?
}

public final class LinuxFeedback: PlatformCursor, PlatformHaptics, PlatformSounds {
    public static let defaultMaxSoundDataBytes = 16 * 1024 * 1024

    private let cursorHost: LinuxCursorHost
    private let hapticsHost: LinuxHapticsHost?
    private let soundHost: LinuxSoundHost
    private let maxSoundDataBytes: Int
    private let lock = NSLock()
    private var cursorStack: [LinuxCursorName] = []
    private var appliedCursor: LinuxCursorName?
    private var hideDepth = 0

    public init(
        cursorHost: LinuxCursorHost,
        soundHost: LinuxSoundHost,
        hapticsHost: LinuxHapticsHost? = nil,
        maxSoundDataBytes: Int = defaultMaxSoundDataBytes
    ) {
        self.cursorHost = cursorHost
        self.soundHost = soundHost
        self.hapticsHost = hapticsHost
        self.maxSoundDataBytes = max(0, maxSoundDataBytes)
    }

    public var currentCursor: LinuxCursorName? {
        lock.lock()
        defer { lock.unlock() }
        return appliedCursor
    }

    public var cursorStackDepth: Int {
        lock.lock()
        defer { lock.unlock() }
        return cursorStack.count
    }

    public var isCursorHidden: Bool {
        lock.lock()
        defer { lock.unlock() }
        return hideDepth > 0
    }

    public func set(_ shape: PlatformCursorShape) {
        let name = LinuxCursorName(shape)
        let shouldApply: Bool
        lock.lock()
        shouldApply = appliedCursor != name
        appliedCursor = name
        lock.unlock()
        if shouldApply {
            cursorHost.applyCursor(name)
        }
    }

    public func push(_ shape: PlatformCursorShape) {
        let name = LinuxCursorName(shape)
        let shouldApply: Bool
        lock.lock()
        let previous = appliedCursor ?? .default
        cursorStack.append(previous)
        shouldApply = appliedCursor != name
        appliedCursor = name
        lock.unlock()
        if shouldApply {
            cursorHost.applyCursor(name)
        }
    }

    public func pop() {
        let next: LinuxCursorName?
        lock.lock()
        guard let restored = cursorStack.popLast() else {
            lock.unlock()
            return
        }
        if appliedCursor != restored {
            appliedCursor = restored
            next = restored
        } else {
            next = nil
        }
        lock.unlock()
        if let next = next {
            cursorHost.applyCursor(next)
        }
    }

    public func hide() {
        let becameHidden: Bool
        lock.lock()
        becameHidden = hideDepth == 0
        hideDepth += 1
        lock.unlock()
        if becameHidden {
            cursorHost.setCursorVisible(false)
        }
    }

    public func unhide() {
        let becameVisible: Bool
        lock.lock()
        guard hideDepth > 0 else {
            lock.unlock()
            return
        }
        hideDepth -= 1
        becameVisible = hideDepth == 0
        lock.unlock()
        if becameVisible {
            cursorHost.setCursorVisible(true)
        }
    }

    public func perform(_ pattern: PlatformHapticPattern, performanceTime: PlatformHapticTime) {
        hapticsHost?.trigger(pattern, performanceTime: performanceTime)
    }

    public func beep() {
        soundHost.beep()
    }

    private static func isCleanLocalFileURL(_ url: URL) -> Bool {
        guard url.isFileURL, !url.absoluteString.contains("%00"), !url.path.contains("\0") else {
            return false
        }
        return true
    }

    public func playSystemSound(contentsOf url: URL) -> Bool {
        guard Self.isCleanLocalFileURL(url) else { return false }
        return soundHost.playSystemSound(fileURL: url)
    }

    public func sound(named name: String) -> PlatformSound? {
        guard !name.isEmpty, !name.contains("/"), !name.contains("\0"), !name.contains("%00") else { return nil }
        return soundHost.makeSound(named: name).map(LinuxSound.init)
    }

    public func sound(contentsOf url: URL, byReference: Bool) -> PlatformSound? {
        guard Self.isCleanLocalFileURL(url) else { return nil }
        return soundHost.makeSound(fileURL: url, byReference: byReference).map(LinuxSound.init)
    }

    public func sound(data: Data) -> PlatformSound? {
        guard !data.isEmpty, data.count <= maxSoundDataBytes else { return nil }
        return soundHost.makeSound(data: data).map(LinuxSound.init)
    }
}

public final class LinuxSound: PlatformSound {
    private let playback: LinuxSoundPlayback

    public init(_ playback: LinuxSoundPlayback) {
        self.playback = playback
        self.volume = playback.volume
    }

    public var volume: Float {
        get { playback.volume }
        set {
            guard newValue.isFinite else {
                playback.volume = 0
                return
            }
            playback.volume = min(1, max(0, newValue))
        }
    }

    @discardableResult
    public func play() -> Bool {
        playback.play()
    }

    @discardableResult
    public func stop() -> Bool {
        playback.stop()
    }
}
