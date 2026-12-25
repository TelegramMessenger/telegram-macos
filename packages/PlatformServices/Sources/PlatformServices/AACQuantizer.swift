import Foundation

struct AACQuad {
    let size: SIMD4<Float>
    let curved: SIMD4<Float>
    let sign: SIMD4<Int32>
    let quadWeight: SIMD4<Int32>
}

struct AACLayout {
    var sequence: AACWindowSequence = .long
    var groups: [Int] = []
    var bands = 0
    var starts: [Int] = []
    private var widths: [Int] = []

    mutating func configure(sequence: AACWindowSequence, groups: [Int], widths: [Int], bands: Int) {
        self.sequence = sequence
        self.groups = groups
        self.widths = widths
        self.bands = bands
        starts.removeAll(keepingCapacity: true)
        let needed = groups.count * bands + 1
        if starts.capacity < needed { starts.reserveCapacity(needed) }
        starts.append(0)
        var cursor = 0
        for group in groups {
            for band in 0 ..< bands {
                cursor += (widths[band] >> 2) * group
                starts.append(cursor)
            }
        }
    }

    var isShort: Bool { sequence == .short }

    var bandCount: Int { starts.count - 1 }

    @inline(__always)
    func range(_ band: Int) -> Range<Int> { starts[band] ..< starts[band + 1] }

    @inline(__always)
    func bands(of group: Int) -> Range<Int> { group * bands ..< (group + 1) * bands }

    func arrangeAndMeasure(_ spectrum: [Float], lines: inout [SIMD4<Float>], energies: inout [Float]) {
        let totalQuads = starts[starts.count - 1]
        lines.removeAll(keepingCapacity: true)
        if lines.capacity < totalQuads { lines.reserveCapacity(totalQuads) }
        energies.removeAll(keepingCapacity: true)
        if energies.capacity < bandCount { energies.reserveCapacity(bandCount) }
        var first = 0
        for group in groups {
            var offset = first
            for band in 0 ..< bands {
                let width = widths[band]
                var energy = SIMD4<Float>.zero
                for window in 0 ..< group {
                    let start = offset + window * AACTransform.shortFrame
                    var line = start
                    let end = start + width
                    while line < end {
                        let quad = SIMD4(spectrum[line], spectrum[line + 1], spectrum[line + 2], spectrum[line + 3])
                        lines.append(quad)
                        energy += quad * quad
                        line += 4
                    }
                }
                energies.append(energy.sum())
                offset += width
            }
            first += group * AACTransform.shortFrame
        }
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
    private static let candidates = 6
    private static let uncached = SIMD2<Float>(-1, 0)

    private struct BandInfo {
        let start: Int
        let end: Int
        let lowestFactor: Int
        let inGroupPlus1: Int
        let energy: Float
        let allowed: Float
        let peak: Float
        let baseLog: Float
        let baseWeight: Float
    }

    private let books = AACBooks.shared
    private var groupCount = 0
    private var bandsPerGroup = 0
    private var isShort = false
    private var bands: ContiguousArray<BandInfo> = []
    private var quads: ContiguousArray<AACQuad> = []
    private var knownNoisePrice: ContiguousArray<SIMD2<Float>> = []
    private var knownCostIndex: ContiguousArray<Int16> = []
    private var probeCosts: ContiguousArray<SIMD16<UInt16>> = []
    private var touched: ContiguousArray<Int> = []
    private var steps: ContiguousArray<(band: Int, lowest: Int, origins: SIMD8<UInt8>)> = []
    private var costsBuffer: ContiguousArray<SIMD16<UInt16>> = []
    private var sectionStates: ContiguousArray<UInt32> = []
    private var sectionBooks: ContiguousArray<Int> = []

    mutating func reset(lines: [SIMD4<Float>], energies: [Float], allowed: [Float], layout: AACLayout) {
        for key in touched {
            knownNoisePrice[key] = Self.uncached
            knownCostIndex[key] = -1
        }
        touched.removeAll(keepingCapacity: true)
        probeCosts.removeAll(keepingCapacity: true)
        quads.removeAll(keepingCapacity: true)
        bands.removeAll(keepingCapacity: true)

        groupCount = layout.groups.count
        bandsPerGroup = layout.bands
        isShort = layout.isShort

        let bandCount = energies.count
        let knownNeeded = bandCount << 8
        if knownNoisePrice.count < knownNeeded {
            knownNoisePrice.append(contentsOf: repeatElement(Self.uncached, count: knownNeeded - knownNoisePrice.count))
            knownCostIndex.append(contentsOf: repeatElement(-1, count: knownNeeded - knownCostIndex.count))
        }
        if quads.capacity < lines.count { quads.reserveCapacity(lines.count) }
        if bands.capacity < bandCount { bands.reserveCapacity(bandCount) }
        let probeCap = bandCount * 16
        if probeCosts.capacity < probeCap { probeCosts.reserveCapacity(probeCap) }

        let ones = SIMD4<Int32>(repeating: 1)
        let weights = SIMD4<Int32>(27, 9, 3, 1)
        let starts = layout.starts
        var inGroup = 0
        for band in 0 ..< bandCount {
            var root = SIMD4<Float>.zero
            var peak = SIMD4<Float>.zero
            let start = starts[band], end = starts[band + 1]
            for index in start ..< end {
                let line = lines[index]
                let negative = line .< 0
                let size = line.replacing(with: -line, where: negative)
                let half = size.squareRoot()
                root += half
                peak.replace(with: size, where: size .> peak)
                let sign = ones.replacing(with: -1, where: negative)
                quads.append(AACQuad(size: size, curved: (size * half).squareRoot(), sign: sign, quadWeight: sign &* weights))
            }
            let r = root.sum()
            let th = allowed[band]
            let maxPeak = peak.max()
            let curvedPeak = (maxPeak * maxPeak.squareRoot()).squareRoot()
            let lowest = Float(Self.factorBias) + (16 / 3 * log2(max(curvedPeak, 1) / (Self.maximumLevel - 1))).rounded(.up)
            inGroup += 1
            bands.append(BandInfo(
                start: start,
                end: end,
                lowestFactor: Int(max(0, min(255, lowest))),
                inGroupPlus1: inGroup,
                energy: energies[band],
                allowed: th,
                peak: curvedPeak,
                baseLog: log2(6.75 * th / r),
                baseWeight: Float(4 * (end - start)) / th
            ))
            if inGroup == bandsPerGroup { inGroup = 0 }
        }
    }

    mutating func factors(relief: Float, logRelief: Float, into factors: inout [Int32]) -> Int {
        let bandCount = bands.count
        if factors.count != bandCount {
            factors = [Int32](repeating: -1, count: bandCount)
        } else {
            for i in 0 ..< bandCount { factors[i] = -1 }
        }
        if relief.isInfinite { return 0 }

        var localNoisePrice = ContiguousArray<SIMD2<Float>>()
        var localCostIndex = ContiguousArray<Int16>()
        var localTouched = ContiguousArray<Int>()
        var localCosts = ContiguousArray<SIMD16<UInt16>>()
        var localSteps = ContiguousArray<(band: Int, lowest: Int, origins: SIMD8<UInt8>)>()
        swap(&localNoisePrice, &knownNoisePrice)
        swap(&localCostIndex, &knownCostIndex)
        swap(&localTouched, &touched)
        swap(&localCosts, &probeCosts)
        swap(&localSteps, &steps)
        defer {
            swap(&localNoisePrice, &knownNoisePrice)
            swap(&localCostIndex, &knownCostIndex)
            swap(&localTouched, &touched)
            swap(&localCosts, &probeCosts)
            swap(&localSteps, &steps)
        }

        localSteps.removeAll(keepingCapacity: true)
        if localSteps.capacity < bandCount { localSteps.reserveCapacity(bandCount) }
        var totals = SIMD8<Float>.zero
        var lastLowest = -1
        let books = self.books
        let bands = self.bands
        let invRelief: Float = 1 / relief
        precondition((bandCount << 8) <= localNoisePrice.count && (bandCount << 8) <= localCostIndex.count)

        for band in 0 ..< bandCount {
            let info = bands[band]
            guard info.energy > info.allowed * relief else { continue }
            let weight = info.baseWeight * invRelief
            let g = (8 / 3) * (info.baseLog + logRelief)
            let clamped = max(-200, min(200, g))
            let rounded = clamped >= 0 ? Int(clamped + 0.5) : Int(clamped - 0.5)
            let lowest = min(256 - Self.candidates, max(info.lowestFactor, Self.factorBias - 2 + rounded))
            let baseKey = band << 8 + lowest
            var np0 = localNoisePrice[baseKey]
            var np1 = localNoisePrice[baseKey + 1]
            var np2 = localNoisePrice[baseKey + 2]
            var np3 = localNoisePrice[baseKey + 3]
            var np4 = localNoisePrice[baseKey + 4]
            var np5 = localNoisePrice[baseKey + 5]
            if np0.x < 0 || np1.x < 0 || np2.x < 0 || np3.x < 0 || np4.x < 0 || np5.x < 0 {
                if np0.x < 0 { np0 = Self.fillProbe(books: books, quads: quads, start: info.start, end: info.end, factor: lowest, peak: info.peak, energy: info.energy, key: baseKey, knownNoisePrice: &localNoisePrice, knownCostIndex: &localCostIndex, touched: &localTouched, costs: &localCosts) }
                if np1.x < 0 { np1 = Self.fillProbe(books: books, quads: quads, start: info.start, end: info.end, factor: lowest + 1, peak: info.peak, energy: info.energy, key: baseKey + 1, knownNoisePrice: &localNoisePrice, knownCostIndex: &localCostIndex, touched: &localTouched, costs: &localCosts) }
                if np2.x < 0 { np2 = Self.fillProbe(books: books, quads: quads, start: info.start, end: info.end, factor: lowest + 2, peak: info.peak, energy: info.energy, key: baseKey + 2, knownNoisePrice: &localNoisePrice, knownCostIndex: &localCostIndex, touched: &localTouched, costs: &localCosts) }
                if np3.x < 0 { np3 = Self.fillProbe(books: books, quads: quads, start: info.start, end: info.end, factor: lowest + 3, peak: info.peak, energy: info.energy, key: baseKey + 3, knownNoisePrice: &localNoisePrice, knownCostIndex: &localCostIndex, touched: &localTouched, costs: &localCosts) }
                if np4.x < 0 { np4 = Self.fillProbe(books: books, quads: quads, start: info.start, end: info.end, factor: lowest + 4, peak: info.peak, energy: info.energy, key: baseKey + 4, knownNoisePrice: &localNoisePrice, knownCostIndex: &localCostIndex, touched: &localTouched, costs: &localCosts) }
                if np5.x < 0 { np5 = Self.fillProbe(books: books, quads: quads, start: info.start, end: info.end, factor: lowest + 5, peak: info.peak, energy: info.energy, key: baseKey + 5, knownNoisePrice: &localNoisePrice, knownCostIndex: &localCostIndex, touched: &localTouched, costs: &localCosts) }
            }
            let c0 = weight * np0.x + np0.y
            let c1 = weight * np1.x + np1.y
            let c2 = weight * np2.x + np2.y
            let c3 = weight * np3.x + np3.y
            let c4 = weight * np4.x + np4.y
            let c5 = weight * np5.x + np5.y
            let least = min(min(min(c0, c1), min(c2, c3)), min(c4, c5))
            guard least < weight * info.energy else { continue }
            var origins = SIMD8<UInt8>.zero
            if lastLowest >= 0 {
                totals = books.transition(totals: totals, from: lastLowest, to: lowest, origins: &origins)
            }
            totals += SIMD8(c0, c1, c2, c3, c4, c5, .infinity, .infinity)
            localSteps.append((band, lowest, origins))
            lastLowest = lowest
        }
        var candidate = 0
        var bestTotal = totals[0]
        for index in 1 ..< Self.candidates {
            if totals[index] < bestTotal {
                bestTotal = totals[index]
                candidate = index
            }
        }
        var highest: Int32 = 0
        var stepIndex = localSteps.count - 1
        while stepIndex >= 0 {
            let step = localSteps[stepIndex]
            let value = Int32(step.lowest + candidate)
            factors[step.band] = value
            if value > highest { highest = value }
            candidate = Int(step.origins[candidate])
            stepIndex -= 1
        }
        let floorFactor = highest - Int32(AACBooks.largestStep)
        var activeBands = 0
        let curvedScales = books.curvedScales
        for band in 0 ..< bandCount {
            let raw = factors[band]
            if raw < 0 { continue }
            let clamped = raw < floorFactor ? floorFactor : raw
            let info = bands[band]
            if info.peak * curvedScales[Int(clamped) & 255] + AACBooks.rounding < 1 {
                factors[band] = -1
            } else {
                factors[band] = clamped
                if info.inGroupPlus1 > activeBands { activeBands = info.inGroupPlus1 }
            }
        }
        return activeBands
    }

    mutating func choices(_ factors: [Int32], bands active: Int, into choices: inout [AACBandChoice]) -> Int {
        choices.removeAll(keepingCapacity: true)
        let total = groupCount * active
        if choices.capacity < total { choices.reserveCapacity(total) }
        var last = 0
        for factor in factors where factor >= 0 {
            last = Int(factor)
            break
        }
        var bits = 0
        for group in 0 ..< groupCount {
            let base = group * bandsPerGroup
            costsBuffer.removeAll(keepingCapacity: true)
            if costsBuffer.capacity < active { costsBuffer.reserveCapacity(active) }
            for offset in 0 ..< active {
                let band = base + offset
                let factor = factors[band]
                let info = bands[band]
                if factor >= 0 {
                    let key = band << 8 + Int(factor)
                    let index = Int(knownCostIndex[key])
                    if index >= 0 {
                        costsBuffer.append(probeCosts[index])
                    } else {
                        let newIndex = probeCosts.count
                        knownCostIndex[key] = Int16(newIndex)
                        touched.append(key)
                        var np = SIMD2<Float>.zero
                        var bc = SIMD16<UInt16>.zero
                        books.measure(quads: quads, start: info.start, end: info.end, factor: Int(factor), peak: info.peak, energy: info.energy, noisePrice: &np, bandCosts: &bc)
                        knownNoisePrice[key] = np
                        probeCosts.append(bc)
                        costsBuffer.append(bc)
                    }
                } else {
                    costsBuffer.append(books.silence(quads: info.end - info.start))
                }
            }
            bits += books.sections(costsBuffer, isShort: isShort, states: &sectionStates, books: &sectionBooks)
            for offset in 0 ..< active {
                let band = base + offset
                let book = sectionBooks[offset]
                let raw = factors[band]
                let factor = book == 0 ? last : (raw >= 0 ? Int(raw) : last)
                if book > 0 { bits += books.stepBits(from: last, to: factor) }
                choices.append(AACBandChoice(book: book, factor: factor, isSilent: raw < 0))
                last = factor
            }
        }
        return bits
    }

    @inline(never)
    private static func fillProbe(books: AACBooks, quads: borrowing ContiguousArray<AACQuad>, start: Int, end: Int, factor: Int, peak: Float, energy: Float, key: Int, knownNoisePrice: inout ContiguousArray<SIMD2<Float>>, knownCostIndex: inout ContiguousArray<Int16>, touched: inout ContiguousArray<Int>, costs: inout ContiguousArray<SIMD16<UInt16>>) -> SIMD2<Float> {
        let index = costs.count
        knownCostIndex[key] = Int16(index)
        touched.append(key)
        var np = SIMD2<Float>.zero
        var bc = SIMD16<UInt16>.zero
        books.measure(quads: quads, start: start, end: end, factor: factor, peak: peak, energy: energy, noisePrice: &np, bandCosts: &bc)
        knownNoisePrice[key] = np
        costs.append(bc)
        return np
    }

    func write(_ choices: [AACBandChoice], bands active: Int, to bits: inout AACBits) {
        var choiceIndex = 0
        for group in 0 ..< groupCount {
            let base = group * bandsPerGroup
            for offset in 0 ..< active {
                let choice = choices[choiceIndex]
                choiceIndex += 1
                if choice.book > 0 {
                    let info = bands[base + offset]
                    books.writeBand(quads: quads, start: info.start, end: info.end, scale: books.curvedScales[choice.factor & 255], book: choice.book, isSilent: choice.isSilent, to: &bits)
                }
            }
        }
    }
}
