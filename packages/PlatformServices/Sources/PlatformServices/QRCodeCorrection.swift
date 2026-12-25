enum QRCodeCorrection {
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

    private static let expMulLimit = 32
    private static let expMul: [UInt8] = {
        var table = [UInt8](repeating: 0, count: expMulLimit * 256)
        let p = powers, log = logarithms
        for e in 0..<expMulLimit {
            let base = e << 8
            for v in 1..<256 {
                table[base | v] = p[log[v] &+ e]
            }
        }
        return table
    }()

    static func corrected(_ block: [UInt8], checkLength: Int, maximumErrors: Int) -> [UInt8]? {
        let p = powers, log = logarithms, mul = expMul
        let blockCount = block.count
        var syndromes: [UInt8] = []
        var hasError = false
        for exponent in 0..<checkLength {
            var acc: UInt8 = 0
            var i = 0
            if exponent == 0 {
                while i < blockCount { acc ^= block[i]; i &+= 1 }
            } else if exponent < expMulLimit {
                let row = exponent << 8
                while i < blockCount { acc = mul[row | Int(acc)] ^ block[i]; i &+= 1 }
            } else {
                while i < blockCount { acc = (acc == 0 ? 0 : p[log[Int(acc)] &+ exponent]) ^ block[i]; i &+= 1 }
            }
            if acc != 0 {
                if !hasError {
                    hasError = true
                    syndromes = [UInt8](repeating: 0, count: checkLength)
                }
                syndromes[exponent] = acc
            }
        }
        guard hasError else { return block }
        let locator = Self.locator(of: syndromes, powers: p, logarithms: log)
        let degree = locator.count &- 1
        guard degree <= maximumErrors else { return nil }
        var evaluator = [UInt8](repeating: 0, count: degree)
        for place in 0..<degree {
            var sum: UInt8 = 0
            var j = 0
            while j <= place {
                let a = syndromes[place &- j], b = locator[j]
                if a != 0 && b != 0 { sum ^= p[log[Int(a)] &+ log[Int(b)]] }
                j &+= 1
            }
            evaluator[place] = sum
        }
        var result = block, errors = 0
        var inverse = (255 &- ((blockCount &- 1) % 255)) % 255
        if degree < expMulLimit {
            var terms = [UInt8](repeating: 0, count: degree &+ 1)
            terms[0] = locator[0]
            var j = 1
            while j <= degree {
                let c = locator[j]
                if c != 0 { terms[j] = p[log[Int(c)] &+ (j * inverse) % 255] }
                j &+= 1
            }
            var index = 0
            while index < blockCount {
                var even: UInt8 = terms[0], odd: UInt8 = 0
                var k = 1
                while k <= degree {
                    let tOdd = terms[k]
                    odd ^= tOdd
                    terms[k] = mul[(k << 8) | Int(tOdd)]
                    let k2 = k &+ 1
                    if k2 <= degree {
                        let tEven = terms[k2]
                        even ^= tEven
                        terms[k2] = mul[(k2 << 8) | Int(tEven)]
                    }
                    k &+= 2
                }
                if (even ^ odd) == 0 {
                    var num: UInt8 = 0
                    var ek = degree &- 1
                    while ek >= 0 {
                        num = (num == 0 ? 0 : p[log[Int(num)] &+ inverse]) ^ evaluator[ek]
                        ek &-= 1
                    }
                    guard num != 0, odd != 0 else { return nil }
                    result[index] ^= p[log[Int(num)] &+ 255 &- log[Int(odd)]]
                    errors &+= 1
                }
                inverse &+= 1
                if inverse == 255 { inverse = 0 }
                index &+= 1
            }
        } else {
            let oddStart = (degree & 1) == 1 ? degree : degree &- 1
            var index = 0
            while index < blockCount {
                var locVal: UInt8 = 0
                var j = degree
                while j >= 0 {
                    locVal = (locVal == 0 ? 0 : p[log[Int(locVal)] &+ inverse]) ^ locator[j]
                    j &-= 1
                }
                if locVal == 0 {
                    var num: UInt8 = 0
                    var k = degree &- 1
                    while k >= 0 {
                        num = (num == 0 ? 0 : p[log[Int(num)] &+ inverse]) ^ evaluator[k]
                        k &-= 1
                    }
                    var den: UInt8 = 0
                    let inv2 = inverse &+ inverse >= 255 ? inverse &+ inverse &- 255 : inverse &+ inverse
                    k = oddStart
                    while k >= 1 {
                        den = (den == 0 ? 0 : p[log[Int(den)] &+ inv2]) ^ locator[k]
                        k &-= 2
                    }
                    if den != 0 { den = p[log[Int(den)] &+ inverse] }
                    guard num != 0, den != 0 else { return nil }
                    result[index] ^= p[log[Int(num)] &+ 255 &- log[Int(den)]]
                    errors &+= 1
                }
                inverse &+= 1
                if inverse == 255 { inverse = 0 }
                index &+= 1
            }
        }
        guard errors == degree else { return nil }
        for exponent in 0..<checkLength {
            var acc: UInt8 = 0
            var i = 0
            if exponent == 0 {
                while i < blockCount { acc ^= result[i]; i &+= 1 }
            } else if exponent < expMulLimit {
                let row = exponent << 8
                while i < blockCount { acc = mul[row | Int(acc)] ^ result[i]; i &+= 1 }
            } else {
                while i < blockCount { acc = (acc == 0 ? 0 : p[log[Int(acc)] &+ exponent]) ^ result[i]; i &+= 1 }
            }
            if acc != 0 { return nil }
        }
        return result
    }

    private static func locator(of syndromes: [UInt8], powers p: [UInt8], logarithms log: [Int]) -> [UInt8] {
        let count = syndromes.count
        let cap = count &+ 2
        var loc = [UInt8](repeating: 0, count: cap), prev = [UInt8](repeating: 0, count: cap), old = [UInt8](repeating: 0, count: cap)
        loc[0] = 1; prev[0] = 1
        var locLen = 1, prevLen = 1, length = 0, last: UInt8 = 1
        for step in 0..<count {
            var k = prevLen
            while k > 0 { prev[k] = prev[k &- 1]; k &-= 1 }
            prev[0] = 0
            prevLen &+= 1
            var difference: UInt8 = 0
            let limit = locLen < step &+ 1 ? locLen : step &+ 1
            var j = 0
            while j < limit {
                let a = loc[j], b = syndromes[step &- j]
                if a != 0 && b != 0 { difference ^= p[log[Int(a)] &+ log[Int(b)]] }
                j &+= 1
            }
            guard difference != 0 else { continue }
            let factor = p[log[Int(difference)] &+ 255 &- log[Int(last)]]
            let factorLog = log[Int(factor)]
            let oldLen = locLen
            let updateLength = length * 2 <= step
            if updateLength {
                var i = 0
                while i < oldLen { old[i] = loc[i]; i &+= 1 }
            }
            if prevLen > locLen {
                var i = locLen
                while i < prevLen { loc[i] = 0; i &+= 1 }
                locLen = prevLen
            }
            var i = 0
            while i < prevLen {
                let v = prev[i]
                if v != 0 { loc[i] ^= p[factorLog &+ log[Int(v)]] }
                i &+= 1
            }
            if updateLength {
                length = step &+ 1 &- length
                var t = 0
                while t < oldLen { prev[t] = old[t]; t &+= 1 }
                prevLen = oldLen
                last = difference
            }
        }
        while locLen > 1 && loc[locLen &- 1] == 0 { locLen &-= 1 }
        return Array(loc.prefix(locLen))
    }
}
