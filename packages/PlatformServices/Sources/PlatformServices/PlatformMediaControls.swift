import Foundation

public struct PlatformNowPlaying {
    public enum Kind: Hashable { case audio, video }
    public enum State: Hashable { case playing, paused, stopped }

    public let title: String
    public let artist: String?
    public let kind: Kind
    public let state: State
    public let duration: TimeInterval
    public let elapsed: TimeInterval
    public let rate: Double
    public let trackIdentity: UUID?
    public var artwork: PlatformImage?

    public init(title: String, artist: String? = nil, kind: Kind, state: State, duration: TimeInterval, elapsed: TimeInterval, rate: Double, artwork: PlatformImage? = nil, trackIdentity: UUID? = nil) {
        let duration = duration.isFinite ? max(0, duration) : 0
        self.title = title
        self.artist = artist
        self.kind = kind
        self.state = state
        self.duration = duration
        self.elapsed = elapsed.isFinite ? min(duration, max(0, elapsed)) : 0
        self.rate = rate.isFinite ? max(0, rate) : 0
        self.artwork = artwork
        self.trackIdentity = trackIdentity
    }

    public func advanced(by time: TimeInterval) -> PlatformNowPlaying {
        PlatformNowPlaying(title: title, artist: artist, kind: kind, state: state, duration: duration, elapsed: elapsed + max(0, time) * rate, rate: rate, artwork: artwork, trackIdentity: trackIdentity)
    }

    public func differsOnlyInPosition(from other: PlatformNowPlaying) -> Bool {
        trackIdentity == other.trackIdentity && title == other.title && artist == other.artist && kind == other.kind && state == other.state && duration == other.duration && rate == other.rate
    }
}

public enum PlatformMediaCommand: Hashable {
    case play, pause, togglePlayPause, nextTrack, previousTrack
    case seek(TimeInterval)
}

public struct PlatformMediaCommands: OptionSet, Hashable {
    public let rawValue: Int

    public init(rawValue: Int) {
        self.rawValue = rawValue
    }

    public static let nextTrack = PlatformMediaCommands(rawValue: 1 << 0)
    public static let previousTrack = PlatformMediaCommands(rawValue: 1 << 1)
    public static let seek = PlatformMediaCommands(rawValue: 1 << 2)

    public func allows(_ command: PlatformMediaCommand) -> Bool {
        switch command {
        case .play, .pause, .togglePlayPause: return true
        case .nextTrack: return contains(.nextTrack)
        case .previousTrack: return contains(.previousTrack)
        case .seek: return contains(.seek)
        }
    }
}

public enum PlatformPlaybackStatus: Equatable {
    case playing, paused, waitingToPlayAtSpecifiedRate
}

public protocol PlatformMediaControls: AnyObject {
    func publish(_ item: PlatformNowPlaying?)
    func setAvailable(_ commands: PlatformMediaCommands)
    func observeCommands(_ handler: @escaping (PlatformMediaCommand) -> Bool) -> PlatformObservation
    func observePlayback(_ player: AnyObject, _ handler: @escaping (PlatformPlaybackStatus) -> Void) -> PlatformObservation?
}

public extension PlatformMediaControls {
    func observePlayback(_ player: AnyObject, _ handler: @escaping (PlatformPlaybackStatus) -> Void) -> PlatformObservation? {
        (player as? PortableMediaPlayer)?.observePlayback(handler)
    }
}

public final class PlatformMediaCommandHandlers {
    private let lock = NSLock()
    private var handlers: [Int: (PlatformMediaCommand) -> Bool] = [:]
    private var lastID = 0

    public init() {}

    public var count: Int { lock.withLock { handlers.count } }

    public func add(_ handler: @escaping (PlatformMediaCommand) -> Bool) -> PlatformObservation {
        let id: Int = lock.withLock {
            lastID += 1
            handlers[lastID] = handler
            return lastID
        }
        return PlatformBlockObservation { [weak self] in self?.remove(id) }
    }

    public func send(_ command: PlatformMediaCommand) -> Bool {
        let current = lock.withLock { handlers.sorted { $0.key > $1.key }.map(\.value) }
        return current.contains { $0(command) }
    }

    private func remove(_ id: Int) {
        let removed = lock.withLock { handlers.removeValue(forKey: id) }
        withExtendedLifetime(removed) {}
    }
}

public final class MemoryMediaControls: PlatformMediaControls {
    public private(set) var item: PlatformNowPlaying?
    public private(set) var available: PlatformMediaCommands = []
    public let handlers = PlatformMediaCommandHandlers()

    public init() {}

    public func publish(_ item: PlatformNowPlaying?) { self.item = item }
    public func setAvailable(_ commands: PlatformMediaCommands) { available = commands }
    public func observeCommands(_ handler: @escaping (PlatformMediaCommand) -> Bool) -> PlatformObservation { handlers.add(handler) }

    @discardableResult public func send(_ command: PlatformMediaCommand) -> Bool {
        available.allows(command) && handlers.send(command)
    }
}
