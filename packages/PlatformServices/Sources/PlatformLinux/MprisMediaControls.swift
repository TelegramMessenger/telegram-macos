import Foundation
import PlatformServices

public struct MprisMetadata: Equatable, Sendable {
    public let trackID: String
    public let length: Int64?
    public let title: String
    public let artists: [String]
}

public struct MprisPlayer: Equatable, Sendable {
    public enum Status: String, Sendable {
        case playing = "Playing", paused = "Paused", stopped = "Stopped"
    }

    public let status: Status
    public let rate: Double
    public let metadata: MprisMetadata
    public let canGoNext: Bool
    public let canGoPrevious: Bool
    public let canSeek: Bool

    func changes(from old: MprisPlayer) -> Set<MprisProperty> {
        var changed: Set<MprisProperty> = []
        if status != old.status { changed.insert(.status) }
        if rate != old.rate { changed.insert(.rate) }
        if metadata != old.metadata { changed.insert(.metadata) }
        if canGoNext != old.canGoNext { changed.insert(.canGoNext) }
        if canGoPrevious != old.canGoPrevious { changed.insert(.canGoPrevious) }
        if canSeek != old.canSeek { changed.insert(.canSeek) }
        return changed
    }
}

public enum MprisProperty: String, Sendable {
    case status = "PlaybackStatus", rate = "Rate", metadata = "Metadata"
    case canGoNext = "CanGoNext", canGoPrevious = "CanGoPrevious", canSeek = "CanSeek"
}

public enum MprisEvent: Equatable, Sendable {
    case play, pause, playPause, stop, next, previous
    case seek(offset: Int64)
    case setPosition(trackID: String, position: Int64)
    case busAvailable
    case busLost
}

public protocol MprisBus: AnyObject {
    func export(_ player: MprisPlayer, reply: @escaping (Bool) -> Void)
    func update(_ player: MprisPlayer, changed: Set<MprisProperty>)
    func seeked(to position: Int64)
    func withdraw()
    func observe(_ handler: @escaping (MprisEvent) -> Void) -> PlatformObservation
}

public final class MprisMediaControls: PlatformMediaControls {
    private struct Shown {
        var player: MprisPlayer
        var position: Double
        var at: Double

        func expected(at time: Double) -> Double {
            guard player.status == .playing, let length = player.metadata.length else { return position }
            return min(Double(length) / 1_000_000, position + max(0, time - at) * player.rate)
        }
    }

    private let bus: MprisBus
    private let now: () -> Double
    private let handlers = PlatformMediaCommandHandlers()
    private let lock = NSLock()
    private var item: PlatformNowPlaying?
    private var publishedAt = 0.0
    private var track = 0
    private var rate = 1.0
    private var available: PlatformMediaCommands = []
    private var busAvailable = true
    private var pendingExport: UUID?
    private var shown: Shown?
    private var observation: PlatformObservation?

    public init(bus: MprisBus, now: @escaping () -> Double = { ProcessInfo.processInfo.systemUptime }) {
        self.bus = bus
        self.now = now
        observation = bus.observe { [weak self] in self?.receive($0) }
    }

    deinit {
        observation?.cancel()
        if pendingExport != nil || shown != nil { bus.withdraw() }
    }

    public var position: Int64 { lock.withLock { Self.microseconds(currentPosition(at: now())) } }

    public func publish(_ item: PlatformNowPlaying?) {
        lock.lock()
        let wasPublished = pendingExport != nil || shown != nil
        if let item = item, isNewTrack(item) { track += 1 }
        if let item = item, item.rate > 0 { rate = item.rate }
        self.item = item
        publishedAt = now()
        if item == nil {
            pendingExport = nil
            shown = nil
        }
        lock.unlock()
        if item != nil { sync() } else if wasPublished { bus.withdraw() }
    }

    public func setAvailable(_ commands: PlatformMediaCommands) {
        lock.withLock { available = commands }
        sync()
    }

    public func observeCommands(_ handler: @escaping (PlatformMediaCommand) -> Bool) -> PlatformObservation { handlers.add(handler) }

    private func isNewTrack(_ next: PlatformNowPlaying) -> Bool {
        guard let item = item else { return true }
        if item.trackIdentity != nil || next.trackIdentity != nil { return item.trackIdentity != next.trackIdentity }
        return item.title != next.title || item.artist != next.artist || item.kind != next.kind
    }

    private func sync() {
        lock.lock()
        guard busAvailable, let player = player(), pendingExport == nil else {
            lock.unlock()
            return
        }
        let time = now(), position = currentPosition(at: time)
        guard let last = shown else {
            let attempt = UUID()
            pendingExport = attempt
            lock.unlock()
            bus.export(player) { [weak self] in self?.exported(attempt, Shown(player: player, position: position, at: time), accepted: $0) }
            return
        }
        let changed = player.changes(from: last.player)
        let isSameTrack = player.metadata.trackID == last.player.metadata.trackID
        let expected = isSameTrack ? last.expected(at: time) : 0
        let isPlaying = (isSameTrack ? last.player : player).status == .playing
        let jumped = abs(position - expected) > (isPlaying ? 0.5 : 0.01)
        shown = Shown(player: player, position: position, at: time)
        lock.unlock()
        if !changed.isEmpty { bus.update(player, changed: changed) }
        if jumped { bus.seeked(to: Self.microseconds(position)) }
    }

    private func exported(_ attempt: UUID, _ exported: Shown, accepted: Bool) {
        lock.lock()
        guard pendingExport == attempt else {
            lock.unlock()
            return
        }
        pendingExport = nil
        shown = accepted ? exported : nil
        lock.unlock()
        if accepted { sync() }
    }

    private func player() -> MprisPlayer? {
        guard let item = item else { return nil }
        let status: MprisPlayer.Status
        switch item.state {
        case .playing: status = .playing
        case .paused: status = .paused
        case .stopped: status = .stopped
        }
        let artists = item.artist.map(Self.text).flatMap { $0.isEmpty ? nil : [$0] } ?? []
        let metadata = MprisMetadata(trackID: "/org/telegram/desktop/track/\(track)", length: item.duration > 0 ? Self.microseconds(item.duration) : nil,
                                     title: Self.text(item.title), artists: artists)
        return MprisPlayer(status: status, rate: rate, metadata: metadata, canGoNext: available.contains(.nextTrack),
                           canGoPrevious: available.contains(.previousTrack), canSeek: available.contains(.seek) && item.duration > 0)
    }

    private func currentPosition(at time: Double) -> Double {
        guard let item else { return 0 }
        return item.state == .playing ? item.advanced(by: time - publishedAt).elapsed : item.elapsed
    }

    private func receive(_ event: MprisEvent) {
        switch event {
        case .busAvailable:
            lock.withLock { busAvailable = true }
            sync()
        case .busLost:
            lock.withLock {
                busAvailable = false
                pendingExport = nil
                shown = nil
            }
        default:
            guard let command = lock.withLock({ command(for: event) }) else { return }
            _ = handlers.send(command)
        }
    }

    private func command(for event: MprisEvent) -> PlatformMediaCommand? {
        guard let player = player(), shown != nil else { return nil }
        let command: PlatformMediaCommand
        switch event {
        case .play: command = .play
        case .pause, .stop: command = .pause
        case .playPause: command = .togglePlayPause
        case .next: command = .nextTrack
        case .previous: command = .previousTrack
        case let .seek(offset):
            guard player.canSeek, let length = player.metadata.length else { return nil }
            let position = Self.microseconds(currentPosition(at: now()))
            command = offset > length - position ? .nextTrack : .seek(Double(max(0, position + offset)) / 1_000_000)
        case let .setPosition(trackID, position):
            guard player.canSeek, trackID == player.metadata.trackID, let length = player.metadata.length, (0 ... length).contains(position) else { return nil }
            command = .seek(Double(position) / 1_000_000)
        case .busAvailable, .busLost: return nil
        }
        return available.allows(command) ? command : nil
    }

    private static func text(_ value: String) -> String {
        String(String.UnicodeScalarView(value.unicodeScalars.filter { $0.value != 0 }))
    }

    private static func microseconds(_ seconds: Double) -> Int64 {
        Int64(exactly: (seconds * 1_000_000).rounded()) ?? .max
    }
}
