import Foundation

struct AACFrameEncoder {
    private static let bitsPerChannel = 6144
    private static let fewestBitsPerChannel = 128
    private static let alignment = 7
    private static let reliefs = -400 ... 799
    private static let silence = 800
    private static let reliefStride = 16
    private static let reliefScales: [Float] = (-400 ... 799).map { Float(pow(10, Double($0) / 40)) } + [.infinity]
    private static let reliefLogs: [Float] = (-400 ... 799).map { Float(log2(Double(Float(pow(10, Double($0) / 40))))) } + [.infinity]

    private struct Sound {
        var layout = AACLayout()
        var shape = AACWindowShape.sine
        var lines: [[SIMD4<Float>]]
        var energies: [[Float]]
        var thresholds: [[Float]]
        var isMixed: [Bool] = []

        init(channels: Int) {
            lines = [[SIMD4<Float>]](repeating: [], count: channels)
            energies = [[Float]](repeating: [], count: channels)
            thresholds = [[Float]](repeating: [], count: channels)
        }

        @inline(__always)
        func demand(_ band: Int, _ channel: Int) -> Float { demand(band, energies[channel][band], thresholds[channel][band]) }

        @inline(__always)
        func demand(_ band: Int, _ energy: Float, _ threshold: Float) -> Float { Float(layout.range(band).count) * log2(1 + energy / threshold) }
    }

    private struct Plan {
        var bands = 0
        var choices: [[AACBandChoice]]
        var bits = 0

        init(channels: Int) {
            choices = [[AACBandChoice]](repeating: [], count: channels)
        }
    }

    private let channels: Int
    private let longMasking: AACMasking
    private let shortMasking: AACMasking
    private let budget: Double
    private let capacity: Double
    private var reservoir: Double
    private var transform = AACTransform()
    private var shape = AACWindowShape.sine
    private var relief = 0
    private var primarySound: Sound
    private var alternateSound: Sound
    private var bestPlan: Plan
    private var trialPlan: Plan
    private var quantizers: [AACQuantizer]
    private var spectra: [[Float]]
    private var maskScratch: [Float] = []
    private var factorScratch: [[Int32]]
    private var bits = AACBits(capacity: 1536)

    init?(rate: Int, channels: Int, bitRate: Int) {
        guard let longWidths = AACBands.widths(rate: rate, isShort: false), let shortWidths = AACBands.widths(rate: rate, isShort: true) else { return nil }
        self.channels = channels
        let most = Double(Self.bitsPerChannel * channels), frames = Double(rate) / Double(AACTransform.frame)
        budget = min(most, max(Double(Self.fewestBitsPerChannel * channels), Double(bitRate) / frames))
        capacity = most - budget
        reservoir = capacity / 2
        let bandwidth = min(20_000, 4_000 + 0.3 * budget * frames / Double(channels))
        longMasking = AACMasking(rate: rate, widths: longWidths, bandwidth: bandwidth)
        shortMasking = AACMasking(rate: rate, widths: shortWidths, bandwidth: bandwidth)
        primarySound = Sound(channels: channels)
        alternateSound = Sound(channels: channels)
        bestPlan = Plan(channels: channels)
        trialPlan = Plan(channels: channels)
        quantizers = [AACQuantizer](repeating: AACQuantizer(), count: channels)
        spectra = [[Float]](repeating: [Float](repeating: 0, count: AACTransform.frame), count: channels)
        factorScratch = [[Int32]](repeating: [], count: channels)
    }

    mutating func encode(_ samples: [[Float]], sequence: AACWindowSequence) -> Data {
        analyzePrimary(samples, sequence: sequence, shape: .kaiser)
        if sequence == .long || sequence == .stop {
            analyzeAlternate(samples, sequence: sequence, shape: .sine)
            if Self.demand(alternateSound) < Self.demand(primarySound) {
                swap(&primarySound, &alternateSound)
            }
        }
        shape = primarySound.shape
        if channels == 2 { mix(&primarySound) }
        for channel in 0 ..< channels {
            quantizers[channel].reset(lines: primarySound.lines[channel], energies: primarySound.energies[channel], allowed: primarySound.thresholds[channel], layout: primarySound.layout)
        }
        searchPlan()
        let frame = write()
        reservoir = min(capacity, reservoir + budget - Double(8 * frame.count))
        return frame
    }

    private static func demand(_ sound: Sound) -> Float {
        var total: Float = 0
        let bands = sound.isMixed.count
        for channel in 0 ..< sound.energies.count {
            let energies = sound.energies[channel], thresholds = sound.thresholds[channel]
            for band in 0 ..< bands {
                total += sound.demand(band, energies[band], thresholds[band])
            }
        }
        return total
    }

    private mutating func analyzePrimary(_ samples: [[Float]], sequence: AACWindowSequence, shape next: AACWindowShape) {
        for channel in 0 ..< channels {
            transform.spectrum(of: samples[channel], sequence: sequence, shapes: (shape, next), into: &spectra[channel])
        }
        let masking = sequence == .short ? shortMasking : longMasking
        let groups = sequence == .short ? Self.groups(spectra) : [1]
        Self.populateSound(&primarySound, spectra: spectra, sequence: sequence, shape: next, groups: groups, masking: masking, channels: channels, maskScratch: &maskScratch)
    }

    private mutating func analyzeAlternate(_ samples: [[Float]], sequence: AACWindowSequence, shape next: AACWindowShape) {
        for channel in 0 ..< channels {
            transform.spectrum(of: samples[channel], sequence: sequence, shapes: (shape, next), into: &spectra[channel])
        }
        let masking = sequence == .short ? shortMasking : longMasking
        let groups = sequence == .short ? Self.groups(spectra) : [1]
        Self.populateSound(&alternateSound, spectra: spectra, sequence: sequence, shape: next, groups: groups, masking: masking, channels: channels, maskScratch: &maskScratch)
    }

    private static func populateSound(_ sound: inout Sound, spectra: [[Float]], sequence: AACWindowSequence, shape next: AACWindowShape, groups: [Int], masking: AACMasking, channels: Int, maskScratch: inout [Float]) {
        sound.layout.configure(sequence: sequence, groups: groups, widths: masking.widths, bands: masking.bands)
        sound.shape = next
        let bandCount = sound.layout.bandCount
        for channel in 0 ..< channels {
            sound.layout.arrangeAndMeasure(spectra[channel], lines: &sound.lines[channel], energies: &sound.energies[channel])
            sound.thresholds[channel].removeAll(keepingCapacity: true)
            if sound.thresholds[channel].capacity < bandCount { sound.thresholds[channel].reserveCapacity(bandCount) }
            for group in 0 ..< groups.count {
                masking.appendThresholds(for: sound.energies[channel], range: sound.layout.bands(of: group), windows: groups[group], into: &sound.thresholds[channel], scratch: &maskScratch)
            }
        }
        sound.isMixed.removeAll(keepingCapacity: true)
        if sound.isMixed.capacity < bandCount { sound.isMixed.reserveCapacity(bandCount) }
        for _ in 0 ..< bandCount { sound.isMixed.append(false) }
    }

    private static func groups(_ spectra: [[Float]]) -> [Int] {
        let size = AACTransform.shortFrame
        var levels = [Float](repeating: 1, count: AACTransform.shortWindows)
        for window in 0 ..< AACTransform.shortWindows {
            let start = window * size, end = start + size
            var level: Float = 1
            for lines in spectra {
                var i = start
                while i < end {
                    let v = lines[i]
                    level += v * v
                    i += 1
                }
            }
            levels[window] = level
        }
        var groups = [1]
        for window in 1 ..< levels.count {
            let ratio = levels[window] / levels[window - groups[groups.count - 1]]
            if ratio > 50 || ratio < 0.02 { groups.append(1) } else { groups[groups.count - 1] += 1 }
        }
        return groups
    }

    private func mix(_ sound: inout Sound) {
        let bandCount = sound.isMixed.count
        for band in 0 ..< bandCount {
            let range = sound.layout.range(band)
            var midEnergy = SIMD4<Float>.zero
            var sideEnergy = SIMD4<Float>.zero
            var index = range.lowerBound
            let end = range.upperBound
            while index < end {
                let left = sound.lines[0][index], right = sound.lines[1][index]
                let middle = (left + right) * 0.5
                let side = (left - right) * 0.5
                midEnergy += middle * middle
                sideEnergy += side * side
                index += 1
            }
            let e0 = midEnergy.sum(), e1 = sideEnergy.sum()
            let threshold = min(sound.thresholds[0][band], sound.thresholds[1][band]) / 2
            let mixed = sound.demand(band, e0, threshold) + sound.demand(band, e1, threshold)
            guard mixed < sound.demand(band, 0) + sound.demand(band, 1) else { continue }
            sound.isMixed[band] = true
            sound.thresholds[0][band] = threshold
            sound.thresholds[1][band] = threshold
            sound.energies[0][band] = e0
            sound.energies[1][band] = e1
            index = range.lowerBound
            while index < end {
                let left = sound.lines[0][index], right = sound.lines[1][index]
                sound.lines[0][index] = (left + right) * 0.5
                sound.lines[1][index] = (left - right) * 0.5
                index += 1
            }
        }
    }

    private mutating func searchPlan() {
        evaluateBestPlan(relief: relief)
        let most = min(capacity + budget, budget + reservoir) - Double(Self.alignment)
        let wanted = budget + 0.4 * (Double(bestPlan.bits) - budget) + 0.05 * (reservoir - capacity / 2)
        let target = Int(min(most, max(budget + reservoir - capacity, wanted)))
        var (low, high) = bestPlan.bits > target ? (relief, Self.silence) : (Self.reliefs.lowerBound - 1, relief)
        var stride = Self.reliefStride
        while high - low > 1 {
            let next = low < Self.reliefs.lowerBound ? max(Self.reliefs.lowerBound, high - stride)
                : high == Self.silence ? min(Self.reliefs.upperBound, low + stride) : (low + high) / 2
            evaluateTrialPlan(relief: next)
            if trialPlan.bits > target {
                low = next
            } else {
                high = next
                swap(&bestPlan, &trialPlan)
            }
            stride *= 2
        }
        relief = min(Self.reliefs.upperBound, relief + max(-10, (high - relief) / 5))
        if high == Self.silence {
            evaluateBestPlan(relief: high)
        }
    }

    private mutating func evaluateBestPlan(relief: Int) {
        let idx = relief - Self.reliefs.lowerBound
        let scale = Self.reliefScales[idx], logScale = Self.reliefLogs[idx]
        var bands = 0
        for channel in 0 ..< channels {
            let active = quantizers[channel].factors(relief: scale, logRelief: logScale, into: &factorScratch[channel])
            if active > bands { bands = active }
        }
        bestPlan.bands = bands
        var totalBits = headerBits(primarySound, bands: bands)
        for channel in 0 ..< channels {
            totalBits += quantizers[channel].choices(factorScratch[channel], bands: bands, into: &bestPlan.choices[channel])
        }
        bestPlan.bits = totalBits
    }

    private mutating func evaluateTrialPlan(relief: Int) {
        let idx = relief - Self.reliefs.lowerBound
        let scale = Self.reliefScales[idx], logScale = Self.reliefLogs[idx]
        var bands = 0
        for channel in 0 ..< channels {
            let active = quantizers[channel].factors(relief: scale, logRelief: logScale, into: &factorScratch[channel])
            if active > bands { bands = active }
        }
        trialPlan.bands = bands
        var totalBits = headerBits(primarySound, bands: bands)
        for channel in 0 ..< channels {
            totalBits += quantizers[channel].choices(factorScratch[channel], bands: bands, into: &trialPlan.choices[channel])
        }
        trialPlan.bits = totalBits
    }

    private func maskKind(_ sound: Sound, bands: Int) -> Int {
        var hasMixed = false
        var hasUnmixed = false
        let groupCount = sound.layout.groups.count
        let bandsPerGroup = sound.layout.bands
        for group in 0 ..< groupCount {
            let base = group * bandsPerGroup
            for offset in 0 ..< bands {
                if sound.isMixed[base + offset] { hasMixed = true } else { hasUnmixed = true }
                if hasMixed && hasUnmixed { return 1 }
            }
        }
        return hasMixed ? 2 : 0
    }

    private func headerBits(_ sound: Sound, bands: Int) -> Int {
        let window = sound.layout.isShort ? 15 : 11
        guard channels == 2 else { return 3 + 4 + 8 + window + 3 + 3 }
        let maskBits = maskKind(sound, bands: bands) == 1 ? bands * sound.layout.groups.count : 0
        return 3 + 4 + 1 + window + 2 + maskBits + 2 * (8 + 3) + 3
    }

    private mutating func write() -> Data {
        bits.reset()
        bits.write(channels == 2 ? 1 : 0, 3)
        bits.write(0, 4)
        let groupCount = primarySound.layout.groups.count
        let bands = bestPlan.bands
        if channels == 2 {
            bits.write(1, 1)
            writeWindow(primarySound, bands: bands, to: &bits)
            let kind = maskKind(primarySound, bands: bands)
            bits.write(kind, 2)
            if kind == 1 {
                let bandsPerGroup = primarySound.layout.bands
                for group in 0 ..< groupCount {
                    let base = group * bandsPerGroup
                    for offset in 0 ..< bands {
                        bits.write(primarySound.isMixed[base + offset] ? 1 : 0, 1)
                    }
                }
            }
        }
        let factorCodes = AACBooks.shared.factorCodes
        for channel in 0 ..< channels {
            let choices = bestPlan.choices[channel]
            var last = 0
            for choice in choices where choice.book > 0 {
                last = choice.factor
                break
            }
            bits.write(last, 8)
            if channels == 1 { writeWindow(primarySound, bands: bands, to: &bits) }
            for group in 0 ..< groupCount {
                Self.writeSections(choices[group * bands ..< (group + 1) * bands], isShort: primarySound.layout.isShort, to: &bits)
            }
            for choice in choices where choice.book > 0 {
                bits.write(code: factorCodes[choice.factor - last + AACBooks.largestStep])
                last = choice.factor
            }
            bits.write(0, 3)
            quantizers[channel].write(choices, bands: bands, to: &bits)
        }
        bits.write(7, 3)
        bits.align()
        return Data(bits.bytes)
    }

    private func writeWindow(_ sound: Sound, bands: Int, to bits: inout AACBits) {
        bits.write(0, 1)
        bits.write(sound.layout.sequence.rawValue, 2)
        bits.write(sound.shape.rawValue, 1)
        bits.write(bands, sound.layout.isShort ? 4 : 6)
        guard sound.layout.isShort else { return bits.write(0, 1) }
        for (index, group) in sound.layout.groups.enumerated() {
            if index > 0 { bits.write(0, 1) }
            for _ in 1 ..< group { bits.write(1, 1) }
        }
    }

    private static func writeSections(_ choices: ArraySlice<AACBandChoice>, isShort: Bool, to bits: inout AACBits) {
        let (width, escape) = isShort ? (3, 7) : (5, 31)
        var start = choices.startIndex
        while start < choices.endIndex {
            let book = choices[start].book
            var end = start + 1
            while end < choices.endIndex && choices[end].book == book { end += 1 }
            bits.write(book, 4)
            let run = end - start
            for _ in 0 ..< run / escape { bits.write(escape, width) }
            bits.write(run % escape, width)
            start = end
        }
    }
}
