import TelegramRust

public struct AudioFeatureFrame: Equatable {
    public var time: Double
    public var bassDB: Float
    public var levelDB: Float
    public var flux: Float

    public init(time: Double, bassDB: Float, levelDB: Float, flux: Float) {
        (self.time, self.bassDB, self.levelDB, self.flux) = (time, bassDB, levelDB, flux)
    }
}

public final class AudioFeatureExtractor {
    public static let frameLength = 2048
    public static let hop = 512
    private let id: UInt64

    public var bufferedSampleCount: Int { Int(place[0]) }
    public var nextSampleTime: Double { place[1] }

    private var place: [Double] {
        var place = [0.0, 0]
        _ = telegram_music_sound_place(id, [Double](), 0, &place, 16)
        return place
    }

    public init?(sampleRate: Double) {
        guard let id = telegram_music_sound_open(0, [sampleRate], 8).object else { return nil }
        self.id = id
    }

    deinit { _ = loom_bridge_free(id) }

    public func reset(at time: Double) {
        var none = 0.0
        _ = telegram_music_sound_reset(id, [time], 8, &none, 0)
    }

    public func append<Samples: RandomAccessCollection>(int16 samples: Samples, channels: Int) -> [AudioFeatureFrame] where Samples.Element == Int16 {
        let input = [Int16(clamping: channels)] + samples
        return frames(telegram_music_sound_whole(id, input, input.count * 2))
    }

    public func append<Samples: Collection>(_ samples: Samples) -> [AudioFeatureFrame] where Samples.Element == Float {
        let input = Array(samples)
        return frames(telegram_music_sound_samples(id, input, input.count * 4))
    }

    private func frames(_ answer: TelegramRustAnswer) -> [AudioFeatureFrame] {
        (answer.bytes ?? []).withUnsafeBytes { bytes in
            stride(from: 0, to: bytes.count, by: 32).map { start in
                func number(_ index: Int) -> Double { bytes.loadUnaligned(fromByteOffset: start + index * 8, as: Double.self) }
                return AudioFeatureFrame(time: number(0), bassDB: Float(number(1)), levelDB: Float(number(2)), flux: Float(number(3)))
            }
        }
    }
}
