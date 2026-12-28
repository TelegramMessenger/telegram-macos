import AudioFeatureExtraction
import Foundation
import TelegramRust

public struct ProfileMusicPulse: Equatable {
    public struct Hit: Equatable {
        public var since: Double
        public var accent: Double
    }

    public var beat: Double = 0.0
    public var surge: Double = 0.0
    public var bass: Double = 0.0
    public var energy: Double = 0.0
    public var since: Double = 100.0
    public var accent: Double = 0.0
    public var step: Double = 0.0
    public var recent: [Hit] = []

    public init() {}
}

public final class ProfileMusicLiveAnalysis {
    public let framesPerSecond: Double
    private let handle: UInt64

    public init(framesPerSecond: Double) {
        self.framesPerSecond = framesPerSecond
        var rate = framesPerSecond
        self.handle = telegram_music_beats_open(0, &rate, 8).object ?? 0
    }

    deinit {
        if handle != 0 { _ = loom_bridge_free(handle) }
    }

    public var tempo: Double? {
        guard handle != 0 else { return nil }
        var empty: UInt8 = 0
        var value = 0.0
        guard telegram_music_beats_tempo(handle, &empty, 0, &value, 8) == TELEGRAM_RUST_DONE else { return nil }
        return value
    }

    public func reset() {
        guard handle != 0 else { return }
        var a: UInt8 = 0, b: UInt8 = 0
        _ = telegram_music_beats_reset(handle, &a, 0, &b, 0)
    }

    public func append(_ frames: [AudioFeatureFrame]) {
        guard handle != 0, !frames.isEmpty else { return }
        var raw = [Double](repeating: 0, count: frames.count * 4)
        for index in 0 ..< frames.count {
            let base = index * 4
            raw[base] = frames[index].time
            raw[base + 1] = Double(frames[index].bassDB)
            raw[base + 2] = Double(frames[index].levelDB)
            raw[base + 3] = Double(frames[index].flux)
        }
        var empty: UInt8 = 0
        _ = telegram_music_beats_append(handle, raw, raw.count * 8, &empty, 0)
    }

    public func sample(at t: Double) -> ProfileMusicPulse? {
        guard handle != 0 else { return nil }
        var time = t
        var out = [Double](repeating: 0, count: 14)
        guard telegram_music_beats_sample(handle, &time, 8, &out, 112) == TELEGRAM_RUST_DONE else { return nil }
        var pulse = ProfileMusicPulse()
        pulse.beat = out[0]
        pulse.surge = out[1]
        pulse.bass = out[2]
        pulse.energy = out[3]
        pulse.since = out[4]
        pulse.accent = out[5]
        pulse.step = out[6]
        let count = Int(out[7])
        if count > 0 {
            pulse.recent = (0 ..< min(count, 3)).map { index in
                ProfileMusicPulse.Hit(since: out[8 + index * 2], accent: out[9 + index * 2])
            }
        }
        return pulse
    }
}
