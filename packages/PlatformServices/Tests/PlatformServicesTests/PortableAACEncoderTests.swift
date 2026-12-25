import Foundation
@testable import PlatformServices
import XCTest

final class PortableAACEncoderTests: XCTestCase {
    private struct Noise {
        private var state: UInt32
        init(_ seed: UInt32) { state = seed }

        mutating func next() -> Float {
            state = (state &* 1_103_515_245 &+ 12_345) & 0x7FFF_FFFF
            return Float(state >> 8) / 4_194_304 - 1
        }
    }

    private static let time = PlatformVideoTime(ticks: 0, timescale: 1)

    private func buffer(_ samples: [Float], channels: Int = 1, rate: Int) throws -> PlatformAudioBuffer {
        try XCTUnwrap(PlatformAudioSampleBuffer(PlatformAudioSample(samples: samples, channels: channels, sampleRate: rate, time: try XCTUnwrap(Self.time))))
    }

    private func encoder(rate: Int = 44_100, channels: Int = 1, bitRate: Int = 64_000) throws -> PlatformAACEncoder {
        try XCTUnwrap(Platform.headless().makeAACEncoder(PlatformAACEncoderConfiguration(outputSampleRate: rate, outputChannels: channels, bitRate: bitRate)))
    }

    private func packets(_ samples: [Float], inputChannels: Int? = nil, inputRate: Int? = nil, rate: Int = 44_100, channels: Int = 1, bitRate: Int = 64_000, piece: Int = 4_096) throws -> [Data] {
        let encoder = try encoder(rate: rate, channels: channels, bitRate: bitRate), inputChannels = inputChannels ?? channels
        var packets: [Data] = []
        for start in stride(from: 0, to: samples.count, by: piece * inputChannels) {
            let part = Array(samples[start ..< min(samples.count, start + piece * inputChannels)])
            packets += try XCTUnwrap(encoder.encode(try buffer(part, channels: inputChannels, rate: inputRate ?? rate)))
        }
        return try packets + XCTUnwrap(encoder.finish())
    }

    private func decoded(_ packets: [Data], rate: Int, channels: Int) throws -> [[Double]] {
        let frames = try AACReader.frames(packets, rate: rate, channels: channels)
        return (0 ..< channels).map { Array(AACReader.sound(frames, channel: $0).dropFirst(1024)) }
    }

    private func tones(_ frequencies: [Double], amplitude: Double = 0.2, rate: Int, count: Int) -> [Float] {
        (0 ..< count).map { index in Float(frequencies.reduce(0) { $0 + amplitude * sin(2 * Double.pi * $1 * Double(index) / Double(rate)) }) }
    }

    private func noise(_ count: Int, seed: UInt32 = 1, amplitude: Float = 0.2) -> [Float] {
        var noise = Noise(seed)
        return (0 ..< count).map { _ in amplitude * noise.next() }
    }

    private func interleaved(_ left: [Float], _ right: [Float]) -> [Float] { zip(left, right).flatMap { [$0, $1] } }

    private func ratio<First: Collection, Second: Collection>(_ sound: First, _ copy: Second) -> Double where First.Element == Float, Second.Element == Double {
        let power = sound.reduce(0) { $0 + Double($1) * Double($1) }, error = zip(sound, copy).reduce(0) { $0 + pow(Double($1.0) - $1.1, 2) }
        return 10 * log10(power / max(error, 1e-20))
    }

    func testTheReaderDecodesAnotherEncoder() throws {
        let sounds = [(0.3, 0.1, 3_000.0), (0.25, 0.15, 5_200.0)].map { low, high, frequency -> [Float] in
            var noise = Noise(7)
            return (0 ..< 3 * 1024).map { index in
                let time = 2 * Double.pi * Double(index) / 44_100
                return Float(low * sin(440 * time) + high * sin(frequency * time)) + 0.02 * noise.next()
            }
        }
        var books = Set<Int>()
        for (rate, channels, packets) in AACFixtures.all {
            let frames = try AACReader.frames(packets.map { try XCTUnwrap(Data(base64Encoded: $0)) }, rate: rate, channels: channels)
            XCTAssertEqual(frames.map(\.sequence), [1, 2, 3, 0], "\(rate)")
            for frame in frames { books.formUnion(frame.channels.flatMap { $0.books.joined() }) }
            for (channel, sound) in sounds.prefix(channels).enumerated() {
                XCTAssertGreaterThan(ratio(sound, AACReader.sound(frames, channel: channel).dropFirst(1024)), 9, "\(rate)")
            }
        }
        XCTAssertTrue(books.isSuperset(of: 1 ... 11))
    }

    func testTables() {
        let sum = { (values: [Int]) in values.reduce(UInt32(2_166_136_261)) { ($0 ^ UInt32($1)) &* 16_777_619 } }
        let books = AACCodebook.spectrum + [AACCodebook.factors]
        for book in books { XCTAssertEqual(book.codes.reduce(0) { $0 + 1 << (19 - Int($1 & 31)) }, 1 << 19) }
        XCTAssertEqual(sum(books.flatMap { $0.codes.map { Int($0) } }), 87_612_060)
        for rate in AACBands.rates {
            XCTAssertEqual(AACBands.widths(rate: rate, isShort: false)?.reduce(0, +), 1024)
            XCTAssertEqual(AACBands.widths(rate: rate, isShort: true)?.reduce(0, +), 128)
        }
        XCTAssertEqual(sum(AACBands.rates.flatMap { rate in [false, true].flatMap { AACBands.widths(rate: rate, isShort: $0) ?? [] } }), 1_705_560_381)
        XCTAssertNil(AACBands.widths(rate: 44_000, isShort: false))
    }

    func testSilenceIsAnEmptyFrame() throws {
        XCTAssertEqual(try packets([Float](repeating: 0, count: 3_000)), [Data](repeating: Data([0, 0, 0x20, 0x07]), count: 4))
        XCTAssertEqual(try packets([Float](repeating: 0, count: 3_000), channels: 2), [Data](repeating: Data([0x21, 0x10, 0, 0, 0, 0x1C]), count: 3))
    }

    func testEveryRateComesBackAtTheRightSample() throws {
        for rate in AACBands.rates {
            for channels in 1 ... 2 {
                let left = tones([0.02 * Double(rate), 0.31 * Double(rate)], rate: rate, count: 5_000), right = tones([0.05 * Double(rate)], rate: rate, count: 5_000)
                let packets = try packets(channels == 1 ? left : interleaved(left, right), rate: rate, channels: channels, bitRate: 2 * rate * channels)
                XCTAssertEqual(packets.count, 6)
                let sound = try decoded(packets, rate: rate, channels: channels)
                for (channel, wanted) in [left, right].prefix(channels).enumerated() {
                    XCTAssertGreaterThan(ratio(wanted, sound[channel]), 38, "\(rate) \(channel)")
                }
            }
        }
    }

    func testPacketsCoverTheSound() throws {
        for (count, packets) in [(1, 2), (1_023, 2), (1_024, 2), (1_025, 3), (4_096, 5), (4_097, 6)] {
            XCTAssertEqual(try self.packets(tones([500], rate: 44_100, count: count)).count, packets, "\(count)")
        }
    }

    func testSuddenSoundsUseShortWindows() throws {
        for (start, background) in [(3_000, 0), (3_300, 0.002), (3_600, 0), (3_900, 0.002)] as [(Int, Float)] {
            var sound = noise(8_192, seed: 2, amplitude: background)
            for (offset, sample) in noise(600, amplitude: 0.8).enumerated() { sound[start + offset] = sample * exp(-Float(offset) / 150) }
            let frames = try AACReader.frames(packets(sound), rate: 44_100, channels: 1)
            let sequences = frames.map(\.sequence), copy = AACReader.sound(frames, channel: 0).dropFirst(1024)
            XCTAssertTrue(sequences.contains(2), "\(start)")
            for (last, next) in zip(sequences, sequences.dropFirst()) {
                XCTAssertEqual(last == 1 || last == 2, next == 2 || next == 3, "\(sequences)")
            }
            XCTAssertGreaterThan(ratio(sound, copy), 7, "\(start)")
            XCTAssertLessThan(copy.prefix(start - 256).reduce(0) { max($0, abs($1)) }, 0.0005 + 2 * Double(background), "\(start)")
        }
        let steady = try AACReader.frames(packets(tones([440, 3_000], rate: 44_100, count: 16_384)), rate: 44_100, channels: 1)
        XCTAssertEqual(Set(steady.dropFirst(2).dropLast(2).map(\.sequence)), [0])
    }

    func testEqualChannelsCostNoMoreThanOne() throws {
        let sound = zip(noise(20_000), tones([700], rate: 44_100, count: 20_000)).map { $0 + $1 }
        let frames = try AACReader.frames(packets(interleaved(sound, sound), channels: 2, bitRate: 64_000), rate: 44_100, channels: 2)
        for frame in frames.dropFirst().dropLast() {
            XCTAssertEqual(Set(frame.mixed.joined()), [true])
            XCTAssertEqual(Set(frame.channels[1].books.joined()), [0])
        }
        let alone = try decoded(packets(interleaved(sound, [Float](repeating: 0, count: 20_000)), channels: 2, bitRate: 96_000), rate: 44_100, channels: 2)
        XCTAssertGreaterThan(ratio(sound, alone[0]), 9)
        XCTAssertLessThan(alone[1].reduce(0) { max($0, abs($1)) }, 0.001)
    }

    private func crowd(above lowest: Double) -> [Double] {
        (0 ..< 45).map { index -> Double in
            let step = Double(index)
            return lowest + 53 * step + 0.37 * step * step
        }
    }

    func testTheMiddleIsCodedFinerThanOneChannel() throws {
        let channels = [crowd(above: 300) + crowd(above: 5_000), crowd(above: 300)].map { tones($0, amplitude: 0.01, rate: 44_100, count: 30_000) }
        let shared = 6 ... 16, separate = 26 ... 28
        let steps = try [packets(channels[0]), packets(interleaved(channels[0], channels[1]), channels: 2, bitRate: 96_000)].enumerated().map { index, packets -> Double in
            let frames = try AACReader.frames(packets, rate: 44_100, channels: index + 1).dropFirst(4).dropLast(4)
            let differences = frames.map { frame -> Double in
                if index == 1 { XCTAssertEqual(Set(shared.map { frame.mixed[0][$0] } + separate.map { !frame.mixed[0][$0] }), [true]) }
                let average = { (bands: ClosedRange<Int>) in Double(frame.channels[0].factors[0][bands].reduce(0, +)) / Double(bands.count) }
                return average(shared) - average(separate)
            }
            return differences.reduce(0, +) / Double(differences.count)
        }
        XCTAssertLessThan(steps[1] - steps[0], -1.5)
    }

    func testBitRate() throws {
        for (rate, channels, bitRate) in [(44_100, 1, 32_000), (44_100, 2, 64_000), (48_000, 2, 192_000), (16_000, 1, 24_000)] {
            let count = 60 * 1024
            let packets = try packets(noise(count * channels), rate: rate, channels: channels, bitRate: bitRate)
            let bits = packets.reduce(0) { $0 + 8 * $1.count }, real = Double(bits) * Double(rate) / Double(count)
            XCTAssertEqual(real / Double(bitRate), 1, accuracy: 0.05, "\(bitRate)")
        }
        XCTAssertLessThan(try packets(noise(20_000), bitRate: 1).map(\.count).reduce(0, +), 20 * 128 / 8 + 6_144 / 8)
    }

    func testHostileSoundsStayInsideTheLimit() throws {
        let odd: [Float] = [.nan, .infinity, -.infinity, .greatestFiniteMagnitude, -.greatestFiniteMagnitude, .leastNonzeroMagnitude, -0, 1, -1, 1e-20]
        var noise = Noise(5)
        let sounds: [[Float]] = [
            (0 ..< 8_192).map { $0 / 50 % 2 == 0 ? 1 : -1 },
            (0 ..< 8_192).map { $0 % 2 == 0 ? .greatestFiniteMagnitude : -.greatestFiniteMagnitude },
            (0 ..< 8_192).map { odd[$0 * 7 % odd.count] },
            (0 ..< 8_192).map { _ in noise.next() * 1e6 },
            (0 ..< 8_192).map { $0 / 700 % 2 == 0 ? 0 : 4 * noise.next() },
        ]
        for sound in sounds {
            for (rate, bitRate) in [(8_000, 1), (44_100, 64_000), (48_000, .max)] {
                for channels in 1 ... 2 {
                    let packets = try packets(sound, inputRate: 48_000, rate: rate, channels: channels, bitRate: bitRate)
                    XCTAssertLessThanOrEqual(packets.map(\.count).max() ?? .max, 768 * channels)
                    XCTAssertNoThrow(try AACReader.frames(packets, rate: rate, channels: channels))
                }
            }
        }
    }

    func testHugeSamplesAreLimited() throws {
        let sound = (0 ..< 8_192).map { $0 / 400 % 2 == 0 ? Float.greatestFiniteMagnitude : -1e30 }
        for inputRate in [44_100, 48_000] {
            let copy = try decoded(packets(sound, inputRate: inputRate), rate: 44_100, channels: 1)[0]
            XCTAssertEqual(copy[2_048 ..< 6_144].reduce(0) { $0 + abs($1) } / 4_096, 4, accuracy: 0.1)
        }
    }

    func testTheSizeOfThePiecesDoesNotMatter() throws {
        let sound = zip(noise(6_000), tones([900], rate: 48_000, count: 6_000)).map { $0 + $1 }
        for inputRate in [44_100, 48_000] {
            let whole = try packets(sound, inputRate: inputRate, piece: 6_000)
            for piece in [1, 7, 1_000, 1_024] { XCTAssertEqual(try packets(sound, inputRate: inputRate, piece: piece), whole, "\(inputRate) \(piece)") }
        }
    }

    func testRatesAreConverted() throws {
        for (inputRate, rate) in [(48_000, 44_100), (44_100, 48_000), (96_000, 44_100), (192_000, 48_000), (8_000, 44_100), (44_100, 16_000), (44_099, 44_100), (47_999, 8_000)] {
            let frequencies = [0.04, 0.11].map { $0 * Double(min(inputRate, rate)) }
            let sound = tones(frequencies, rate: inputRate, count: inputRate / 8), wanted = tones(frequencies, rate: rate, count: rate / 8)
            let packets = try packets(sound, inputRate: inputRate, rate: rate, bitRate: 3 * rate)
            XCTAssertEqual(packets.count, (wanted.count + 2_047) / 1024, "\(inputRate) \(rate)")
            XCTAssertGreaterThan(ratio(wanted[300 ..< wanted.count - 300], try decoded(packets, rate: rate, channels: 1)[0].dropFirst(300)), 42, "\(inputRate) \(rate)")
        }
    }

    private func resampled(_ sound: [Float], from inputRate: Int, to rate: Int) -> [Float] {
        var resampler = AudioResampler(from: inputRate, to: rate), output: [SIMD2<Float>] = []
        for start in stride(from: 0, to: sound.count, by: 777) { resampler.write(sound[start ..< min(sound.count, start + 777)].map { SIMD2($0, -$0) }, into: &output) }
        resampler.finish(into: &output)
        XCTAssertTrue(output.allSatisfy { $0.x == -$0.y })
        return output.map(\.x)
    }

    func testTheResamplerKeepsWhatFitsAndDropsTheRest() {
        for (inputRate, rate) in [(48_000, 44_100), (44_100, 48_000), (192_000, 48_000), (8_000, 44_100), (44_099, 44_100), (47_999, 8_000), (191_999, 11_025)] {
            let frequencies = [0.04, 0.11, 0.43].map { $0 * Double(min(inputRate, rate)) }, count = rate / 8
            let output = resampled(tones(frequencies, rate: inputRate, count: inputRate / 8), from: inputRate, to: rate)
            XCTAssertEqual(Double(output.count), Double(inputRate / 8) * Double(rate) / Double(inputRate), accuracy: 0.5)
            let wanted = tones(frequencies, rate: rate, count: count)
            XCTAssertGreaterThan(ratio(wanted[300 ..< count - 300], output[300 ..< count - 300].map(Double.init)), 80, "\(inputRate) \(rate)")
        }
        let output = resampled(tones([26_000], amplitude: 1, rate: 96_000, count: 9_600), from: 96_000, to: 44_100)
        XCTAssertEqual(output.count, 4_410)
        XCTAssertLessThan(output[200 ..< 4_210].reduce(0) { max($0, abs($1)) }, 0.0001)
    }

    func testChannelsAreConverted() throws {
        let left = tones([500], rate: 44_100, count: 5_000), right = tones([800], rate: 44_100, count: 5_000)
        let one = try decoded(packets(interleaved(left, right), inputChannels: 2, channels: 1), rate: 44_100, channels: 1)
        XCTAssertGreaterThan(ratio(zip(left, right).map { ($0 + $1) / 2 }, one[0]), 25)
        let two = try decoded(packets(left, inputChannels: 1, channels: 2), rate: 44_100, channels: 2)
        XCTAssertGreaterThan(ratio(left, two[0]), 25)
        XCTAssertEqual(two[0], two[1])
    }

    func testBuffers() throws {
        let time = try XCTUnwrap(PlatformVideoTime(ticks: 3, timescale: 2)), encoder = try encoder()
        let sample = PlatformAudioSample(samples: [0.5, -1, 1, 0], channels: 2, sampleRate: 8_000, time: time)
        let buffer = try XCTUnwrap(encoder.prepareBuffer(from: sample))
        XCTAssertEqual(buffer.frameCount, 2)
        XCTAssertEqual(buffer.sampleRate, 8_000)
        XCTAssertEqual(buffer.endTime, 1.50025)
        XCTAssertEqual(PlatformAudioSampleBuffer(PlatformAudioSample(samples: [.nan, 2, -.infinity], channels: 1, sampleRate: 8_000, time: time))?.samples, [0, 2, 0])
        for (samples, channels, rate) in [([Float](), 1, 44_100), ([1, 1, 1], 2, 44_100), ([1, 1, 1], 3, 44_100), ([1], 0, 44_100), ([1], 1, 7_999), ([1], 1, 192_001)] {
            XCTAssertNil(encoder.prepareBuffer(from: PlatformAudioSample(samples: samples, channels: channels, sampleRate: rate, time: time)))
        }
        XCTAssertNil(encoder.prepareBuffer(from: NSObject()))
    }

    func testConfigurations() throws {
        for (rate, channels, bitRate) in [(44_000, 2, 64_000), (96_000, 2, 64_000), (0, 1, 64_000), (44_100, 0, 64_000), (44_100, 3, 64_000), (44_100, 2, 0), (44_100, 2, -1)] {
            XCTAssertNil(Platform.headless().makeAACEncoder(PlatformAACEncoderConfiguration(outputSampleRate: rate, outputChannels: channels, bitRate: bitRate)))
        }
        XCTAssertEqual(try encoder().primingFrames, 1024)
    }

    func testTheEndAndAChangeOfFormat() throws {
        let sound = tones([500], rate: 44_100, count: 3_000)
        let unused = try encoder()
        XCTAssertEqual(unused.finish(), [])
        XCTAssertNil(unused.encode(try buffer(sound, rate: 44_100)))
        let ended = try encoder()
        XCTAssertNotNil(ended.encode(try buffer(sound, rate: 44_100)))
        XCTAssertEqual(ended.finish()?.isEmpty, false)
        XCTAssertEqual(ended.finish(), [])
        XCTAssertNil(ended.encode(try buffer(sound, rate: 44_100)))
        for (rate, channels) in [(48_000, 1), (44_100, 2)] {
            let changed = try encoder()
            XCTAssertNotNil(changed.encode(try buffer(sound, rate: 44_100)))
            XCTAssertNil(changed.encode(try buffer(sound, channels: channels, rate: rate)))
            XCTAssertNil(changed.encode(try buffer(sound, rate: 44_100)))
            XCTAssertNil(changed.finish())
        }
    }

    func testTheTransformMatchesItsDefinition() {
        let samples = noise(2_048, amplitude: 1_000)
        var transform = AACTransform()
        var lines: [Float] = []
        for (sequence, left, right) in [(AACWindowSequence.long, 0, 0), (.long, 1, 0), (.long, 0, 1), (.start, 0, 1), (.short, 1, 1), (.stop, 1, 0)] {
            guard let shapes = (AACWindowShape(rawValue: left), AACWindowShape(rawValue: right)) as? (AACWindowShape, AACWindowShape) else { return XCTFail() }
            transform.spectrum(of: samples, sequence: sequence, shapes: shapes, into: &lines)
            for (window, (start, weights)) in AACReader.windows(sequence.rawValue, left, right).enumerated() {
                let count = weights.count / 2
                for line in Array(stride(from: 0, to: count, by: 9)) + [count - 1] {
                    var wanted = 0.0
                    for (index, weight) in weights.enumerated() {
                        let angle = Double((2 * index + 1 + count) * (2 * line + 1)) * Double.pi / Double(4 * count)
                        wanted += 2 * weight * Double(samples[start + index]) * cos(angle)
                    }
                    XCTAssertEqual(Double(lines[window * count + line]), wanted, accuracy: 0.05, "\(sequence) \(line)")
                }
            }
        }
    }

    func testNeighbouringFactorsStayWithinOneCode() {
        var layout = AACLayout()
        layout.configure(sequence: .long, groups: [1], widths: [4, 4, 4], bands: 3)
        let lines: [SIMD4<Float>] = [SIMD4(repeating: 10), SIMD4(repeating: 1e6), SIMD4(repeating: 1e8)]
        let energies = lines.map { ($0 * $0).sum() }
        let allowed: [Float] = [1e-6, 1e11, 1e-6]
        var quantizer = AACQuantizer()
        quantizer.reset(lines: lines, energies: energies, allowed: allowed, layout: layout)
        var rawFactors: [Int32] = []
        _ = quantizer.factors(relief: 1, logRelief: 0, into: &rawFactors)
        let factors = rawFactors.filter { $0 >= 0 }.map(Int.init)
        XCTAssertEqual(factors.count, 3)
        XCTAssertEqual((factors.max() ?? 0) - (factors.min() ?? 0), 60)
    }

    func testSectionsAreCounted() {
        var noise = Noise(3)
        var states: ContiguousArray<UInt32> = []
        var books: ContiguousArray<Int> = []
        for (count, isShort, escape, width) in [(51, false, 31, 5), (31, false, 31, 5), (15, true, 7, 3), (7, true, 7, 3), (1, true, 7, 3)] {
            for spread in [0, 6, 90] as [Float] {
                let costs = ContiguousArray((0 ..< count).map { _ -> SIMD16<UInt16> in
                    var cost = SIMD16<UInt16>(repeating: AACBooks.unavailable)
                    for book in 0 ..< 12 { cost[book] = UInt16(max(1, 50 + Int(spread * noise.next()))) }
                    return cost
                })
                let bits = AACBooks.shared.sections(costs, isShort: isShort, states: &states, books: &books)
                var (wanted, length) = (0, 0)
                for band in 0 ..< count {
                    wanted += Int(costs[band][books[band]])
                    length += 1
                    guard band + 1 == count || books[band + 1] != books[band] else { continue }
                    wanted += 4 + width * (length / escape + 1)
                    length = 0
                }
                XCTAssertEqual(bits, wanted, "\(count) \(spread)")
                let alone = costs.reduce(0) { $0 + Int($1.min()) + 4 + width }, together = (0 ..< 12).map { book in costs.reduce(4 + 3 * width) { $0 + Int($1[book]) } }
                XCTAssertLessThanOrEqual(bits, min(alone, together.min() ?? 0), "\(count) \(spread)")
            }
        }
    }

    func testSectionsAreTheCheapest() {
        var noise = Noise(5)
        var states: ContiguousArray<UInt32> = []
        var books: ContiguousArray<Int> = []
        for spread in [1, 9, 30] as [Float] {
            let costs = ContiguousArray((0 ..< 6).map { _ -> SIMD16<UInt16> in
                var cost = SIMD16<UInt16>(repeating: AACBooks.unavailable)
                for book in [0, 7, 11] { cost[book] = UInt16(40 + Int(spread * noise.next())) }
                return cost
            })
            var cheapest = Int.max
            for plan in 0 ..< 729 {
                var (bits, rest, last) = (0, plan, -1)
                for cost in costs {
                    let book = [0, 7, 11][rest % 3]
                    bits += Int(cost[book]) + (book == last ? 0 : 9)
                    (rest, last) = (rest / 3, book)
                }
                cheapest = min(cheapest, bits)
            }
            XCTAssertEqual(AACBooks.shared.sections(costs, isShort: false, states: &states, books: &books), cheapest, "\(spread)")
        }
        XCTAssertEqual(AACBooks.shared.sections([], isShort: false, states: &states, books: &books), 0)
    }

    func testCountedBitsAreWrittenBits() {
        let books = AACBooks.shared
        var noise = Noise(9)
        let ones = SIMD4<Int32>(repeating: 1)
        let weights = SIMD4<Int32>(27, 9, 3, 1)
        for largest in [0, 1, 2, 3, 4, 7, 12, 15, 16, 200, 8_191] {
            var quads = ContiguousArray<AACQuad>()
            var energy: Float = 0
            for _ in 0 ..< 8 {
                let level = SIMD4<Int32>(Int32(abs(noise.next()) * Float(largest)), 0, Int32(abs(noise.next()) * Float(largest)), Int32(largest))
                let signSource = SIMD4<Float>(noise.next(), noise.next(), noise.next(), noise.next())
                let sign = ones.replacing(with: -1, where: signSource .< 0)
                let curved = SIMD4<Float>(Float(level.x), Float(level.y), Float(level.z), Float(level.w))
                let size = SIMD4<Float>(books.powers[Int(level.x)], books.powers[Int(level.y)], books.powers[Int(level.z)], books.powers[Int(level.w)])
                energy += (size * size).sum()
                quads.append(AACQuad(size: size, curved: curved, sign: sign, quadWeight: sign &* weights))
            }
            var noisePrice = SIMD2<Float>.zero
            var costs = SIMD16<UInt16>.zero
            books.measure(quads: quads, start: 0, end: quads.count, factor: 100, peak: Float(largest), energy: energy, noisePrice: &noisePrice, bandCosts: &costs)
            for book in 1 ... 11 where costs[book] < AACBooks.unavailable {
                var bits = AACBits()
                for _ in 0 ..< 8 {
                    books.writeBand(quads: quads, start: 0, end: quads.count, scale: 1, book: book, isSilent: largest == 0, to: &bits)
                }
                bits.align()
                XCTAssertEqual(8 * bits.bytes.count, 8 * Int(costs[book]), "\(largest) \(book)")
                if largest == 0 { XCTAssertEqual(costs[book], books.silence(quads: quads.count)[book]) }
            }
        }
    }

    func testReusableEncodersAndCachedResamplersStayConsistent() throws {
        let sound = zip(noise(10_000, seed: 11), tones([440, 2_800], rate: 48_000, count: 10_000)).map { $0 + $1 }
        let first = try packets(sound, inputRate: 48_000, rate: 44_100, channels: 1, bitRate: 64_000)
        let second = try packets(sound, inputRate: 48_000, rate: 44_100, channels: 1, bitRate: 64_000)
        XCTAssertEqual(first, second)
        let stereo = interleaved(sound, noise(10_000, seed: 13))
        let stereoFirst = try packets(stereo, inputRate: 48_000, rate: 44_100, channels: 2, bitRate: 128_000)
        let stereoSecond = try packets(stereo, inputRate: 48_000, rate: 44_100, channels: 2, bitRate: 128_000)
        XCTAssertEqual(stereoFirst, stereoSecond)
    }
}
