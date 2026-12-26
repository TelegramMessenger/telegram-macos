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
    private static let scale = 1_000_000.0
    private let core: DesktopMediaControls<MprisPlayer>

    public init(bus: MprisBus, now: @escaping () -> Double = { ProcessInfo.processInfo.systemUptime }) {
        core = DesktopMediaControls<MprisPlayer>(now: now, plan: { state, shown in
            let player = Self.player(state)
            let limit = player.metadata.length.map { Double($0) / Self.scale }
            let position = DesktopMediaPosition(state.position, at: state.at, advance: player.status == .playing && limit != nil ? player.rate : 0, limit: limit)
            guard let last = shown else { return .export(player, position) { bus.export(player, reply: $0) } }
            let changed = player.changes(from: last.snapshot)
            let sameTrack = player.metadata.trackID == last.snapshot.metadata.trackID
            let isPlaying = (sameTrack ? last.snapshot : player).status == .playing
            let jumped = sameTrack ? last.position.jumped(to: state.position, at: state.at, isPlaying: isPlaying) : abs(state.position) > (isPlaying ? 0.5 : 0.01)
            return .apply(player, position) {
                if !changed.isEmpty { bus.update(player, changed: changed) }
                if jumped { bus.seeked(to: DesktopMediaState.ticks(state.position, perSecond: Self.scale)) }
                return true
            }
        }, clear: { bus.withdraw() })
        core.keep(bus.observe { [weak core] event in
            switch event {
            case .busAvailable, .busLost: core?.setPresent(event == .busAvailable)
            default: core?.dispatch { Self.command(event, $0, $1) }
            }
        })
    }

    public var position: Int64 { core.scaledPosition(by: Self.scale) }
    public func publish(_ item: PlatformNowPlaying?) { core.publish(item) }
    public func setAvailable(_ commands: PlatformMediaCommands) { core.setAvailable(commands) }
    public func observeCommands(_ handler: @escaping (PlatformMediaCommand) -> Bool) -> PlatformObservation { core.observeCommands(handler) }

    private static func player(_ state: DesktopMediaState) -> MprisPlayer {
        let item = state.item
        let artists = item.artist.map(DesktopMediaState.text).flatMap { $0.isEmpty ? nil : [$0] } ?? []
        let metadata = MprisMetadata(trackID: "/org/telegram/desktop/track/\(state.track)", length: item.duration > 0 ? DesktopMediaState.ticks(item.duration, perSecond: scale) : nil,
                                     title: DesktopMediaState.text(item.title), artists: artists)
        return MprisPlayer(status: state.status(playing: .playing, paused: .paused, stopped: .stopped), rate: state.rate, metadata: metadata,
                           canGoNext: state.available.contains(.nextTrack), canGoPrevious: state.available.contains(.previousTrack), canSeek: state.available.contains(.seek) && item.duration > 0)
    }

    private static func command(_ event: MprisEvent, _ state: DesktopMediaState, _ player: MprisPlayer) -> PlatformMediaCommand? {
        switch event {
        case .play: return .play
        case .pause, .stop: return .pause
        case .playPause: return .togglePlayPause
        case .next: return .nextTrack
        case .previous: return .previousTrack
        case let .seek(offset):
            guard player.canSeek, let length = player.metadata.length else { return nil }
            let position = DesktopMediaState.ticks(state.position, perSecond: scale)
            return offset > length - position ? .nextTrack : .seek(Double(max(0, position + offset)) / scale)
        case let .setPosition(trackID, position):
            guard state.available.contains(.seek), state.item.duration > 0, trackID == "/org/telegram/desktop/track/\(state.track)", (0 ... DesktopMediaState.ticks(state.item.duration, perSecond: scale)).contains(position) else { return nil }
            return .seek(Double(position) / scale)
        case .busAvailable, .busLost: return nil
        }
    }
}
