import Foundation
import PlatformServices

public enum WindowsMediaPlaybackStatus: String, Equatable {
    case stopped
    case playing
    case paused
    case buffering
}

public struct WindowsMediaMetadata: Equatable {
    public let title: String
    public let artist: String?
    public let isVideo: Bool

    public init(title: String, artist: String?, isVideo: Bool) {
        self.title = title
        self.artist = artist
        self.isVideo = isVideo
    }
}

public struct WindowsMediaPlayback: Equatable {
    public let status: WindowsMediaPlaybackStatus
    public let rate: Double

    public init(status: WindowsMediaPlaybackStatus, rate: Double) {
        self.status = status
        self.rate = rate
    }
}

public struct WindowsMediaTimeline: Equatable {
    public let positionTicks: Int64
    public let durationTicks: Int64?
    public let rate: Double

    public init(positionTicks: Int64, durationTicks: Int64?, rate: Double) {
        self.positionTicks = positionTicks
        self.durationTicks = durationTicks
        self.rate = rate
    }
}

public struct WindowsMediaControlsSnapshot: Equatable {
    public let metadata: WindowsMediaMetadata
    public let playback: WindowsMediaPlayback
    public let commands: PlatformMediaCommands
    public let timeline: WindowsMediaTimeline?

    public init(metadata: WindowsMediaMetadata, playback: WindowsMediaPlayback, commands: PlatformMediaCommands, timeline: WindowsMediaTimeline?) {
        self.metadata = metadata
        self.playback = playback
        self.commands = commands
        self.timeline = timeline
    }
}

public struct WindowsMediaControlSections: OptionSet, Hashable {
    public let rawValue: Int

    public init(rawValue: Int) {
        self.rawValue = rawValue
    }

    public static let metadata = WindowsMediaControlSections(rawValue: 1 << 0)
    public static let playback = WindowsMediaControlSections(rawValue: 1 << 1)
    public static let commands = WindowsMediaControlSections(rawValue: 1 << 2)
    public static let timeline = WindowsMediaControlSections(rawValue: 1 << 3)
    public static let all: WindowsMediaControlSections = [.metadata, .playback, .commands, .timeline]
}

public struct WindowsMediaControlsUpdate: Equatable {
    public let snapshot: WindowsMediaControlsSnapshot
    public let sections: WindowsMediaControlSections

    public init(snapshot: WindowsMediaControlsSnapshot, sections: WindowsMediaControlSections) {
        self.snapshot = snapshot
        self.sections = sections
    }
}

public enum WindowsMediaButton: Equatable {
    case play
    case pause
    case togglePlayPause
    case nextTrack
    case previousTrack
    case stop
}

public enum WindowsMediaControlsEvent: Equatable {
    case button(WindowsMediaButton)
    case unknownButton(String)
    case seek(positionTicks: Int64)
    case controlsAvailable
    case controlsLost
}

public protocol WindowsMediaControlsHost: AnyObject {
    @discardableResult func apply(_ update: WindowsMediaControlsUpdate) -> Bool
    @discardableResult func clear() -> Bool
    func observe(_ handler: @escaping (WindowsMediaControlsEvent) -> Void) -> PlatformObservation
}

public protocol WindowsMediaTimelineScheduling {
    func schedule(interval: TimeInterval, handler: @escaping () -> Void) -> PlatformObservation
}

public struct WindowsMediaRunLoopScheduler: WindowsMediaTimelineScheduling {
    public init() {}

    public func schedule(interval: TimeInterval, handler: @escaping () -> Void) -> PlatformObservation {
        let timer = Timer(timeInterval: interval, repeats: true) { _ in handler() }
        RunLoop.main.add(timer, forMode: .common)
        return PlatformBlockObservation { timer.invalidate() }
    }
}

public final class WindowsMediaControls: PlatformMediaControls {
    public static let timelineRefreshInterval: TimeInterval = 5

    private let host: WindowsMediaControlsHost
    private let now: () -> Double
    private let scheduler: WindowsMediaTimelineScheduling
    private let handlers = PlatformMediaCommandHandlers()
    private let lock = NSRecursiveLock()
    private var item: PlatformNowPlaying?
    private var publishedAt = 0.0
    private var available: PlatformMediaCommands = []
    private var sent: WindowsMediaControlsSnapshot?
    private var needsFullUpdate = true
    private var timelineObservation: PlatformObservation?
    private var observation: PlatformObservation?

    public init(host: WindowsMediaControlsHost, scheduler: WindowsMediaTimelineScheduling = WindowsMediaRunLoopScheduler(), now: @escaping () -> Double = { ProcessInfo.processInfo.systemUptime }) {
        self.host = host
        self.scheduler = scheduler
        self.now = now
        observation = host.observe { [weak self] event in
            self?.receive(event)
        }
    }

    deinit {
        timelineObservation?.cancel()
        observation?.cancel()
    }

    public func publish(_ item: PlatformNowPlaying?) {
        lock.lock()
        if let item = item {
            self.item = item
            publishedAt = now()
            sync()
            lock.unlock()
        } else {
            let shouldClear = self.item != nil || sent != nil
            self.item = nil
            sent = nil
            needsFullUpdate = true
            cancelTimelineRefreshLocked()
            if shouldClear {
                host.clear()
            }
            lock.unlock()
        }
    }

    public func setAvailable(_ commands: PlatformMediaCommands) {
        lock.lock()
        available = commands
        sync()
        lock.unlock()
    }

    public func observeCommands(_ handler: @escaping (PlatformMediaCommand) -> Bool) -> PlatformObservation {
        handlers.add(handler)
    }

    private func sync(forceTimeline: Bool = false) {
        lock.lock()
        guard let item = item else {
            lock.unlock()
            return
        }
        let snapshot = makeSnapshot(item, at: now())
        var sections: WindowsMediaControlSections = []
        if needsFullUpdate || sent == nil {
            sections = .all
        } else if let previous = sent {
            if snapshot.metadata != previous.metadata { sections.insert(.metadata) }
            if snapshot.playback != previous.playback { sections.insert(.playback) }
            if snapshot.commands != previous.commands { sections.insert(.commands) }
            if snapshot.timeline != previous.timeline { sections.insert(.timeline) }
        }
        if forceTimeline, snapshot.timeline != nil {
            sections.insert(.timeline)
        }
        guard !sections.isEmpty else {
            updateTimelineRefreshLocked(snapshot)
            lock.unlock()
            return
        }
        let update = WindowsMediaControlsUpdate(snapshot: snapshot, sections: sections)
        let accepted = host.apply(update)
        if accepted {
            sent = snapshot
            needsFullUpdate = false
        } else {
            needsFullUpdate = true
        }
        updateTimelineRefreshLocked(snapshot)
        lock.unlock()
    }

    private func makeSnapshot(_ item: PlatformNowPlaying, at time: Double) -> WindowsMediaControlsSnapshot {
        let current = item.advanced(by: time - publishedAt)
        let metadata = WindowsMediaMetadata(
            title: Self.text(item.title),
            artist: item.artist.map(Self.text).flatMap { $0.isEmpty ? nil : $0 },
            isVideo: item.kind == .video
        )
        let playback = WindowsMediaPlayback(status: status(for: item), rate: item.rate)
        let durationTicks = item.duration > 0 ? Self.ticks(item.duration) : nil
        let timeline = WindowsMediaTimeline(positionTicks: Self.ticks(current.elapsed), durationTicks: durationTicks, rate: item.rate)
        return WindowsMediaControlsSnapshot(metadata: metadata, playback: playback, commands: available, timeline: timeline)
    }

    private func status(for item: PlatformNowPlaying) -> WindowsMediaPlaybackStatus {
        switch item.state {
        case .playing:
            return item.rate > 0 ? .playing : .buffering
        case .paused:
            return .paused
        case .stopped:
            return .stopped
        }
    }

    private func updateTimelineRefreshLocked(_ snapshot: WindowsMediaControlsSnapshot) {
        let shouldRefresh = snapshot.playback.status == .playing && snapshot.playback.rate > 0 && snapshot.timeline?.durationTicks != nil
        if shouldRefresh {
            guard timelineObservation == nil else { return }
            timelineObservation = scheduler.schedule(interval: Self.timelineRefreshInterval) { [weak self] in
                self?.sync(forceTimeline: true)
            }
        } else {
            cancelTimelineRefreshLocked()
        }
    }

    private func cancelTimelineRefreshLocked() {
        timelineObservation?.cancel()
        timelineObservation = nil
    }

    private func receive(_ event: WindowsMediaControlsEvent) {
        switch event {
        case .controlsAvailable:
            lock.lock()
            needsFullUpdate = true
            sent = nil
            sync(forceTimeline: true)
            lock.unlock()
        case .controlsLost:
            lock.lock()
            sent = nil
            needsFullUpdate = true
            cancelTimelineRefreshLocked()
            lock.unlock()
        case .button, .unknownButton, .seek:
            guard let command = command(for: event) else { return }
            _ = handlers.send(command)
        }
    }

    private func command(for event: WindowsMediaControlsEvent) -> PlatformMediaCommand? {
        lock.lock()
        guard item != nil, sent != nil else {
            lock.unlock()
            return nil
        }
        let item = self.item
        let available = self.available
        lock.unlock()

        switch event {
        case let .button(button):
            let command: PlatformMediaCommand?
            switch button {
            case .play:
                command = .play
            case .pause:
                command = .pause
            case .togglePlayPause:
                command = .togglePlayPause
            case .nextTrack:
                command = available.contains(.nextTrack) ? .nextTrack : nil
            case .previousTrack:
                command = available.contains(.previousTrack) ? .previousTrack : nil
            case .stop:
                command = nil
            }
            guard let resolved = command, available.allows(resolved) else { return nil }
            return resolved
        case let .seek(positionTicks):
            guard available.contains(.seek), let item = item, item.duration > 0 else { return nil }
            let durationTicks = Self.ticks(item.duration)
            guard positionTicks >= 0, positionTicks <= durationTicks else { return nil }
            return .seek(Double(positionTicks) / 10_000_000)
        case .unknownButton, .controlsAvailable, .controlsLost:
            return nil
        }
    }

    private static func text(_ value: String) -> String {
        value.replacingOccurrences(of: "\0", with: "")
    }

    private static func ticks(_ seconds: Double) -> Int64 {
        guard seconds.isFinite, seconds > 0 else { return 0 }
        let value = (seconds * 10_000_000).rounded()
        if value >= Double(Int64.max) { return Int64.max }
        return Int64(value)
    }
}
