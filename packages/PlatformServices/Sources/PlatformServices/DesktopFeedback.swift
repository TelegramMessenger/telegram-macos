import Foundation

public protocol DesktopCursor: Equatable {
    init(_ shape: PlatformCursorShape)
}

public protocol DesktopHapticsHost: AnyObject {
    func trigger(_ pattern: PlatformHapticPattern, performanceTime: PlatformHapticTime)
}

public protocol DesktopSoundHost: AnyObject {
    func isAudible(_ output: PlatformSoundOutput) -> Bool
    func beep()
    func playSystemSound(fileURL: URL) -> Bool
    func makeSound(named name: String) -> PlatformSound?
    func makeSound(fileURL: URL, byReference: Bool) -> PlatformSound?
    func makeSound(data: Data) -> PlatformSound?
    func makeRepeatingSound(fileURL: URL, repeats: Int) -> PlatformSound?
}

public extension DesktopSoundHost {
    func makeRepeatingSound(fileURL: URL, repeats: Int) -> PlatformSound? { nil }
}

public final class DesktopFeedback<Cursor: DesktopCursor>: PlatformCursor, PlatformHaptics, PlatformSounds {
    public static var defaultMaxSoundDataBytes: Int { 16 * 1024 * 1024 }

    private let applyCursor: (Cursor) -> Void
    private let setCursorVisible: (Bool) -> Void
    private let hapticsHost: DesktopHapticsHost?
    private let soundHost: DesktopSoundHost
    private let localSoundsOnly: Bool
    private let maxSoundDataBytes: Int
    private let lock = NSLock()
    private var cursorStack: [Cursor] = []
    private var appliedCursor: Cursor?
    private var hideDepth = 0

    public init(applyCursor: @escaping (Cursor) -> Void, setCursorVisible: @escaping (Bool) -> Void, soundHost: DesktopSoundHost, hapticsHost: DesktopHapticsHost?, localSoundsOnly: Bool, maxSoundDataBytes: Int) {
        self.applyCursor = applyCursor
        self.setCursorVisible = setCursorVisible
        self.soundHost = soundHost
        self.hapticsHost = hapticsHost
        self.localSoundsOnly = localSoundsOnly
        self.maxSoundDataBytes = max(0, maxSoundDataBytes)
    }

    deinit {
        if hideDepth > 0 { setCursorVisible(true) }
    }

    public var cursorStackDepth: Int { lock.withLock { cursorStack.count } }
    public var isCursorHidden: Bool { lock.withLock { hideDepth > 0 } }

    public func set(_ shape: PlatformCursorShape) { change { _ in Cursor(shape) } }

    public func push(_ shape: PlatformCursorShape) {
        change { stack in
            stack.append(appliedCursor ?? Cursor(.arrow))
            return Cursor(shape)
        }
    }

    public func pop() { change { $0.popLast() } }

    private func change(_ next: (inout [Cursor]) -> Cursor?) {
        let changed: Cursor? = lock.withLock {
            guard let cursor = next(&cursorStack), appliedCursor != cursor else { return nil }
            appliedCursor = cursor
            return cursor
        }
        changed.map(applyCursor)
    }

    public func hide() {
        let becameHidden: Bool = lock.withLock {
            hideDepth += 1
            return hideDepth == 1
        }
        if becameHidden { setCursorVisible(false) }
    }

    public func unhide() {
        let becameVisible: Bool = lock.withLock {
            guard hideDepth > 0 else { return false }
            hideDepth -= 1
            return hideDepth == 0
        }
        if becameVisible { setCursorVisible(true) }
    }

    public func perform(_ pattern: PlatformHapticPattern, performanceTime: PlatformHapticTime) {
        hapticsHost?.trigger(pattern, performanceTime: performanceTime)
    }

    public func isAudible(_ output: PlatformSoundOutput) -> Bool { soundHost.isAudible(output) }
    public func beep() { soundHost.beep() }

    private func accepts(_ url: URL) -> Bool {
        guard url.isFileURL, localSoundsOnly else { return url.isFileURL }
        return ["", "localhost"].contains(url.host?.lowercased() ?? "") && url.user == nil && url.password == nil && url.port == nil
            && url.path.unicodeScalars.first == "/" && !url.path.utf8.contains(0) && !url.absoluteString.contains("%00")
    }

    public func playSystemSound(contentsOf url: URL) -> Bool { accepts(url) && soundHost.playSystemSound(fileURL: url) }

    public func sound(named name: String) -> PlatformSound? {
        guard !name.isEmpty, !name.utf8.contains(0), !(localSoundsOnly && name.utf8.contains(47)) else { return nil }
        return soundHost.makeSound(named: name).map(DesktopSound.init)
    }

    public func sound(contentsOf url: URL, byReference: Bool) -> PlatformSound? {
        guard accepts(url) else { return nil }
        return soundHost.makeSound(fileURL: url, byReference: byReference).map(DesktopSound.init)
    }

    public func sound(data: Data) -> PlatformSound? {
        guard !data.isEmpty, data.count <= maxSoundDataBytes else { return nil }
        return soundHost.makeSound(data: data).map(DesktopSound.init)
    }

    public func repeatingSound(contentsOf url: URL, repeats: Int) -> PlatformSound? {
        guard accepts(url) else { return nil }
        return soundHost.makeRepeatingSound(fileURL: url, repeats: max(-1, repeats)).map { DesktopSound($0, stopsWhenReleased: true) }
    }
}

public final class DesktopSound: PlatformSound {
    private let playback: PlatformSound
    private let stopsWhenReleased: Bool

    public convenience init(_ playback: PlatformSound) { self.init(playback, stopsWhenReleased: false) }

    init(_ playback: PlatformSound, stopsWhenReleased: Bool) {
        self.playback = playback
        self.stopsWhenReleased = stopsWhenReleased
        self.volume = playback.volume
    }

    deinit {
        if stopsWhenReleased { playback.stop() }
    }

    public var volume: Float {
        get { playback.volume }
        set { playback.volume = newValue.isFinite ? min(1, max(0, newValue)) : 0 }
    }

    @discardableResult public func play() -> Bool { playback.play() }
    @discardableResult public func stop() -> Bool { playback.stop() }
}
