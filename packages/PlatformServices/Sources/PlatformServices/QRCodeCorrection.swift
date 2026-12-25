@_spi(QRCode) public enum QRCodeCorrection {
    private static let powers: [UInt8] = {
        var value = 1
        return (0 ..< 510).map { _ in
            defer { value = value << 1 ^ (value >> 7) * 0x11D }
            return UInt8(value)
        }
    }()

    private static let logarithms: [Int] = {
        var result = [Int](repeating: 0, count: 256)
        for (exponent, value) in powers.prefix(255).enumerated() { result[Int(value)] = exponent }
        return result
    }()

    static func corrected(_ block: [UInt8], checkLength: Int, maximumErrors: Int) -> [UInt8]? {
        let syndromes = self.syndromes(of: block, count: checkLength)
        guard syndromes.contains(where: { $0 != 0 }) else { return block }
        let locator = self.locator(of: syndromes)
        guard locator.count - 1 <= maximumErrors else { return nil }
        let evaluator = (0 ..< locator.count - 1).map { place in (0 ... place).reduce(0) { $0 ^ product(syndromes[place - $1], locator[$1]) } }
        let slope = locator.indices.map { $0 & 1 == 1 ? locator[$0] : 0 }
        var result = block, errors = 0
        for index in block.indices {
            let exponent = block.count - 1 - index, inverse = (255 - exponent) % 255
            guard value(of: locator, at: inverse) == 0 else { continue }
            let numerator = value(of: evaluator, at: inverse), denominator = value(of: slope, at: inverse)
            guard numerator != 0, denominator != 0 else { return nil }
            result[index] ^= powers[logarithms[Int(numerator)] + 255 - logarithms[Int(denominator)]]
            errors += 1
        }
        guard errors == locator.count - 1, !self.syndromes(of: result, count: checkLength).contains(where: { $0 != 0 }) else { return nil }
        return result
    }

    private static func locator(of syndromes: [UInt8]) -> [UInt8] {
        var locator: [UInt8] = [1], previous: [UInt8] = [1], length = 0, last: UInt8 = 1
        for step in syndromes.indices {
            previous.insert(0, at: 0)
            let difference = locator.indices.prefix(step + 1).reduce(0) { $0 ^ product(locator[$1], syndromes[step - $1]) }
            guard difference != 0 else { continue }
            let factor = powers[logarithms[Int(difference)] + 255 - logarithms[Int(last)]], old = locator
            locator += [UInt8](repeating: 0, count: max(0, previous.count - locator.count))
            for (index, value) in previous.enumerated() { locator[index] ^= product(factor, value) }
            if length * 2 <= step { (length, previous, last) = (step + 1 - length, old, difference) }
        }
        return Array(locator.prefix(1 + (locator.lastIndex { $0 != 0 } ?? 0)))
    }

    private static func syndromes(of block: [UInt8], count: Int) -> [UInt8] {
        (0 ..< count).map { exponent in block.reduce(0) { ($0 == 0 ? 0 : powers[logarithms[Int($0)] + exponent]) ^ $1 } }
    }

    private static func value(of polynomial: [UInt8], at exponent: Int) -> UInt8 {
        polynomial.reversed().reduce(0) { ($0 == 0 ? 0 : powers[logarithms[Int($0)] + exponent]) ^ $1 }
    }

    private static func product(_ a: UInt8, _ b: UInt8) -> UInt8 { a == 0 || b == 0 ? 0 : powers[logarithms[Int(a)] + logarithms[Int(b)]] }

    public static func divisor(_ degree: Int) -> [UInt8] {
        var result = [UInt8](repeating: 0, count: degree)
        result[degree - 1] = 1
        var root: UInt8 = 1
        for _ in 0 ..< degree {
            for index in 0 ..< degree {
                result[index] = product(result[index], root) ^ (index + 1 < degree ? result[index + 1] : 0)
            }
            root = product(root, 2)
        }
        return result
    }

    public static func remainder(_ data: [UInt8], _ divisor: [UInt8]) -> [UInt8] {
        let degree = divisor.count, powers = powers, logarithms = logarithms
        let exponents = divisor.map { logarithms[Int($0)] }
        var result = data + [UInt8](repeating: 0, count: degree)
        for start in 0 ..< data.count where result[start] != 0 {
            let exponent = logarithms[Int(result[start])]
            for index in 0 ..< degree { result[start + 1 + index] ^= powers[exponent + exponents[index]] }
        }
        return Array(result[data.count...])
    }
}
