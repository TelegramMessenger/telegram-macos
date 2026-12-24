import Foundation

struct AACLayout {
    let sequence: AACWindowSequence
    let groups: [Int]
    let bands: Int
    let starts: [Int]
    private let widths: [Int]

    init(sequence: AACWindowSequence, groups: [Int], widths: [Int], bands: Int) {
        (self.sequence, self.groups, self.widths, self.bands) = (sequence, groups, widths, bands)
        starts = groups.reduce(into: [0]) { starts, group in
            for width in widths.prefix(bands) { starts.append(starts[starts.count - 1] + width / 4 * group) }
        }
    }

    var isShort: Bool { sequence == .short }

    func range(_ band: Int) -> Range<Int> { starts[band] ..< starts[band + 1] }

    func bands(of group: Int) -> Range<Int> { group * bands ..< (group + 1) * bands }

    func arranged(_ lines: [Float]) -> [SIMD4<Float>] {
        var result: [SIMD4<Float>] = []
        result.reserveCapacity(starts[starts.count - 1])
        var first = 0
        for group in groups {
            var offset = first
            for width in widths.prefix(bands) {
                for window in 0 ..< group {
                    let start = offset + window * AACTransform.shortFrame
                    for line in stride(from: start, to: start + width, by: 4) {
                        result.append(SIMD4(lines[line], lines[line + 1], lines[line + 2], lines[line + 3]))
                    }
                }
                offset += width
            }
            first += group * AACTransform.shortFrame
        }
        return result
    }

    func energies(_ lines: [SIMD4<Float>]) -> [Float] {
        (0 ..< starts.count - 1).map { band in lines[range(band)].reduce(into: SIMD4<Float>.zero) { $0 += $1 * $1 }.sum() }
    }
}

struct AACBandChoice {
    let book: Int
    let factor: Int
    let isSilent: Bool
}

struct AACQuantizer {
    private static let factorBias = 100
    private static let maximumLevel: Float = 8191
    private static let rounding: Float = 0.4054
    private static let priceOfBit: Float = 1.386
    private static let candidates = 6

    private struct Probe {
        let noise: Float
        let costs: SIMD16<Int32>
    }

    private let books = AACBooks.shared
    private let layout: AACLayout
    private let lines: [SIMD4<Float>]
    private let energies: [Float]
    private var curved: [SIMD4<Float>]
    private var levels: [SIMD4<Int32>]
    private var roots: [Float] = []
    private var peaks: [Float] = []
    private var lowestFactors: [Int] = []
    private var probes: [Probe] = []
    private var known: [Int32]

    init(lines: [SIMD4<Float>], energies: [Float], layout: AACLayout) {
        (self.lines, self.energies, self.layout) = (lines, energies, layout)
        curved = lines
        levels = [SIMD4<Int32>](repeating: .zero, count: lines.count)
        known = [Int32](repeating: -1, count: energies.count << 8)
        for band in energies.indices {
            var (root, peak) = (SIMD4<Float>.zero, SIMD4<Float>.zero)
            for index in layout.range(band) {
                let size = pointwiseMax(lines[index], -lines[index]), half = size.squareRoot()
                root += half
                peak = pointwiseMax(peak, size)
                curved[index] = (size * half).squareRoot()
            }
            roots.append(root.sum())
            peaks.append((peak.max() * peak.max().squareRoot()).squareRoot())
            let lowest = Float(Self.factorBias) + (16 / 3 * log2(max(peaks[band], 1) / (Self.maximumLevel - 1))).rounded(.up)
            lowestFactors.append(Int(max(0, min(255, lowest))))
        }
        probes.reserveCapacity(energies.count * 16)
    }

    mutating func factors(allowed: [Float], relief: Float) -> [Int?] {
        var factors = [Int?](repeating: nil, count: energies.count)
        var steps: [(band: Int, lowest: Int, origins: SIMD8<Int32>)] = []
        var totals = SIMD8<Float>.zero
        for band in energies.indices where energies[band] > allowed[band] * relief {
            let weight = Float(4 * layout.range(band).count) / (allowed[band] * relief)
            let guess = (8 / 3 * log2(6.75 * allowed[band] * relief / roots[band])).rounded()
            let lowest = min(256 - Self.candidates, max(lowestFactors[band], Self.factorBias - 2 + Int(max(-200, min(200, guess)))))
            var (costs, least) = (SIMD8<Float>(repeating: .infinity), Float.infinity)
            for candidate in 0 ..< Self.candidates {
                let probe = probes[probe(band, lowest + candidate)]
                costs[candidate] = weight * probe.noise + Self.priceOfBit * Float(probe.costs.min())
                least = min(least, costs[candidate])
            }
            guard least < weight * energies[band] else { continue }
            var origins = SIMD8<Int32>.zero
            if let last = steps.last {
                var next = SIMD8<Float>(repeating: .infinity)
                for candidate in 0 ..< Self.candidates {
                    for origin in 0 ..< Self.candidates {
                        let total = totals[origin] + Self.priceOfBit * books.stepLength(from: last.lowest + origin, to: lowest + candidate)
                        if total < next[candidate] { (next[candidate], origins[candidate]) = (total, Int32(origin)) }
                    }
                }
                totals = next
            }
            totals += costs
            steps.append((band, lowest, origins))
        }
        var candidate = (0 ..< Self.candidates).reduce(0) { totals[$1] < totals[$0] ? $1 : $0 }
        for step in steps.reversed() {
            factors[step.band] = step.lowest + candidate
            candidate = Int(step.origins[candidate])
        }
        let highest = factors.reduce(0) { max($0, $1 ?? 0) }
        for band in factors.indices {
            guard let factor = factors[band].map({ max($0, highest - AACBooks.largestStep) }) else { continue }
            factors[band] = probes[probe(band, factor)].costs[0] == 0 ? nil : factor
        }
        return factors
    }

    mutating func choices(_ factors: [Int?], bands: Int) -> (choices: [AACBandChoice], bits: Int) {
        var choices: [AACBandChoice] = [], bits = 0
        var last = factors.lazy.compactMap { $0 }.first ?? 0
        for group in layout.groups.indices {
            let range = layout.bands(of: group).prefix(bands)
            let costs = range.map { band in factors[band].map { probes[probe(band, $0)].costs } ?? books.silence(quads: layout.range(band).count) }
            let sections = books.sections(costs, isShort: layout.isShort)
            bits += sections.bits
            for (band, book) in zip(range, sections.books) {
                let factor = book == 0 ? last : factors[band] ?? last
                if book > 0 { bits += books.stepBits(from: last, to: factor) }
                choices.append(AACBandChoice(book: book, factor: factor, isSilent: factors[band] == nil))
                last = factor
            }
        }
        return (choices, bits)
    }

    private mutating func probe(_ band: Int, _ factor: Int) -> Int {
        let slot = band << 8 + factor
        if known[slot] >= 0 { return Int(known[slot]) }
        let step = books.steps[factor], scale = books.curvedScales[factor], range = layout.range(band)
        var noise = SIMD4<Float>.zero
        for index in range {
            let level = level(index, scale)
            levels[index] = level
            let error = pointwiseMax(lines[index], -lines[index]) - step * books.power(level)
            noise += error * error
        }
        let largest = Int(peaks[band] * scale + Self.rounding)
        known[slot] = Int32(probes.count)
        probes.append(Probe(noise: noise.sum(), costs: books.costs(largest: largest, levels: levels[range], signs: lines[range])))
        return probes.count - 1
    }

    private func level(_ index: Int, _ scale: Float) -> SIMD4<Int32> {
        let value = curved[index] * scale + Self.rounding
        return SIMD4(Int32(value.x), Int32(value.y), Int32(value.z), Int32(value.w))
    }

    func write(_ choices: [AACBandChoice], bands: Int, to bits: inout AACBits) {
        let coded = layout.groups.indices.flatMap { layout.bands(of: $0).prefix(bands) }
        for (band, choice) in zip(coded, choices) where choice.book > 0 {
            for index in layout.range(band) {
                books.write(choice.isSilent ? .zero : level(index, books.curvedScales[choice.factor]), signs: lines[index], book: choice.book, to: &bits)
            }
        }
    }
}
