import Foundation

public enum DictationTone: String, CaseIterable, Equatable {
    case start
    case stop
    case done
    case cancel
    case error

    public var loudnessTarget: Double {
        switch self {
        case .start: return -25.5
        case .stop, .done: return -27
        case .cancel, .error: return -26.5
        }
    }
}

struct ToneBiquad {
    var b0: Double
    var b1: Double
    var b2: Double
    var a1: Double
    var a2: Double

    static let kWeightingShelf = ToneBiquad(b0: 1.53512485958697, b1: -2.69169618940638, b2: 1.19839281085285, a1: -1.69065929318241, a2: 0.73248077421585)
    static let kWeightingHighPass = ToneBiquad(b0: 1.0, b1: -2.0, b2: 1.0, a1: -1.99004745483398, a2: 0.99007225036621)

    static func filter(_ x: [Double], _ sections: [ToneBiquad]) -> [Double] {
        var y = x
        for s in sections {
            var z1 = 0.0
            var z2 = 0.0
            for n in 0..<y.count {
                let input = y[n]
                let out = s.b0 * input + z1
                z1 = s.b1 * input - s.a1 * out + z2
                z2 = s.b2 * input - s.a2 * out
                y[n] = out
            }
        }
        return y
    }

    static func magnitude(_ sections: [ToneBiquad], frequency: Double, sampleRate: Double) -> Double {
        let w = 2 * Double.pi * frequency / sampleRate
        var gain = 1.0
        for s in sections {
            let numerator = ToneComplex(re: s.b0 + s.b1 * cos(w) + s.b2 * cos(2 * w), im: -s.b1 * sin(w) - s.b2 * sin(2 * w))
            let denominator = ToneComplex(re: 1 + s.a1 * cos(w) + s.a2 * cos(2 * w), im: -s.a1 * sin(w) - s.a2 * sin(2 * w))
            gain *= numerator.magnitude / denominator.magnitude
        }
        return gain
    }

    static func butterworthBandPass(_ low: Double, _ high: Double, sampleRate: Double) -> [ToneBiquad] {
        let fs = 2.0
        let warped = [low, high].map { 2 * fs * tan(Double.pi * ($0 / (sampleRate / 2)) / fs) }
        let wo = (warped[0] * warped[1]).squareRoot()
        let bw = warped[1] - warped[0]
        let half = 0.5.squareRoot()
        let lowPass = ToneComplex(re: -half, im: -half) * ToneComplex(re: bw / 2, im: 0)
        let root = (lowPass * lowPass - ToneComplex(re: wo * wo, im: 0)).squareRoot
        let fs2 = ToneComplex(re: 2 * fs, im: 0)
        var gain = bw * bw * 16
        var sections: [ToneBiquad] = []
        for pole in [lowPass + root, lowPass - root] {
            let digital = (fs2 + pole) / (fs2 - pole)
            let distance = (fs2 - pole).magnitude
            gain /= distance * distance
            sections.append(ToneBiquad(b0: 1, b1: 0, b2: -1, a1: -2 * digital.re, a2: digital.re * digital.re + digital.im * digital.im))
        }
        sections[0].b0 *= gain
        sections[0].b2 *= gain
        return sections
    }
}

struct ToneComplex {
    var re: Double
    var im: Double

    static func + (a: ToneComplex, b: ToneComplex) -> ToneComplex {
        ToneComplex(re: a.re + b.re, im: a.im + b.im)
    }

    static func - (a: ToneComplex, b: ToneComplex) -> ToneComplex {
        ToneComplex(re: a.re - b.re, im: a.im - b.im)
    }

    static func * (a: ToneComplex, b: ToneComplex) -> ToneComplex {
        ToneComplex(re: a.re * b.re - a.im * b.im, im: a.re * b.im + a.im * b.re)
    }

    static func / (a: ToneComplex, b: ToneComplex) -> ToneComplex {
        let d = b.re * b.re + b.im * b.im
        return ToneComplex(re: (a.re * b.re + a.im * b.im) / d, im: (a.im * b.re - a.re * b.im) / d)
    }

    var magnitude: Double {
        (re * re + im * im).squareRoot()
    }

    var squareRoot: ToneComplex {
        let r = magnitude
        let real = ((r + re) / 2).squareRoot()
        let imaginary = ((r - re) / 2).squareRoot()
        return ToneComplex(re: real, im: im < 0 ? -imaginary : imaginary)
    }
}

struct ToneNoise {
    var state: UInt64

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }

    mutating func uniform() -> Double {
        Double(next() >> 11) * 0x1.0p-53
    }

    mutating func normal() -> Double {
        let u1 = 1 - uniform()
        let u2 = uniform()
        return (-2 * log(u1)).squareRoot() * cos(2 * Double.pi * u2)
    }
}

public struct DictationTones {
    public static let sampleRate = 48000
    public static let ceiling = pow(10, -1.5 / 20)
    static let tickBand = ToneBiquad.butterworthBandPass(5000, 14000, sampleRate: Double(sampleRate))

    public let samples: [DictationTone: [Double]]

    public init() {
        var noise = ToneNoise(state: 6)
        var made: [DictationTone: [Double]] = [:]
        for (tone, raw) in Self.signature(&noise) {
            made[tone] = Self.finish(raw, target: tone.loudnessTarget)
        }
        samples = made
    }

    public func duration(_ tone: DictationTone) -> Double {
        Double(samples[tone]?.count ?? 0) / Double(Self.sampleRate)
    }

    public func pcm(_ tone: DictationTone, volume: Double = 1) -> [Int16] {
        let gain = min(max(volume, 0), 1)
        return (samples[tone] ?? []).map { value in
            Int16((min(max(value * gain, -1), 1) * 32767).rounded(.toNearestOrEven))
        }
    }

    public func wav(_ tone: DictationTone, volume: Double = 1) -> Data {
        Self.wav(pcm(tone, volume: volume), sampleRate: Self.sampleRate)
    }

    static func hz(_ semitonesFromA4: Double) -> Double {
        440 * pow(2, semitonesFromA4 / 12)
    }

    static func axis(_ duration: Double) -> Int {
        Int(duration * Double(sampleRate))
    }

    static func attack(_ count: Int, _ milliseconds: Double) -> [Double] {
        var a = [Double](repeating: 1, count: count)
        let k = min(count, max(1, Int(milliseconds / 1000 * Double(sampleRate))))
        for i in 0..<k {
            a[i] = 0.5 - 0.5 * cos(Double.pi * Double(i) / Double(k))
        }
        return a
    }

    static func tine(_ noise: inout ToneNoise, _ freq: Double, _ duration: Double, _ tau: Double, amp: Double = 1, index: Double = 2.2, indexTau: Double = 0.014, ratio: Double = 4, tick: Double = 0.25) -> [Double] {
        let count = axis(duration)
        let sr = Double(sampleRate)
        var x = (0..<count).map { i -> Double in
            let t = Double(i) / sr
            let mod = index * exp(-t / indexTau) * sin(2 * Double.pi * freq * ratio * t)
            return sin(2 * Double.pi * freq * t + mod) * exp(-t / tau)
        }
        if tick != 0 {
            let white = (0..<count).map { _ in noise.normal() }
            let band = ToneBiquad.filter(white, tickBand)
            let n = band.enumerated().map { $0.element * exp(-(Double($0.offset) / sr) / 0.0007) }
            let peak = n.map(abs).max() ?? 0
            for i in 0..<count {
                x[i] += tick * n[i] / (peak + 1e-12)
            }
        }
        let a = attack(count, 1.5)
        return (0..<count).map { amp * x[$0] * a[$0] }
    }

    static func mix(_ events: [(Double, [Double])], _ duration: Double) -> [Double] {
        var out = [Double](repeating: 0, count: axis(duration))
        for (at, signal) in events {
            var sig = signal
            let f = min(sig.count / 3, Int(0.008 * Double(sampleRate)))
            for i in 0..<f {
                sig[sig.count - f + i] *= 0.5 + 0.5 * cos(Double.pi * Double(i) / Double(f))
            }
            let start = Int(at * Double(sampleRate))
            let n = min(sig.count, out.count - start)
            for i in 0..<max(n, 0) {
                out[start + i] += sig[i]
            }
        }
        return out
    }

    static func signature(_ noise: inout ToneNoise) -> [(DictationTone, [Double])] {
        let d4 = hz(-7)
        let bb4 = hz(1)
        let d5 = hz(5)
        let a5 = hz(12)
        let b5 = hz(14)
        let d6 = hz(17)
        var sounds: [(DictationTone, [Double])] = []
        let startFirst = tine(&noise, d5, 0.05, 0.02, amp: 0.75)
        let startSecond = tine(&noise, b5, 0.076, 0.026)
        sounds.append((.start, mix([(0, startFirst), (0.04, startSecond)], 0.116)))
        let stopFirst = tine(&noise, b5, 0.07, 0.026, amp: 0.8)
        let stopSecond = tine(&noise, a5, 0.17, 0.05)
        sounds.append((.stop, mix([(0, stopFirst), (0.06, stopSecond)], 0.23)))
        let doneFirst = tine(&noise, d6, 0.32, 0.08)
        let doneSecond = tine(&noise, a5, 0.32, 0.075, amp: 0.45, tick: 0)
        sounds.append((.done, mix([(0, doneFirst), (0.006, doneSecond)], 0.33)))
        let cancelFirst = tine(&noise, b5, 0.07, 0.025, amp: 0.8, index: 1.4)
        let cancelSecond = tine(&noise, d5, 0.17, 0.045, index: 1.2)
        sounds.append((.cancel, mix([(0, cancelFirst), (0.055, cancelSecond)], 0.225)))
        let errorFirst = tine(&noise, d4, 0.09, 0.03, amp: 0.8, index: 1, tick: 0.15)
        let errorSecond = tine(&noise, d4, 0.19, 0.05, index: 1, tick: 0.15)
        let errorThird = tine(&noise, bb4, 0.19, 0.05, amp: 0.7, index: 1, tick: 0)
        sounds.append((.error, mix([(0, errorFirst), (0.09, errorSecond), (0.09, errorThird)], 0.28)))
        return sounds
    }

    public static func maxMomentaryLoudness(_ x: [Double]) -> Double {
        let window = Int(0.4 * Double(sampleRate))
        let pad = [Double](repeating: 0, count: window)
        let weighted = ToneBiquad.filter(pad + x + pad, [.kWeightingShelf, .kWeightingHighPass])
        var cumulative = [Double](repeating: 0, count: weighted.count + 1)
        for i in 0..<weighted.count {
            cumulative[i + 1] = cumulative[i] + weighted[i] * weighted[i]
        }
        var loudest = 0.0
        for i in stride(from: 0, to: cumulative.count - window, by: sampleRate / 100) {
            loudest = max(loudest, (cumulative[i + window] - cumulative[i]) / Double(window))
        }
        return -0.691 + 10 * log10(loudest + 1e-20)
    }

    static func softLimit(_ x: [Double], ceiling: Double = ceiling, knee: Double = 0.7) -> [Double] {
        let k = knee * ceiling
        return x.map { value in
            let a = abs(value)
            guard a > k else { return value }
            let limited = k + (ceiling - k) * tanh((a - k) / (ceiling - k))
            return value < 0 ? -limited : limited
        }
    }

    static func trimTail(_ x: [Double]) -> [Double] {
        let peak = x.map(abs).max() ?? 0
        let threshold = peak * pow(10, -60.0 / 20)
        guard let last = x.lastIndex(where: { abs($0) > threshold }) else { return x }
        var y = Array(x.prefix(min(x.count, last + Int(0.010 * Double(sampleRate)))))
        let f = min(y.count / 4, Int(0.006 * Double(sampleRate)))
        for i in 0..<f {
            y[y.count - f + i] *= 0.5 + 0.5 * cos(Double.pi * Double(i) / Double(f))
        }
        if !y.isEmpty {
            y[y.count - 1] = 0
        }
        return y
    }

    static func finish(_ raw: [Double], target: Double) -> [Double] {
        var x = trimTail(raw)
        guard !x.isEmpty else { return x }
        x[0] = 0
        for _ in 0..<6 {
            let gain = pow(10, (target - maxMomentaryLoudness(x)) / 20)
            x = x.map { $0 * gain }
            if (x.map(abs).max() ?? 0) <= ceiling {
                return x
            }
            x = softLimit(x)
        }
        return x
    }

    static func wav(_ pcm: [Int16], sampleRate: Int) -> Data {
        var data = Data()
        func text(_ value: String) {
            data.append(contentsOf: Array(value.utf8))
        }
        func u32(_ value: UInt32) {
            withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) }
        }
        func u16(_ value: UInt16) {
            withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) }
        }
        text("RIFF")
        u32(UInt32(36 + pcm.count * 2))
        text("WAVE")
        text("fmt ")
        u32(16)
        u16(1)
        u16(1)
        u32(UInt32(sampleRate))
        u32(UInt32(sampleRate * 2))
        u16(2)
        u16(16)
        text("data")
        u32(UInt32(pcm.count * 2))
        for sample in pcm {
            u16(UInt16(bitPattern: sample))
        }
        return data
    }
}
