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

public protocol LinuxHapticsHost: AnyObject {
    func trigger(_ pattern: PlatformHapticPattern, performanceTime: PlatformHapticTime)
}

public protocol LinuxSoundPlayback: AnyObject {
    var volume: Float { get set }
    @discardableResult func play() -> Bool
    @discardableResult func stop() -> Bool
}

public protocol LinuxSoundHost: AnyObject {
    func isAudible(_ output: PlatformSoundOutput) -> Bool
    func bell()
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

    deinit {
        if hideDepth > 0 { cursorHost.setCursorVisible(true) }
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
        let cursor = LinuxCursorName(shape)
        let shouldApply: Bool
        lock.lock()
        shouldApply = appliedCursor != cursor
        appliedCursor = cursor
        lock.unlock()
        if shouldApply {
            cursorHost.applyCursor(cursor)
        }
    }

    public func push(_ shape: PlatformCursorShape) {
        let cursor = LinuxCursorName(shape)
        let shouldApply: Bool
        lock.lock()
        cursorStack.append(appliedCursor ?? .default)
        shouldApply = appliedCursor != cursor
        appliedCursor = cursor
        lock.unlock()
        if shouldApply {
            cursorHost.applyCursor(cursor)
        }
    }

    public func pop() {
        let restored: LinuxCursorName?
        lock.lock()
        guard let previous = cursorStack.popLast() else {
            lock.unlock()
            return
        }
        if appliedCursor != previous {
            appliedCursor = previous
            restored = previous
        } else {
            restored = nil
        }
        lock.unlock()
        if let restored = restored {
            cursorHost.applyCursor(restored)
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

    public func isAudible(_ output: PlatformSoundOutput) -> Bool {
        soundHost.isAudible(output)
    }

    public func beep() {
        soundHost.bell()
    }

    private static func isLocalSoundFile(_ url: URL) -> Bool {
        url.isFileURL && ["", "localhost"].contains(url.host?.lowercased() ?? "")
            && url.user == nil && url.password == nil && url.port == nil
            && url.path.hasPrefix("/") && !url.path.contains("\0") && !url.absoluteString.contains("%00")
    }

    public func playSystemSound(contentsOf url: URL) -> Bool {
        guard Self.isLocalSoundFile(url) else { return false }
        return soundHost.playSystemSound(fileURL: url)
    }

    public func sound(named name: String) -> PlatformSound? {
        guard !name.isEmpty, !name.contains("\0"), !name.contains("/") else { return nil }
        return soundHost.makeSound(named: name).map(LinuxSound.init)
    }

    public func sound(contentsOf url: URL, byReference: Bool) -> PlatformSound? {
        guard Self.isLocalSoundFile(url) else { return nil }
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
