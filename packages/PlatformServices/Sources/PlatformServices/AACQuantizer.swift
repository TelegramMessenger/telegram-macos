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
    private static let candidates = 6
    private static let wholeNumbers: Float = 8_388_608

    private struct Quad {
        let line: SIMD4<Float>
        let size: SIMD4<Float>
        let curved: SIMD4<Float>
    }

    private struct Probe {
        let noise: Float
        let price: Float
        let costs: SIMD16<Int32>
    }

    private let books = AACBooks.shared
    private let layout: AACLayout
    private let energies: [Float]
    private var quads: [Quad]
    private var roots: [Float] = []
    private var peaks: [Float] = []
    private var lowestFactors: [Int] = []
    private var probes: [Probe] = []
    private var known: [Int32]

    init(lines: [SIMD4<Float>], energies: [Float], layout: AACLayout) {
        (self.energies, self.layout) = (energies, layout)
        quads = []
        quads.reserveCapacity(lines.count)
        known = [Int32](repeating: -1, count: energies.count << 8)
        for band in energies.indices {
            var (root, peak) = (SIMD4<Float>.zero, SIMD4<Float>.zero)
            for index in layout.range(band) {
                let line = lines[index], size = line.replacing(with: -line, where: line .< 0), half = size.squareRoot()
                root += half
                peak.replace(with: size, where: size .> peak)
                quads.append(Quad(line: line, size: size, curved: (size * half).squareRoot()))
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
        steps.reserveCapacity(energies.count)
        for band in energies.indices where energies[band] > allowed[band] * relief {
            let weight = Float(4 * layout.range(band).count) / (allowed[band] * relief)
            let guess = (8 / 3 * log2(6.75 * allowed[band] * relief / roots[band])).rounded()
            let lowest = min(256 - Self.candidates, max(lowestFactors[band], Self.factorBias - 2 + Int(max(-200, min(200, guess)))))
            var (costs, least) = (SIMD8<Float>(repeating: .infinity), Float.infinity)
            for candidate in 0 ..< Self.candidates {
                let index = probe(band, lowest + candidate), cost = weight * probes[index].noise + probes[index].price
                costs[candidate] = cost
                least = min(least, cost)
            }
            guard least < weight * energies[band] else { continue }
            var origins = SIMD8<Int32>.zero
            if let last = steps.last {
                var next = SIMD8<Float>(repeating: .infinity)
                for origin in 0 ..< Self.candidates {
                    let total = totals[origin] + books.stepPrices(from: last.lowest + origin, to: lowest), isLess = total .< next
                    next.replace(with: total, where: isLess)
                    origins.replace(with: Int32(origin), where: isLess)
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
        choices.reserveCapacity(layout.groups.count * bands)
        var last = factors.lazy.compactMap { $0 }.first ?? 0
        for group in layout.groups.indices {
            let range = layout.bands(of: group).prefix(bands)
            var costs: [SIMD16<Int32>] = []
            costs.reserveCapacity(range.count)
            for band in range {
                if let factor = factors[band] { costs.append(probes[probe(band, factor)].costs) } else { costs.append(books.silence(quads: layout.range(band).count)) }
            }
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

    @inline(__always)
    private mutating func probe(_ band: Int, _ factor: Int) -> Int {
        let index = Int(known[band << 8 + factor])
        return index >= 0 ? index : measured(band, factor)
    }

    @inline(never)
    private mutating func measured(_ band: Int, _ factor: Int) -> Int {
        let step = books.steps[factor], scale = books.curvedScales[factor], largest = Int(peaks[band] * scale + Self.rounding)
        var noise = SIMD4<Float>.zero, lengths = AACBooks.Lengths()
        for quad in quads[layout.range(band)] {
            let level = Self.level(quad, scale), error = quad.size - step * books.power(level)
            noise += error * error
            books.add(level, sign: quad.line, largest: largest, to: &lengths)
        }
        let costs = books.costs(largest: largest, lengths: lengths)
        known[band << 8 + factor] = Int32(probes.count)
        probes.append(Probe(noise: noise.sum(), price: AACBooks.priceOfBit * Float(AACBooks.least(costs)), costs: costs))
        return probes.count - 1
    }

    @inline(__always)
    private static func level(_ quad: Quad, _ scale: Float) -> SIMD4<Int32> {
        let value = quad.curved * scale + Self.rounding, shifted = value + Self.wholeNumbers
        let bits = SIMD4(shifted.x.bitPattern, shifted.y.bitPattern, shifted.z.bitPattern, shifted.w.bitPattern)
        let nearest = SIMD4<Int32>(truncatingIfNeeded: bits & 0x7f_ffff)
        return nearest.replacing(with: nearest &- 1, where: shifted - Self.wholeNumbers .> value)
    }

    func write(_ choices: [AACBandChoice], bands: Int, to bits: inout AACBits) {
        let coded = layout.groups.indices.flatMap { layout.bands(of: $0).prefix(bands) }
        for (band, choice) in zip(coded, choices) where choice.book > 0 {
            for index in layout.range(band) {
                books.write(choice.isSilent ? .zero : Self.level(quads[index], books.curvedScales[choice.factor]), signs: quads[index].line, book: choice.book, to: &bits)
            }
        }
    }
}
