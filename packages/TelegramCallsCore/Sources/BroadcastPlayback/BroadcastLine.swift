import TelegramRust

final class BroadcastLine {
    private let id: UInt64

    init() {
        guard let id = Self.ask(0, [1]).object else { preconditionFailure() }
        self.id = id
    }

    deinit { _ = loom_bridge_free(id) }

    var estimate: Double? { numbers([1]).first.flatMap { $0.isNaN ? nil : $0 } }
    var firstByteSeconds: Double { numbers([1]).last ?? 0 }

    func setNetwork(_ name: String) { _ = Self.ask(id, [0], name).bytes }

    func begin(now: Double) -> UInt64 { numbers([2, now.bitPattern]).first?.bitPattern ?? 0 }

    func end(_ load: UInt64, now: Double) -> Double { numbers([3, load, now.bitPattern]).first ?? 0 }

    func cancel(_ load: UInt64, now: Double) { _ = numbers([4, load, now.bitPattern]) }

    func answered(after milliseconds: Double) { _ = numbers([5, milliseconds.bitPattern]) }

    func sample(bytes: Int64, seconds: Double, wasIdle: Bool, now: Double) {
        _ = numbers([6, UInt64(bitPattern: bytes), seconds.bitPattern, wasIdle ? 1 : 0, now.bitPattern])
    }

    func lowerQuality(than quality: BroadcastQuality, in range: ClosedRange<BroadcastQuality>, last: BroadcastQuality?, bitsPerSecond: [Double], bytes: Int64, elapsedMs: Double, bufferedAhead: Double, now: Double) -> BroadcastQuality? {
        let levels = [quality, range.lowerBound, range.upperBound].map { UInt64($0.rawValue) } + [last == nil ? 0 : 1, UInt64(last?.rawValue ?? 0)]
        let picture = levels + bitsPerSecond.map { UInt64($0.rounded()) } + [UInt64(bitPattern: bytes), elapsedMs.bitPattern, bufferedAhead.bitPattern]
        return numbers([7, now.bitPattern] + picture).first.flatMap { BroadcastQuality(rawValue: Int($0.bitPattern)) }
    }

    private func numbers(_ input: [UInt64]) -> [Double] {
        var reader = TelegramRustReader(Self.ask(id, input).bytes ?? [])
        return (0 ..< reader.bytes.count / 8).compactMap { _ in reader.f64() }
    }

    private static func ask(_ id: UInt64, _ numbers: [UInt64], _ text: String = "") -> TelegramRustAnswer {
        var input: [UInt8] = []
        for number in numbers { input.append(littleEndian: number) }
        input += text.utf8
        return telegram_hls(id, input, input.count)
    }
}
