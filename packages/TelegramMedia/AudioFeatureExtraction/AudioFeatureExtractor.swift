import Foundation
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
    public static let hop = 512

    private let handle: UInt64

    public init?(sampleRate: Double) {
        var rate = sampleRate
        guard let handle = telegram_music_features_open(0, &rate, 8).object else { return nil }
        self.handle = handle
    }

    deinit {
        _ = loom_bridge_free(handle)
    }

    public func reset(at time: Double) {
        var value = time
        var empty: UInt8 = 0
        _ = telegram_music_features_reset(handle, &value, 8, &empty, 0)
    }

    public func append<Samples: RandomAccessCollection>(int16 samples: Samples, channels: Int) -> [AudioFeatureFrame] where Samples.Element == Int16 {
        guard channels > 0, !samples.isEmpty else { return [] }
        let ch = UInt32(truncatingIfNeeded: channels)
        var raw = [Int16]()
        raw.reserveCapacity(2 + samples.count)
        raw.append(Int16(bitPattern: UInt16(truncatingIfNeeded: ch)))
        raw.append(Int16(bitPattern: UInt16(truncatingIfNeeded: ch >> 16)))
        raw.append(contentsOf: samples)
        return Self.decodeFrames(telegram_music_features_append_i16(handle, raw, raw.count * 2).bytes)
    }

    public func append<Samples: Collection>(_ samples: Samples) -> [AudioFeatureFrame] where Samples.Element == Float {
        let raw = Array(samples)
        guard !raw.isEmpty else { return [] }
        return Self.decodeFrames(telegram_music_features_append_f32(handle, raw, raw.count * 4).bytes)
    }

    private static func decodeFrames(_ raw: [UInt8]?) -> [AudioFeatureFrame] {
        guard let raw, !raw.isEmpty, raw.count % 20 == 0 else { return [] }
        let count = raw.count / 20
        return (0 ..< count).map { index in
            let at = index * 20
            var timeBits: UInt64 = 0
            for shift in 0 ..< 8 { timeBits |= UInt64(raw[at + shift]) << (shift * 8) }
            let bassBits = UInt32(raw[at + 8]) | UInt32(raw[at + 9]) << 8 | UInt32(raw[at + 10]) << 16 | UInt32(raw[at + 11]) << 24
            let levelBits = UInt32(raw[at + 12]) | UInt32(raw[at + 13]) << 8 | UInt32(raw[at + 14]) << 16 | UInt32(raw[at + 15]) << 24
            let fluxBits = UInt32(raw[at + 16]) | UInt32(raw[at + 17]) << 8 | UInt32(raw[at + 18]) << 16 | UInt32(raw[at + 19]) << 24
            return AudioFeatureFrame(
                time: Double(bitPattern: timeBits),
                bassDB: Float(bitPattern: bassBits),
                levelDB: Float(bitPattern: levelBits),
                flux: Float(bitPattern: fluxBits)
            )
        }
    }
}
