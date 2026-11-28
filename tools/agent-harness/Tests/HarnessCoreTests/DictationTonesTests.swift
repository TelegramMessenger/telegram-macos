import XCTest
@testable import HarnessCore

final class DictationTonesTests: XCTestCase {
    static let tones = DictationTones()

    func testTonesHaveHexsDurations() {
        let milliseconds: [DictationTone: Int] = [.start: 116, .stop: 230, .done: 330, .cancel: 225, .error: 280]
        for tone in DictationTone.allCases {
            XCTAssertEqual(Self.tones.samples[tone]?.count, milliseconds[tone]! * 48, "\(tone)")
            XCTAssertEqual(Self.tones.duration(tone), Double(milliseconds[tone]!) / 1000, accuracy: 1e-9)
        }
    }

    func testTonesReadTheirLoudnessTargetsAndNeverPassTheCeiling() {
        let hexPeaks: [DictationTone: Double] = [.start: -10.46, .stop: -14.53, .done: -13.34, .cancel: -11.88, .error: -9.46]
        for tone in DictationTone.allCases {
            let samples = Self.tones.samples[tone] ?? []
            XCTAssertEqual(DictationTones.maxMomentaryLoudness(samples), tone.loudnessTarget, accuracy: 0.1, "\(tone)")
            let pcm = Self.tones.pcm(tone).map { Double($0) / 32767 }
            XCTAssertEqual(DictationTones.maxMomentaryLoudness(pcm), tone.loudnessTarget, accuracy: 0.1, "\(tone)")
            let peak = 20 * log10(samples.map(abs).max() ?? 0)
            XCTAssertLessThanOrEqual(peak, -1.5, "\(tone)")
            XCTAssertEqual(peak, hexPeaks[tone]!, accuracy: 3, "\(tone)")
            print("\(tone.rawValue): peak \(String(format: "%.2f", peak)) dBFS, hex \(hexPeaks[tone]!)")
        }
    }

    func testTonesStartAndEndAtZero() {
        for tone in DictationTone.allCases {
            XCTAssertEqual(Self.tones.samples[tone]?.first, 0, "\(tone)")
            XCTAssertEqual(Self.tones.samples[tone]?.last, 0, "\(tone)")
            XCTAssertEqual(Self.tones.pcm(tone).first, 0)
            XCTAssertEqual(Self.tones.pcm(tone).last, 0)
        }
    }

    func testTheMeterReadsA997HzSineLikeBS1770() {
        for amplitude in [1.0, 0.1, 0.01] {
            let sine = (0..<48000).map { amplitude * sin(2 * Double.pi * 997 * Double($0) / 48000) }
            XCTAssertEqual(DictationTones.maxMomentaryLoudness(sine), 20 * log10(amplitude) - 3.01, accuracy: 0.05)
        }
    }

    func testTheTickBandPassIsAButterworthBetween5And14kHz() {
        let band = DictationTones.tickBand
        XCTAssertEqual(band.count, 2)
        XCTAssertEqual(ToneBiquad.magnitude(band, frequency: 5000, sampleRate: 48000), 0.5.squareRoot(), accuracy: 1e-9)
        XCTAssertEqual(ToneBiquad.magnitude(band, frequency: 14000, sampleRate: 48000), 0.5.squareRoot(), accuracy: 1e-9)
        XCTAssertEqual(ToneBiquad.magnitude(band, frequency: (5000.0 * 14000).squareRoot(), sampleRate: 48000), 1, accuracy: 0.02)
        XCTAssertLessThan(ToneBiquad.magnitude(band, frequency: 300, sampleRate: 48000), 0.01)
        XCTAssertLessThan(ToneBiquad.magnitude(band, frequency: 23500, sampleRate: 48000), 0.05)
    }

    func testTheSoftLimitOnlyBendsPeaksAboveTheKnee() {
        let limited = DictationTones.softLimit([0.1, -0.5, 0.95, -3])
        XCTAssertEqual(limited[0], 0.1)
        XCTAssertEqual(limited[1], -0.5)
        XCTAssertLessThan(limited[2], DictationTones.ceiling)
        XCTAssertGreaterThan(limited[3], -DictationTones.ceiling)
    }

    func testWAVDataIs16BitMono48kHzAndScalesWithVolume() {
        let wav = Self.tones.wav(.start, volume: 1)
        let count = Self.tones.samples[.start]!.count
        XCTAssertEqual(wav.count, 44 + count * 2)
        XCTAssertEqual(String(decoding: wav.prefix(4), as: UTF8.self), "RIFF")
        XCTAssertEqual(String(decoding: wav[8..<16], as: UTF8.self), "WAVEfmt ")
        func u16(_ at: Int) -> Int { Int(wav[at]) | Int(wav[at + 1]) << 8 }
        func u32(_ at: Int) -> Int { u16(at) | u16(at + 2) << 16 }
        XCTAssertEqual([u16(20), u16(22), u32(24), u16(34)], [1, 1, 48000, 16])
        XCTAssertEqual(u32(40), count * 2)
        let full = Self.tones.pcm(.stop).map { abs(Int($0)) }.max() ?? 0
        let half = Self.tones.pcm(.stop, volume: 0.5).map { abs(Int($0)) }.max() ?? 0
        XCTAssertEqual(Double(half), Double(full) / 2, accuracy: 1)
        XCTAssertTrue(Self.tones.pcm(.done, volume: 0).allSatisfy { $0 == 0 })
        XCTAssertEqual(DictationTones().pcm(.error), Self.tones.pcm(.error))
    }
}
