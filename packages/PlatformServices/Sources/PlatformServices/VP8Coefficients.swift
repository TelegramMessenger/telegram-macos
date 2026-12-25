struct VP8Coefficients {
    enum Kind: Int { case lumaDetails, lumaAverages, chroma, luma }

    typealias Context = SIMD16<UInt8>

    private static let bands = [0, 1, 2, 3, 6, 4, 5, 6, 6, 6, 6, 6, 6, 6, 6, 7, 0]
    private static let variableLevels = 67
    private static let highestLevel = 2047
    private static let fixedProbability: UInt16 = 1 << 14
    private static let extraBits: [[UInt8]] = [
        [173, 148, 140], [176, 155, 140, 135], [180, 157, 141, 134, 130], [254, 254, 243, 230, 196, 177, 153, 140, 133, 130, 129],
    ]

    private let entropy = WebPTables.entropyCosts
    private let sets: [Int] = (0 ..< 4).flatMap { kind in Self.bands.map { (band: Int) -> Int in (kind * 8 + band) * 3 } }
    private let fixedCosts = Self.fixedCosts
    private var probabilities = WebPTables.coefficients
    private var statistics = [UInt32](repeating: 0, count: WebPTables.coefficients.count)
    private var levelCosts = [UInt16](repeating: 0, count: 4 * 8 * 3 * (Self.variableLevels + 1))
    private var tokens = [UInt16]()
    private var hasNewProbabilities = false

    init() { updateLevelCosts() }

    private static func cost(_ bit: Bool, _ probability: UInt8) -> Int {
        Int(WebPTables.entropyCosts[Int(bit ? 255 - probability : probability)])
    }

    private static let fixedCosts: [UInt16] = (0 ... highestLevel).map { level in
        let sign = level > 0 ? cost(false, 128) : 0
        switch level {
        case 0 ... 4: return UInt16(sign)
        case 5, 6: return UInt16(sign + cost(level == 6, 159))
        case 7, 8: return UInt16(sign + cost(false, 165) + cost(level == 8, 145))
        case 9, 10: return 640
        default:
            let (table, rest) = extraBits(of: level)
            return UInt16(table.indices.reduce(sign) { $0 + cost(rest >> (table.count - 1 - $1) & 1 == 1, table[$1]) })
        }
    }

    private static func extraBits(of level: Int) -> (table: [UInt8], rest: Int) {
        let category = level < 19 ? 0 : level < 35 ? 1 : level < 67 ? 2 : 3
        return (extraBits[category], level - 3 - 8 << category)
    }

    private static let levelBranches: [[(index: Int, bit: Bool)]] = (1 ... variableLevels).map { level in
        guard level > 1 else { return [(2, false)] }
        guard level > 4 else { return [(2, true), (3, false), (4, level != 2)] + (level == 2 ? [] : [(5, level == 4)]) }
        guard level > 10 else { return [(2, true), (3, true), (6, false), (7, level > 6)] }
        return [(2, true), (3, true), (6, true), (8, level >= 35)] + (level >= 35 ? [(10, level >= 67)] : [(9, level >= 19)])
    }

    private mutating func updateLevelCosts() {
        let entropy = entropy, probabilities = probabilities, branches = Self.levelBranches
        @inline(__always) func cost(_ bit: Bool, _ probability: UInt8) -> Int {
            Int(entropy[Int(bit ? 255 - probability : probability)])
        }
        var costs = [UInt16]()
        costs.reserveCapacity(levelCosts.count)
        for set in 0 ..< 4 * 8 * 3 {
            let start = set * 11, more = set % 3 > 0 ? cost(true, probabilities[start]) : 0
            costs.append(UInt16(cost(false, probabilities[start + 1]) + more))
            let base = cost(true, probabilities[start + 1]) + more
            for path in branches {
                var total = base
                for (index, bit) in path { total += cost(bit, probabilities[start + index]) }
                costs.append(UInt16(total))
            }
        }
        levelCosts = costs
    }

    @inline(__always) private func set(_ kind: Kind, _ position: Int, _ context: Int) -> Int {
        sets[kind.rawValue * 17 + position] + context
    }

    @inline(__always) private func cost(_ bit: Bool, _ probability: UInt8) -> Int {
        Int(entropy[Int(bit ? 255 - probability : probability)])
    }

    @inline(__always) func cost(of levels: VP8Levels, _ kind: Kind, from start: Int = 0, context: Int) -> Int {
        var set = set(kind, start, context)
        let first = probabilities[set * 11]
        guard levels.hasValues else { return cost(false, first) }
        let values = levels.values, last = levels.last
        var cost = context == 0 ? self.cost(true, first) : 0, position = start
        while true {
            let level = Int(values[position].magnitude)
            cost += Int(fixedCosts[level]) + Int(levelCosts[set * (Self.variableLevels + 1) + min(level, Self.variableLevels)])
            guard position < last else {
                return position < 15 ? cost + self.cost(false, probabilities[self.set(kind, position + 1, level == 1 ? 1 : 2) * 11]) : cost
            }
            position += 1
            set = self.set(kind, position, min(level, 2))
        }
    }

    mutating func resetStatistics() {
        statistics = [UInt32](repeating: 0, count: statistics.count)
        tokens.removeAll(keepingCapacity: true)
    }

    @discardableResult
    @inline(__always) private mutating func add(_ bit: Bool, _ index: Int, counting counted: Int? = nil) -> Bool {
        tokens.append((bit ? 1 << 15 : 0) | UInt16(index))
        var statistic = statistics[counted ?? index]
        if statistic >= 0xFFFE_0000 { statistic = ((statistic + 1) >> 1) & 0x7FFF_7FFF }
        statistics[counted ?? index] = statistic + (bit ? 0x1_0001 : 0x1_0000)
        return bit
    }

    @inline(__always) private mutating func add(_ bit: Bool, fixed probability: UInt8) {
        tokens.append((bit ? 1 << 15 : 0) | Self.fixedProbability | UInt16(probability))
    }

    mutating func record(_ levels: VP8Levels, _ kind: Kind, from start: Int = 0, context: Int) -> Bool {
        var base = set(kind, start, context) * 11, position = start
        let last = levels.last
        guard add(last >= 0, base) else { return false }
        while position < 16 {
            let value = levels.values[position], level = Int(value.magnitude)
            position += 1
            guard add(level != 0, base + 1) else {
                base = set(kind, position, 0) * 11
                continue
            }
            if add(level > 1, base + 2) {
                recordLarge(level, base)
                base = set(kind, position, 2) * 11
            } else {
                base = set(kind, position, 1) * 11
            }
            add(value < 0, fixed: 128)
            guard position < 16, add(position <= last, base) else { return true }
        }
        return true
    }

    private mutating func recordLarge(_ level: Int, _ base: Int) {
        guard add(level > 4, base + 3) else {
            if add(level != 2, base + 4) { add(level == 4, base + 5) }
            return
        }
        guard add(level > 10, base + 6) else {
            if add(level > 6, base + 7) {
                add(level >= 9, fixed: 165)
                add(level & 1 == 0, fixed: 145)
            } else {
                add(level == 6, fixed: 159)
            }
            return
        }
        if add(level >= 35, base + 8) {
            add(level >= 67, base + 10, counting: base + 9)
        } else {
            add(level >= 19, base + 9)
        }
        let (table, rest) = Self.extraBits(of: level)
        for (index, probability) in table.enumerated() { add(rest >> (table.count - 1 - index) & 1 == 1, fixed: probability) }
    }

    mutating func adaptLevelCosts() {
        if hasNewProbabilities { updateLevelCosts() }
        hasNewProbabilities = false
    }

    mutating func adaptProbabilities() {
        hasNewProbabilities = false
        for index in statistics.indices {
            let ones = Int(statistics[index] & 0xFFFF), total = Int(statistics[index] >> 16)
            let update = WebPTables.coefficientUpdates[index], old = WebPTables.coefficients[index]
            let new = ones == 0 ? 255 : UInt8(255 - ones * 255 / total)
            let oldCost = ones * cost(true, old) + (total - ones) * cost(false, old) + cost(false, update)
            let newCost = ones * cost(true, new) + (total - ones) * cost(false, new) + cost(true, update) + 8 * 256
            probabilities[index] = oldCost > newCost ? new : old
            if probabilities[index] != old { hasNewProbabilities = true }
        }
    }

    func writeProbabilities(to writer: inout VP8BitWriter) {
        for (index, probability) in probabilities.enumerated() {
            let isNew = probability != WebPTables.coefficients[index]
            if writer.put(isNew, WebPTables.coefficientUpdates[index]) { writer.put(Int(probability), bits: 8) }
        }
    }

    func encodedTokens() -> [UInt8] {
        var writer = VP8BitWriter()
        for token in tokens {
            let probability = token & Self.fixedProbability == 0 ? probabilities[Int(token & 0x3FFF)] : UInt8(token & 0xFF)
            writer.put(token >> 15 == 1, probability)
        }
        return writer.finish()
    }
}
