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

    private struct Shown {
        var state: WindowsMediaState
        var artwork: PlatformImage?
        var position: Double
        var at: Double
        var advance: Double

        func expected(at time: Double) -> Double { state.timeline.atEnd ? position : position + max(0, time - at) * advance }
    }

    private enum Step {
        case apply(Shown, WindowsMediaChanges)
        case clear
    }

    private let host: WindowsMediaHost
    private let now: () -> Double
    private let schedule: Schedule
    private let handlers = PlatformMediaCommandHandlers()
    private let lock = NSLock()
    private var item: PlatformNowPlaying?
    private var publishedAt = 0.0
    private var rate = 1.0
    private var available: PlatformMediaCommands = []
    private var shown: Shown?
    private var isApplying = false
    private var needsSync = false
    private var controlsGeneration = 0
    private var controlsPresent = true
    private var refresh: PlatformObservation?
    private var refreshID = 0
    private var refreshDeadline: Double?
    private var observation: PlatformObservation?

    public init(host: WindowsMediaHost, now: @escaping () -> Double = { ProcessInfo.processInfo.systemUptime }, schedule: @escaping Schedule = WindowsMediaControls.scheduleOnBackgroundQueue) {
        self.host = host
        self.now = now
        self.schedule = schedule
        observation = host.observe { [weak self] in self?.receive($0) }
    }

    deinit {
        observation?.cancel()
        refresh?.cancel()
        if shown != nil { host.clear() }
    }

    public static func scheduleOnBackgroundQueue(_ delay: TimeInterval, _ action: @escaping () -> Void) -> PlatformObservation {
        let work = DispatchWorkItem(block: action)
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + delay, execute: work)
        return PlatformBlockObservation { work.cancel() }
    }

    public func publish(_ item: PlatformNowPlaying?) {
        lock.withLock {
            if let item = item, item.rate > 0 { rate = item.rate }
            self.item = item
            publishedAt = now()
        }
        sync()
    }

    public func setAvailable(_ commands: PlatformMediaCommands) {
        lock.withLock { available = commands }
        sync()
    }

    public func observeCommands(_ handler: @escaping (PlatformMediaCommand) -> Bool) -> PlatformObservation { handlers.add(handler) }

    private func sync() {
        lock.lock()
        needsSync = true
        guard !isApplying else {
            lock.unlock()
            return
        }
        isApplying = true
        while needsSync {
            needsSync = false
            guard let step = nextStep() else { continue }
            let generation = controlsGeneration
            lock.unlock()
            let applied: Shown?
            switch step {
            case let .apply(next, changes):
                let artwork = changes.contains(.display) ? next.artwork.flatMap { PlatformPNG.encode($0, side: Self.artworkSide) } : nil
                applied = host.apply(next.state, artwork: artwork, changes: changes) ? next : nil
            case .clear:
                host.clear()
                applied = nil
            }
            lock.lock()
            shown = generation == controlsGeneration ? applied : nil
        }
        isApplying = false
        let deadline = refreshDeadlineForShown()
        if refreshDeadline == deadline {
            lock.unlock()
            return
        }
        let previous = refresh
        refresh = nil
        refreshID &+= 1
        let id = refreshID
        refreshDeadline = deadline
        lock.unlock()
        previous?.cancel()
        guard let deadline else { return }
        let next = schedule(max(0.1, deadline - now())) { [weak self] in self?.fired(id) }
        let obsolete = lock.withLock {
            guard refreshID == id else { return true }
            refresh = next
            return false
        }
        if obsolete { next.cancel() }
    }

    private func fired(_ id: Int) {
        lock.lock()
        guard refreshID == id else {
            lock.unlock()
            return
        }
        let completed = refresh
        refresh = nil
        refreshDeadline = nil
        refreshID &+= 1
        lock.unlock()
        withExtendedLifetime(completed) { sync() }
    }

    private func nextStep() -> Step? {
        guard controlsPresent else { return nil }
        let time = now()
        guard let next = snapshot(at: time) else { return shown == nil ? nil : .clear }
        guard let last = shown else { return .apply(next, .all) }
        var changes: WindowsMediaChanges = []
        if next.state.status != last.state.status || next.state.rate != last.state.rate { changes.formUnion([.playback, .timeline]) }
        if next.state.display != last.state.display { changes.formUnion([.display, .timeline]) }
        if next.artwork != last.artwork { changes.insert(.display) }
        if next.state.isNextEnabled != last.state.isNextEnabled || next.state.isPreviousEnabled != last.state.isPreviousEnabled { changes.insert(.buttons) }
        let isSeekable = next.state.timeline.maximumSeek > next.state.timeline.minimumSeek
        let wasSeekable = last.state.timeline.maximumSeek > last.state.timeline.minimumSeek
        if next.state.timeline.end != last.state.timeline.end || next.state.timeline.atEnd != last.state.timeline.atEnd ||
            isSeekable != wasSeekable || next.advance != last.advance { changes.insert(.timeline) }
        if abs(next.position - last.expected(at: time)) > (next.advance > 0 ? 0.5 : 0.01) { changes.insert(.timeline) }
        if next.advance > 0, next.position != last.position, time - last.at >= Self.timelineInterval { changes.insert(.timeline) }
        guard !changes.isEmpty else { return nil }
        guard !changes.contains(.timeline) else { return .apply(next, changes) }
        return .apply(Shown(state: next.state, artwork: next.artwork, position: last.position, at: last.at, advance: last.advance), changes)
    }

    private func refreshDeadlineForShown() -> TimeInterval? {
        guard let shown = shown, shown.advance > 0, !shown.state.timeline.atEnd else { return nil }
        return shown.at + Self.timelineInterval
    }

    private func snapshot(at time: Double) -> Shown? {
        guard let item = item else { return nil }
        let status: WindowsMediaStatus
        switch item.state {
        case .playing: status = .playing
        case .paused: status = .paused
        case .stopped: status = .stopped
        }
        let position = currentPosition(of: item, at: time)
        let ticks = Self.ticks(position), end = Self.ticks(item.duration), canSeek = available.contains(.seek) && item.duration > 0
        let timeline = WindowsMediaTimeline(position: ticks, end: end, minimumSeek: canSeek ? 0 : ticks, maximumSeek: canSeek ? end : ticks)
        let display = WindowsMediaDisplay(type: item.kind == .video ? .video : .music, title: Self.text(item.title), artist: item.artist.map(Self.text) ?? "")
        let state = WindowsMediaState(status: status, rate: rate, display: display, isNextEnabled: available.contains(.nextTrack),
                                      isPreviousEnabled: available.contains(.previousTrack), timeline: timeline)
        return Shown(state: state, artwork: host.supportsArtwork ? item.artwork : nil, position: position, at: time, advance: item.state == .playing ? item.rate : 0)
    }

    private func currentPosition(of item: PlatformNowPlaying, at time: Double) -> Double {
        item.state == .playing ? item.advanced(by: time - publishedAt).elapsed : item.elapsed
    }

    private func receive(_ event: WindowsMediaEvent) {
        switch event {
        case .controlsAvailable, .controlsLost:
            lock.withLock {
                controlsGeneration += 1
                controlsPresent = event == .controlsAvailable
                shown = nil
            }
            sync()
        case .button, .positionRequested:
            guard let command = lock.withLock({ command(for: event) }) else { return }
            _ = handlers.send(command)
        }
    }

    private func command(for event: WindowsMediaEvent) -> PlatformMediaCommand? {
        guard let item = item, shown != nil else { return nil }
        let command: PlatformMediaCommand
        switch event {
        case let .button(value):
            switch WindowsMediaButton(rawValue: value) {
            case .play: command = .play
            case .pause, .stop: command = .pause
            case .next: command = .nextTrack
            case .previous: command = .previousTrack
            case nil: return nil
            }
        case let .positionRequested(ticks):
            guard item.duration > 0, (0 ... Self.ticks(item.duration)).contains(ticks) else { return nil }
            command = .seek(min(item.duration, Double(ticks) / WindowsMediaTimeline.ticksPerSecond))
        case .controlsAvailable, .controlsLost: return nil
        }
        return available.allows(command) ? command : nil
    }

    private static func text(_ value: String) -> String {
        String(String.UnicodeScalarView(value.unicodeScalars.filter { $0.value != 0 }))
    }

    private static func ticks(_ seconds: Double) -> Int64 {
        Int64(exactly: (seconds * WindowsMediaTimeline.ticksPerSecond).rounded()) ?? .max
    }
}
