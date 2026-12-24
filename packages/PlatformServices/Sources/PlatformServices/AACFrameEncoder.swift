import Foundation

struct AACFrameEncoder {
    private static let bitsPerChannel = 6144
    private static let fewestBitsPerChannel = 128
    private static let alignment = 7
    private static let reliefs = -400 ... 799
    private static let silence = 800
    private static let reliefStride = 16

    private struct Sound {
        let layout: AACLayout
        let shape: AACWindowShape
        var lines: [[SIMD4<Float>]]
        var energies: [[Float]]
        var thresholds: [[Float]]
        var isMixed: [Bool]

        func demand(_ band: Int, _ channel: Int) -> Float { demand(band, energies[channel][band], thresholds[channel][band]) }

        func demand(_ band: Int, _ energy: Float, _ threshold: Float) -> Float { Float(layout.range(band).count) * log2(1 + energy / threshold) }
    }

    private struct Plan {
        var bands = 0
        var choices: [[AACBandChoice]] = []
        var bits = 0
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
    }

    mutating func encode(_ samples: [[Float]], sequence: AACWindowSequence) -> Data {
        var sound = analyzed(samples, sequence: sequence, shape: .kaiser)
        if sequence == .long || sequence == .stop {
            let smooth = analyzed(samples, sequence: sequence, shape: .sine)
            if Self.demand(smooth) < Self.demand(sound) { sound = smooth }
        }
        shape = sound.shape
        if channels == 2 { mix(&sound) }
        var quantizers = zip(sound.lines, sound.energies).map { AACQuantizer(lines: $0, energies: $1, layout: sound.layout) }
        let plan = plan(sound, &quantizers)
        let frame = write(sound, plan, quantizers)
        reservoir = min(capacity, reservoir + budget - Double(8 * frame.count))
        return frame
    }

    private static func demand(_ sound: Sound) -> Float {
        sound.energies.indices.reduce(0) { total, channel in sound.isMixed.indices.reduce(total) { $0 + sound.demand($1, channel) } }
    }

    private mutating func analyzed(_ samples: [[Float]], sequence: AACWindowSequence, shape next: AACWindowShape) -> Sound {
        let spectra = samples.map { transform.spectrum(of: $0, sequence: sequence, shapes: (shape, next)) }
        let masking = sequence == .short ? shortMasking : longMasking
        let layout = AACLayout(sequence: sequence, groups: sequence == .short ? Self.groups(spectra) : [1], widths: masking.widths, bands: masking.bands)
        let lines = spectra.map(layout.arranged), energies = lines.map(layout.energies)
        let thresholds = energies.map { energies in
            layout.groups.indices.flatMap { masking.thresholds(energies[layout.bands(of: $0)], windows: layout.groups[$0]) }
        }
        return Sound(layout: layout, shape: next, lines: lines, energies: energies, thresholds: thresholds, isMixed: [Bool](repeating: false, count: energies[0].count))
    }

    private static func groups(_ spectra: [[Float]]) -> [Int] {
        let size = AACTransform.shortFrame
        let levels = (0 ..< AACTransform.shortWindows).map { window in
            spectra.reduce(into: Float(1)) { level, lines in for line in lines[window * size ..< (window + 1) * size] { level += line * line } }
        }
        var groups = [1]
        for window in 1 ..< levels.count {
            let ratio = levels[window] / levels[window - groups[groups.count - 1]]
            if ratio > 50 || ratio < 0.02 { groups.append(1) } else { groups[groups.count - 1] += 1 }
        }
        return groups
    }

    private func mix(_ sound: inout Sound) {
        let middle = zip(sound.lines[0], sound.lines[1]).map { ($0 + $1) * 0.5 }, side = zip(sound.lines[0], sound.lines[1]).map { ($0 - $1) * 0.5 }
        let energies = [sound.layout.energies(middle), sound.layout.energies(side)]
        for band in sound.isMixed.indices {
            let threshold = min(sound.thresholds[0][band], sound.thresholds[1][band]) / 2
            let mixed = sound.demand(band, energies[0][band], threshold) + sound.demand(band, energies[1][band], threshold)
            guard mixed < sound.demand(band, 0) + sound.demand(band, 1) else { continue }
            sound.isMixed[band] = true
            for (channel, lines) in [middle, side].enumerated() {
                sound.thresholds[channel][band] = threshold
                sound.energies[channel][band] = energies[channel][band]
                sound.lines[channel].replaceSubrange(sound.layout.range(band), with: lines[sound.layout.range(band)])
            }
        }
    }

    private mutating func plan(_ sound: Sound, _ quantizers: inout [AACQuantizer]) -> Plan {
        var plan = plan(sound, &quantizers, relief: relief)
        let most = min(capacity + budget, budget + reservoir) - Double(Self.alignment)
        let wanted = budget + 0.4 * (Double(plan.bits) - budget) + 0.05 * (reservoir - capacity / 2)
        let target = Int(min(most, max(budget + reservoir - capacity, wanted)))
        var (low, high) = plan.bits > target ? (relief, Self.silence) : (Self.reliefs.lowerBound - 1, relief)
        var stride = Self.reliefStride
        while high - low > 1 {
            let next = low < Self.reliefs.lowerBound ? max(Self.reliefs.lowerBound, high - stride)
                : high == Self.silence ? min(Self.reliefs.upperBound, low + stride) : (low + high) / 2
            let trial = self.plan(sound, &quantizers, relief: next)
            if trial.bits > target { low = next } else { (high, plan) = (next, trial) }
            stride *= 2
        }
        relief = min(Self.reliefs.upperBound, relief + max(-10, (high - relief) / 5))
        return high == Self.silence ? self.plan(sound, &quantizers, relief: high) : plan
    }

    private func plan(_ sound: Sound, _ quantizers: inout [AACQuantizer], relief: Int) -> Plan {
        let scale = relief == Self.silence ? Float.infinity : Float(pow(10, Double(relief) / 40))
        let factors = quantizers.indices.map { quantizers[$0].factors(allowed: sound.thresholds[$0], relief: scale) }
        let bands = factors.joined().enumerated().reduce(0) { $1.element == nil ? $0 : max($0, $1.offset % sound.layout.bands + 1) }
        var plan = Plan(bands: bands, bits: headerBits(sound, bands: bands))
        for index in quantizers.indices {
            let coded = quantizers[index].choices(factors[index], bands: bands)
            plan.choices.append(coded.choices)
            plan.bits += coded.bits
        }
        return plan
    }

    private func mask(_ sound: Sound, bands: Int) -> [Bool] {
        sound.layout.groups.indices.flatMap { sound.isMixed[sound.layout.bands(of: $0).prefix(bands)] }
    }

    private func headerBits(_ sound: Sound, bands: Int) -> Int {
        let window = sound.layout.isShort ? 15 : 11
        guard channels == 2 else { return 3 + 4 + 8 + window + 3 + 3 }
        return 3 + 4 + 1 + window + 2 + (Self.isPartial(mask(sound, bands: bands)) ? bands * sound.layout.groups.count : 0) + 2 * (8 + 3) + 3
    }

    private static func isPartial(_ mask: [Bool]) -> Bool { mask.contains(true) && mask.contains(false) }

    private func write(_ sound: Sound, _ plan: Plan, _ quantizers: [AACQuantizer]) -> Data {
        var bits = AACBits()
        bits.write(channels == 2 ? 1 : 0, 3)
        bits.write(0, 4)
        if channels == 2 {
            bits.write(1, 1)
            writeWindow(sound, plan, to: &bits)
            let mask = mask(sound, bands: plan.bands)
            bits.write(!mask.contains(true) ? 0 : Self.isPartial(mask) ? 1 : 2, 2)
            if Self.isPartial(mask) { for isMixed in mask { bits.write(isMixed ? 1 : 0, 1) } }
        }
        for (choices, quantizer) in zip(plan.choices, quantizers) {
            var last = choices.first { $0.book > 0 }?.factor ?? 0
            bits.write(last, 8)
            if channels == 1 { writeWindow(sound, plan, to: &bits) }
            for group in sound.layout.groups.indices { Self.writeSections(choices[group * plan.bands ..< (group + 1) * plan.bands], isShort: sound.layout.isShort, to: &bits) }
            for choice in choices where choice.book > 0 {
                bits.write(code: AACCodebook.factors.codes[choice.factor - last + AACBooks.largestStep])
                last = choice.factor
            }
            bits.write(0, 3)
            quantizer.write(choices, bands: plan.bands, to: &bits)
        }
        bits.write(7, 3)
        bits.align()
        return Data(bits.bytes)
    }

    private func writeWindow(_ sound: Sound, _ plan: Plan, to bits: inout AACBits) {
        bits.write(0, 1)
        bits.write(sound.layout.sequence.rawValue, 2)
        bits.write(sound.shape.rawValue, 1)
        bits.write(plan.bands, sound.layout.isShort ? 4 : 6)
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
            let book = choices[start].book, end = choices[start...].firstIndex { $0.book != book } ?? choices.endIndex
            bits.write(book, 4)
            for _ in 0 ..< (end - start) / escape { bits.write(escape, width) }
            bits.write((end - start) % escape, width)
            start = end
        }
    }
}
