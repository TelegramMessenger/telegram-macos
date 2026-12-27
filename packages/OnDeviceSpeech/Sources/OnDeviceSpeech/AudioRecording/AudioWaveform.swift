import Strings
import Foundation
import TelegramRust

public final class AudioWaveform: ValueEquatable {
    public let samples: Data
    public let peak: Int32

    public init(samples: Data, peak: Int32) {
        self.samples = samples
        self.peak = peak
    }

    public convenience init(bitstream: Data, bitsPerSample: Int) {
        guard bitsPerSample == 5, bitstream.count <= 1024 * 1024 else {
            self.init(samples: Data(), peak: 31)
            return
        }
        let bytes = [UInt8](bitstream)
        var result = [UInt8](repeating: 0, count: (bytes.count * 8 / 5) * 2)
        guard telegram_speech_waveform_from_bitstream(5, bytes, bytes.count, &result, result.count) == TELEGRAM_RUST_DONE else {
            self.init(samples: Data(), peak: 31)
            return
        }
        self.init(samples: Data(result), peak: 31)
    }

    public func makeBitstream() -> Data {
        let numSamples = self.samples.count / 2
        guard numSamples <= 1024 * 1024 * 8 / 5 else { return Data() }
        let bytes = [UInt8](self.samples)
        var result = [UInt8](repeating: 0, count: (numSamples * 5 + 7) / 8)
        guard telegram_speech_waveform_make_bitstream(UInt64(UInt32(bitPattern: self.peak)), bytes, bytes.count, &result, result.count) == TELEGRAM_RUST_DONE else {
            return Data()
        }
        return Data(result)
    }

    public func peaks(count: Int) -> [CGFloat] {
        guard count > 0, count <= 65536, self.samples.count >= 2 else { return [] }
        let bytes = [UInt8](self.samples)
        var result = [Double](repeating: 0, count: count)
        guard telegram_speech_waveform_peaks(UInt64(count), bytes, bytes.count, &result, count * 8) == TELEGRAM_RUST_DONE else {
            return []
        }
        return result.map { CGFloat($0) }
    }

    public func isValueEqual(to rhs: AudioWaveform) -> Bool {
        self.peak == rhs.peak && self.samples == rhs.samples
    }
}
