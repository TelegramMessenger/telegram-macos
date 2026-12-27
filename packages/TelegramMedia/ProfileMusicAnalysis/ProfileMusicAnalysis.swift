import AudioFeatureExtraction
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

    public init() {
    }
}

public final class ProfileMusicLiveAnalysis {
    private let id: UInt64

    public init(framesPerSecond: Double) {
        id = telegram_music_beats_open(0, [framesPerSecond], 8).object ?? 0
    }

    deinit { _ = loom_bridge_free(id) }

    public var tempo: Double? {
        var tempo = 0.0
        return telegram_music_beats_tempo(id, [Double](), 0, &tempo, 8) == TELEGRAM_RUST_DONE ? tempo : nil
    }

    public func reset() {
        var none = 0.0
        _ = telegram_music_beats_reset(id, [Double](), 0, &none, 0)
    }

    public func append(_ frames: [AudioFeatureFrame]) {
        let numbers = frames.flatMap { [$0.time, Double($0.bassDB), Double($0.levelDB), Double($0.flux)] }
        var none = 0.0
        _ = telegram_music_beats_append(id, numbers, numbers.count * 8, &none, 0)
    }

    public func sample(at t: Double) -> ProfileMusicPulse? {
        var numbers = [Double](repeating: 0, count: 13)
        guard telegram_music_beats_sample(id, [t], 8, &numbers, numbers.count * 8) == TELEGRAM_RUST_DONE else { return nil }
        var pulse = ProfileMusicPulse()
        (pulse.beat, pulse.surge, pulse.bass, pulse.energy) = (numbers[0], numbers[1], numbers[2], numbers[3])
        (pulse.since, pulse.accent, pulse.step) = (numbers[4], numbers[5], numbers[6])
        pulse.recent = stride(from: 7, to: 13, by: 2).filter { !numbers[$0].isNaN }.map { .init(since: numbers[$0], accent: numbers[$0 + 1]) }
        return pulse
    }
}
