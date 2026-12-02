import Foundation
import AudioPlayerCore
import LocalAnimations
import LoomCore

enum AudioPlayerBarMedia {
    static let barTransport = "playerbar:play"
    static let playlistTransport = "audioPlaylist:playPause"
}

struct AudioPlaybackTiming: Equatable {
    var generationTimestamp: Double
    var timestamp: Double
    var baseRate: Double
    var seekId: Int
}

struct AudioPlaybackClock: Equatable {
    let duration: Double
    let begin: Double
    let offset: Double
    let speed: Double
    let seek: Int

    var value: Value {
        .record([
            "duration": .double(duration),
            "begin": .double(begin),
            "offset": .double(offset),
            "speed": .double(speed),
            "seek": .int(seek)
        ])
    }
}

struct AudioPlaybackSnapshot: Equatable {
    let progress: Double
    let fetching: Bool
    let playing: Bool
    let current: Double
    let duration: Double?
    let played: Int?
    let remaining: Int?
    let clock: AudioPlaybackClock?

    init(state: APState, songDuration: Double?, controllerPlaying: Bool, timing: AudioPlaybackTiming) {
        var progress: Double = 0
        var fetching = false
        var playing = false
        var current: Double = 0
        var duration = songDuration.flatMap { $0.isFinite && $0 > 0 ? $0 : nil }
        switch state {
        case .waiting, .stoped:
            break
        case let .playing(timestamp, playerDuration, fraction), let .paused(timestamp, playerDuration, fraction):
            if case .playing = state { playing = true }
            current = timestamp
            if playerDuration.isFinite, playerDuration > 0 { duration = playerDuration }
            progress = fraction
        case let .fetching(fraction):
            progress = Double(fraction)
            fetching = true
        }
        var played: Int?
        var remaining: Int?
        if current.isFinite {
            current = max(0, current)
            if let duration {
                current = min(current, duration)
                remaining = Int(exactly: (duration - current).rounded(.towardZero))
            }
            played = Int(exactly: current.rounded(.towardZero))
        }
        self.progress = progress.isFinite ? min(1, max(0, progress)) : 0
        self.fetching = fetching
        self.playing = playing
        self.current = current
        self.duration = duration
        self.played = played
        self.remaining = remaining
        if playing, controllerPlaying, let duration,
           timing.generationTimestamp.isFinite, timing.generationTimestamp > 0,
           timing.timestamp.isFinite, timing.baseRate.isFinite, timing.baseRate > 0 {
            self.clock = AudioPlaybackClock(duration: duration, begin: timing.generationTimestamp, offset: timing.timestamp, speed: timing.baseRate, seek: timing.seekId)
        } else {
            self.clock = nil
        }
    }
}

enum AudioPlayerBarFormat {
    static func duration(_ value: Double) -> String {
        guard value.isFinite else { return "0:00" }
        let clamped = Int(min(max(0, value), Double(Int32.max)))
        let hours = clamped / 3600
        let minutes = clamped / 60 % 60
        let seconds = clamped % 60
        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, minutes, seconds)
        }
        return String(format: "%d:%02d", minutes, seconds)
    }

    static func tooltip(duration: Double, fraction: Double) -> (current: String, total: String)? {
        guard duration.isFinite, duration > 0, fraction.isFinite else { return nil }
        return (self.duration(duration * min(max(0, fraction), 1)), self.duration(duration))
    }
}

struct AudioPlayerBarGeometry: Equatable {
    static let collapsedHeight: CGFloat = 52
    static let expandedHeight: CGFloat = 66
    static let containerInset: CGFloat = 12
    static let progressInset: CGFloat = 20
    static let collapsedThickness: CGFloat = 2
    static let thicknessGrowth: CGFloat = 4

    let width: CGFloat
    let height: CGFloat
    let thickness: CGFloat
    let lineHeight: CGFloat
    let lineY: CGFloat
    let expansion: CGFloat

    init(size: CGSize, expansion: CGFloat) {
        let expansion = min(max(expansion, 0), 1)
        let width = max(0, size.width - Self.containerInset * 2)
        let height = max(0, size.height - Self.containerInset)
        let thickness = Self.collapsedThickness + Self.thicknessGrowth * expansion
        let lineHeight = thickness + 2 * (thickness + 2) * expansion
        self.width = width
        self.height = height
        self.thickness = thickness
        self.lineHeight = lineHeight
        self.lineY = height - lineHeight
        self.expansion = expansion
    }

    static func headerHeight(expansion: CGFloat) -> CGFloat {
        collapsedHeight + (expandedHeight - collapsedHeight) * min(max(expansion, 0), 1)
    }

    var value: Value {
        .record([
            "width": .double(width),
            "height": .double(height),
            "lineY": .double(lineY),
            "lineHeight": .double(lineHeight),
            "thickness": .double(thickness),
            "expansion": .double(expansion)
        ])
    }

    var progressRect: CGRect {
        CGRect(x: Self.containerInset + Self.progressInset, y: Self.containerInset + lineY, width: max(0, width - Self.progressInset * 2), height: lineHeight)
    }
}

enum AudioTransportPlayback {
    static func sticker(for status: APController.State.Status) -> LocalAnimatedSticker? {
        switch status {
        case .playing: return .playlist_play_pause
        case .paused: return .playlist_pause_play
        case .waiting, .stopped: return nil
        }
    }

    static func startFrame(animated: Bool, isNewSticker: Bool, currentFrame: Int32, totalFrames: Int32) -> Int32 {
        guard animated else { return .max }
        return totalFrames - (isNewSticker ? currentFrame : 0)
    }
}
