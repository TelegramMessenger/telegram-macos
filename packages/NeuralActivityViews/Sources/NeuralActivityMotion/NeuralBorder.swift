import Foundation
import TelegramRust

final class NeuralObject {
    let id: UInt64

    init(_ answer: TelegramRustAnswer) {
        id = answer.object ?? 0
    }

    deinit {
        loom_bridge_free(id)
    }
}

func filled(_ count: Int, _ work: (inout [UInt8]) -> UInt32) -> [UInt8]? {
    var bytes = [UInt8](repeating: 0, count: count)
    return work(&bytes) == TELEGRAM_RUST_DONE ? bytes : nil
}

extension [UInt8] {
    init(_ numbers: [Double]) {
        self.init()
        numbers.forEach { append($0.bitPattern) }
    }

    mutating func append<Number: FixedWidthInteger>(_ number: Number) {
        for shift in stride(from: 0, to: Number.bitWidth, by: 8) { append(UInt8(truncatingIfNeeded: number >> shift)) }
    }

    func number<Number: FixedWidthInteger>(at start: Int) -> Number {
        (0 ..< Number.bitWidth / 8).reduce(0) { $0 | Number(self[start + $1]) << ($1 * 8) }
    }

    func float(at start: Int) -> Float { Float(bitPattern: number(at: start)) }

    var numbers: [Double] { stride(from: 0, to: count, by: 8).map { Double(bitPattern: number(at: $0)) } }
}
