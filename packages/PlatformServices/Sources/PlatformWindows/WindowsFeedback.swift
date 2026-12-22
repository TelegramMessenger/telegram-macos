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

public protocol WindowsHapticsHost: AnyObject {
    func trigger(_ pattern: PlatformHapticPattern, performanceTime: PlatformHapticTime)
}

public protocol WindowsSoundPlayback: AnyObject {
    var volume: Float { get set }
    @discardableResult func play() -> Bool
    @discardableResult func stop() -> Bool
}

public protocol WindowsSoundHost: AnyObject {
    func isAudible(_ output: PlatformSoundOutput) -> Bool
    func beep()
    func playSystemSound(fileURL: URL) -> Bool
    func makeSound(named name: String) -> WindowsSoundPlayback?
    func makeSound(fileURL: URL, byReference: Bool) -> WindowsSoundPlayback?
    func makeSound(data: Data) -> WindowsSoundPlayback?
}

public final class WindowsFeedback: PlatformCursor, PlatformHaptics, PlatformSounds {
    public static let defaultMaxSoundDataBytes = 16 * 1024 * 1024

    private let cursorHost: WindowsCursorHost
    private let hapticsHost: WindowsHapticsHost?
    private let soundHost: WindowsSoundHost
    private let maxSoundDataBytes: Int
    private let lock = NSLock()
    private var cursorStack: [WindowsCursorResource] = []
    private var appliedCursor: WindowsCursorResource?
    private var hideDepth = 0

    public init(
        cursorHost: WindowsCursorHost,
        soundHost: WindowsSoundHost,
        hapticsHost: WindowsHapticsHost? = nil,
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

    public var currentCursor: WindowsCursorResource? {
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
        let resource = WindowsCursorResource(shape)
        let shouldApply: Bool
        lock.lock()
        shouldApply = appliedCursor != resource
        appliedCursor = resource
        lock.unlock()
        if shouldApply {
            cursorHost.applyCursor(resource)
        }
    }

    public func push(_ shape: PlatformCursorShape) {
        let resource = WindowsCursorResource(shape)
        let shouldApply: Bool
        lock.lock()
        let previous = appliedCursor ?? .arrow
        cursorStack.append(previous)
        shouldApply = appliedCursor != resource
        appliedCursor = resource
        lock.unlock()
        if shouldApply {
            cursorHost.applyCursor(resource)
        }
    }

    public func pop() {
        let next: WindowsCursorResource?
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

    public func isAudible(_ output: PlatformSoundOutput) -> Bool {
        soundHost.isAudible(output)
    }

    public func beep() {
        soundHost.beep()
    }

    public func playSystemSound(contentsOf url: URL) -> Bool {
        guard url.isFileURL else { return false }
        return soundHost.playSystemSound(fileURL: url)
    }

    public func sound(named name: String) -> PlatformSound? {
        guard !name.isEmpty, !name.contains("\0") else { return nil }
        return soundHost.makeSound(named: name).map(WindowsSound.init)
    }

    public func sound(contentsOf url: URL, byReference: Bool) -> PlatformSound? {
        guard url.isFileURL else { return nil }
        return soundHost.makeSound(fileURL: url, byReference: byReference).map(WindowsSound.init)
    }

    public func sound(data: Data) -> PlatformSound? {
        guard !data.isEmpty, data.count <= maxSoundDataBytes else { return nil }
        return soundHost.makeSound(data: data).map(WindowsSound.init)
    }
}

public final class WindowsSound: PlatformSound {
    private let playback: WindowsSoundPlayback

    public init(_ playback: WindowsSoundPlayback) {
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
