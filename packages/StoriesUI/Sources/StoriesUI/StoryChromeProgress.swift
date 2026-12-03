import Foundation
import LoomCore

struct StoryChromeProgress: Equatable {
    struct Clock: Equatable {
        static let tolerance: Double = 0.2

        let duration: Double
        let begin: Double
        let offset: Double
        let speed: Double
        let seek: Int

        func position(at time: Double) -> Double {
            offset + (time - begin) * speed
        }

        func continues(_ previous: Clock, at time: Double) -> Bool {
            previous.seek == seek && previous.speed == speed && previous.duration == duration && abs(previous.position(at: time) - position(at: time)) < Clock.tolerance
        }

        var value: Value {
            .record([
                "duration": .double(duration),
                "begin": .double(begin),
                "offset": .double(offset),
                "speed": .double(speed),
                "seek": .int(seek),
            ])
        }
    }

    enum Playback: Equatable {
        case playing(timestamp: Double, generation: Double, rate: Double, seek: Int)
        case stream
        case position(Double?)
    }

    var count: Int = 0
    var selected: Int = 0
    var seekable: Bool = false
    var value: Double = 0
    var clock: Clock?

    mutating func initialize(count: Int) {
        self.count = count
        value = 0
        clock = nil
    }

    mutating func apply(index: Int, seekable: Bool, duration: Double, playback: Playback) {
        selected = index
        self.seekable = seekable
        switch playback {
        case let .playing(timestamp, generation, rate, seek):
            value = StoryChromeProgress.fraction(timestamp, duration: duration)
            clock = Clock(duration: duration, begin: generation, offset: timestamp, speed: rate, seek: seek)
        case .stream:
            value = 1
            clock = nil
        case let .position(timestamp):
            value = timestamp.map { StoryChromeProgress.fraction($0, duration: duration) } ?? 0
            clock = nil
        }
    }

    static func fraction(_ timestamp: Double, duration: Double) -> Double {
        guard duration != 0 else { return 1 }
        let value = timestamp / duration
        return value.isFinite ? min(max(value, 0), 1) : 1
    }

    var bar: Value {
        .record([
            "count": .int(count),
            "selected": .int(selected),
            "seekable": .bool(seekable),
            "value": .double(value),
        ])
    }
}
