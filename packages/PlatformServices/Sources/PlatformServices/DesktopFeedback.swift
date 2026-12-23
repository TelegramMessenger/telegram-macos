import Foundation

public protocol DesktopHapticsHost: AnyObject {
    func trigger(_ pattern: PlatformHapticPattern, performanceTime: PlatformHapticTime)
}

public final class DesktopSound: PlatformSound {
    private let playback: PlatformSound

    public init(_ playback: PlatformSound) {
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

public final class DesktopFeedback<Cursor: Equatable>: PlatformCursor, PlatformHaptics, PlatformSounds {
    public static var defaultMaxSoundDataBytes: Int { 16 * 1024 * 1024 }

    private let defaultCursor: Cursor
    private let mapCursor: (PlatformCursorShape) -> Cursor
    private let applyCursor: (Cursor) -> Void
    private let setCursorVisible: (Bool) -> Void
    private let hapticsHost: DesktopHapticsHost?
    private let checkAudible: (PlatformSoundOutput) -> Bool
    private let performBeep: () -> Void
    private let playSystemSoundFile: (URL) -> Bool
    private let makeNamedSound: (String) -> PlatformSound?
    private let makeFileSound: (URL, Bool) -> PlatformSound?
    private let makeDataSound: (Data) -> PlatformSound?
    private let validateSoundName: (String) -> Bool
    private let validateSoundURL: (URL) -> Bool
    private let maxSoundDataBytes: Int
    private let lock = NSLock()
    private var cursorStack: [Cursor] = []
    private var appliedCursor: Cursor?
    private var hideDepth = 0

    public init(
        defaultCursor: Cursor,
        mapCursor: @escaping (PlatformCursorShape) -> Cursor,
        applyCursor: @escaping (Cursor) -> Void,
        setCursorVisible: @escaping (Bool) -> Void,
        hapticsHost: DesktopHapticsHost? = nil,
        isAudible: @escaping (PlatformSoundOutput) -> Bool,
        beep: @escaping () -> Void,
        playSystemSound: @escaping (URL) -> Bool,
        makeNamedSound: @escaping (String) -> PlatformSound?,
        makeFileSound: @escaping (URL, Bool) -> PlatformSound?,
        makeDataSound: @escaping (Data) -> PlatformSound?,
        validateSoundName: @escaping (String) -> Bool = { !$0.isEmpty && !$0.utf8.contains(0) },
        validateSoundURL: @escaping (URL) -> Bool = { $0.isFileURL },
        maxSoundDataBytes: Int = defaultMaxSoundDataBytes
    ) {
        self.defaultCursor = defaultCursor
        self.mapCursor = mapCursor
        self.applyCursor = applyCursor
        self.setCursorVisible = setCursorVisible
        self.hapticsHost = hapticsHost
        self.checkAudible = isAudible
        self.performBeep = beep
        self.playSystemSoundFile = playSystemSound
        self.makeNamedSound = makeNamedSound
        self.makeFileSound = makeFileSound
        self.makeDataSound = makeDataSound
        self.validateSoundName = validateSoundName
        self.validateSoundURL = validateSoundURL
        self.maxSoundDataBytes = max(0, maxSoundDataBytes)
    }

    deinit {
        if hideDepth > 0 { setCursorVisible(true) }
    }

    public var currentCursor: Cursor? {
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
        let cursor = mapCursor(shape)
        let shouldApply: Bool
        lock.lock()
        shouldApply = appliedCursor != cursor
        appliedCursor = cursor
        lock.unlock()
        if shouldApply { applyCursor(cursor) }
    }

    public func push(_ shape: PlatformCursorShape) {
        let cursor = mapCursor(shape)
        let shouldApply: Bool
        lock.lock()
        cursorStack.append(appliedCursor ?? defaultCursor)
        shouldApply = appliedCursor != cursor
        appliedCursor = cursor
        lock.unlock()
        if shouldApply { applyCursor(cursor) }
    }

    public func pop() {
        let restored: Cursor?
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
        if let restored { applyCursor(restored) }
    }

    public func hide() {
        let becameHidden: Bool
        lock.lock()
        becameHidden = hideDepth == 0
        hideDepth += 1
        lock.unlock()
        if becameHidden { setCursorVisible(false) }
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
        if becameVisible { setCursorVisible(true) }
    }

    public func perform(_ pattern: PlatformHapticPattern, performanceTime: PlatformHapticTime) {
        hapticsHost?.trigger(pattern, performanceTime: performanceTime)
    }

    public func isAudible(_ output: PlatformSoundOutput) -> Bool {
        checkAudible(output)
    }

    public func beep() {
        performBeep()
    }

    public func playSystemSound(contentsOf url: URL) -> Bool {
        guard validateSoundURL(url) else { return false }
        return playSystemSoundFile(url)
    }

    public func sound(named name: String) -> PlatformSound? {
        guard validateSoundName(name) else { return nil }
        return makeNamedSound(name).map(DesktopSound.init)
    }

    public func sound(contentsOf url: URL, byReference: Bool) -> PlatformSound? {
        guard validateSoundURL(url) else { return nil }
        return makeFileSound(url, byReference).map(DesktopSound.init)
    }

    public func sound(data: Data) -> PlatformSound? {
        guard !data.isEmpty, data.count <= maxSoundDataBytes else { return nil }
        return makeDataSound(data).map(DesktopSound.init)
    }
}
