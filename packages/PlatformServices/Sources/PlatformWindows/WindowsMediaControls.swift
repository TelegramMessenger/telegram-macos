import Foundation
import PlatformServices

public enum WindowsMediaStatus: Int32, Sendable {
    case stopped = 2, playing = 3, paused = 4
}

public enum WindowsMediaType: Int32, Sendable {
    case music = 1, video = 2
}

public enum WindowsMediaButton: Int32, Sendable {
    case play = 0, pause = 1, stop = 2, next = 6, previous = 7
}

public struct WindowsMediaDisplay: Equatable, Sendable {
    public let type: WindowsMediaType
    public let title: String
    public let artist: String
}

public struct WindowsMediaTimeline: Equatable, Sendable {
    public static let ticksPerSecond = 10_000_000.0

    public let position: Int64
    public let end: Int64
    public let minimumSeek: Int64
    public let maximumSeek: Int64

    fileprivate var atEnd: Bool { position >= end }
}

public struct WindowsMediaState: Equatable, Sendable {
    public let status: WindowsMediaStatus
    public let rate: Double
    public let display: WindowsMediaDisplay
    public let isNextEnabled: Bool
    public let isPreviousEnabled: Bool
    public let timeline: WindowsMediaTimeline
}

public struct WindowsMediaChanges: OptionSet, Sendable {
    public let rawValue: Int

    public init(rawValue: Int) {
        self.rawValue = rawValue
    }

    public static let playback = WindowsMediaChanges(rawValue: 1 << 0)
    public static let display = WindowsMediaChanges(rawValue: 1 << 1)
    public static let buttons = WindowsMediaChanges(rawValue: 1 << 2)
    public static let timeline = WindowsMediaChanges(rawValue: 1 << 3)
    public static let all: WindowsMediaChanges = [.playback, .display, .buttons, .timeline]
}

public enum WindowsMediaEvent: Equatable, Sendable {
    case button(Int32)
    case positionRequested(Int64)
    case controlsAvailable
    case controlsLost
}

public protocol WindowsMediaHost: AnyObject {
    var supportsArtwork: Bool { get }
    func apply(_ state: WindowsMediaState, changes: WindowsMediaChanges) -> Bool
    func apply(_ state: WindowsMediaState, artwork: Data?, changes: WindowsMediaChanges) -> Bool
    func clear()
    func observe(_ handler: @escaping (WindowsMediaEvent) -> Void) -> PlatformObservation
}

public extension WindowsMediaHost {
    var supportsArtwork: Bool { false }

    func apply(_ state: WindowsMediaState, artwork: Data?, changes: WindowsMediaChanges) -> Bool { apply(state, changes: changes) }
}

public final class WindowsMediaControls: PlatformMediaControls {
    public typealias Schedule = (_ delay: TimeInterval, _ action: @escaping () -> Void) -> PlatformObservation
    public static let timelineInterval: TimeInterval = 5
    public static let artworkSide = 512

    private struct Snapshot {
        let state: WindowsMediaState
        let artwork: PlatformImage?
        let advance: Double
    }

    private let core: DesktopMediaControls<Snapshot>

    public init(host: WindowsMediaHost, now: @escaping () -> Double = { ProcessInfo.processInfo.systemUptime }, schedule: @escaping Schedule = WindowsMediaControls.scheduleOnBackgroundQueue) {
        let core = DesktopMediaControls<Snapshot>(now: now, schedule: schedule, plan: { state, shown in
            let next = Self.snapshot(state, supportsArtwork: host.supportsArtwork)
            let position = DesktopMediaPosition(state.position, at: state.at, advance: next.state.timeline.atEnd ? 0 : next.advance)
            let changes = shown.map { Self.changes(from: $0, to: next, state: state) } ?? .all
            guard !changes.isEmpty else { return nil }
            let target = changes.contains(.timeline) ? position : (shown?.position ?? position)
            return .apply(next, target) {
                host.apply(next.state, artwork: changes.contains(.display) ? next.artwork.flatMap { PlatformPNG.encode($0, side: Self.artworkSide) } : nil, changes: changes)
            }
        }, refreshDeadline: { $0.advance > 0 && !$0.state.timeline.atEnd ? $1.at + Self.timelineInterval : nil }, clear: { host.clear() })
        self.core = core
        core.keep(host.observe { [weak core] event in
            switch event {
            case .controlsAvailable: core?.setPresent(true)
            case .controlsLost: core?.setPresent(false)
            case .button, .positionRequested: core?.dispatch { state, _ in Self.command(event, state) }
            }
        })
    }

    public static func scheduleOnBackgroundQueue(_ delay: TimeInterval, _ action: @escaping () -> Void) -> PlatformObservation {
        let work = DispatchWorkItem(block: action)
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + delay, execute: work)
        return PlatformBlockObservation { work.cancel() }
    }

    public func publish(_ item: PlatformNowPlaying?) { core.publish(item) }
    public func setAvailable(_ commands: PlatformMediaCommands) { core.setAvailable(commands) }
    public func observeCommands(_ handler: @escaping (PlatformMediaCommand) -> Bool) -> PlatformObservation { core.observeCommands(handler) }

    private static func snapshot(_ state: DesktopMediaState, supportsArtwork: Bool) -> Snapshot {
        let item = state.item, scale = WindowsMediaTimeline.ticksPerSecond
        let ticks = DesktopMediaState.ticks(state.position, perSecond: scale), end = DesktopMediaState.ticks(item.duration, perSecond: scale)
        let canSeek = state.available.contains(.seek) && item.duration > 0
        let timeline = WindowsMediaTimeline(position: ticks, end: end, minimumSeek: canSeek ? 0 : ticks, maximumSeek: canSeek ? end : ticks)
        let display = WindowsMediaDisplay(type: item.kind == .video ? .video : .music, title: DesktopMediaState.text(item.title), artist: item.artist.map(DesktopMediaState.text) ?? "")
        let media = WindowsMediaState(status: state.status(playing: .playing, paused: .paused, stopped: .stopped), rate: state.rate, display: display,
                                      isNextEnabled: state.available.contains(.nextTrack), isPreviousEnabled: state.available.contains(.previousTrack), timeline: timeline)
        return Snapshot(state: media, artwork: supportsArtwork ? item.artwork : nil, advance: item.state == .playing ? item.rate : 0)
    }

    private static func changes(from last: DesktopMediaControls<Snapshot>.Shown, to next: Snapshot, state: DesktopMediaState) -> WindowsMediaChanges {
        var changes: WindowsMediaChanges = []
        if next.state.status != last.snapshot.state.status || next.state.rate != last.snapshot.state.rate { changes.formUnion([.playback, .timeline]) }
        if next.state.display != last.snapshot.state.display { changes.formUnion([.display, .timeline]) }
        if next.artwork != last.snapshot.artwork { changes.insert(.display) }
        if next.state.isNextEnabled != last.snapshot.state.isNextEnabled || next.state.isPreviousEnabled != last.snapshot.state.isPreviousEnabled { changes.insert(.buttons) }
        let isSeekable = next.state.timeline.maximumSeek > next.state.timeline.minimumSeek
        let wasSeekable = last.snapshot.state.timeline.maximumSeek > last.snapshot.state.timeline.minimumSeek
        if next.state.timeline.end != last.snapshot.state.timeline.end || next.state.timeline.atEnd != last.snapshot.state.timeline.atEnd ||
            isSeekable != wasSeekable || next.advance != last.snapshot.advance { changes.insert(.timeline) }
        if last.position.jumped(to: state.position, at: state.at, isPlaying: next.advance > 0) { changes.insert(.timeline) }
        if next.advance > 0, state.position != last.position.value, state.at - last.position.at >= Self.timelineInterval { changes.insert(.timeline) }
        return changes
    }

    private static func command(_ event: WindowsMediaEvent, _ state: DesktopMediaState) -> PlatformMediaCommand? {
        switch event {
        case let .button(value):
            switch WindowsMediaButton(rawValue: value) {
            case .play: return .play
            case .pause, .stop: return .pause
            case .next: return .nextTrack
            case .previous: return .previousTrack
            case nil: return nil
            }
        case let .positionRequested(ticks):
            let duration = state.item.duration, scale = WindowsMediaTimeline.ticksPerSecond
            guard duration > 0, (0 ... DesktopMediaState.ticks(duration, perSecond: scale)).contains(ticks) else { return nil }
            return .seek(min(duration, Double(ticks) / scale))
        case .controlsAvailable, .controlsLost: return nil
        }
    }
}
