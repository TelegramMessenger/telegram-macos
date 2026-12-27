import Foundation
import TelegramRust

public struct QRCodeEncoder: Equatable, Sendable {
    public enum Correction: String, CaseIterable, Sendable {
        case low = "L", medium = "M", quartile = "Q", high = "H"

        fileprivate var level: UInt64 {
            switch self {
            case .low: return 0
            case .medium: return 1
            case .quartile: return 2
            case .high: return 3
            }
        }
    }

    public let size: Int
    private let bits: [UInt8]

    private init?(packed: [UInt8]?) {
        guard let packed, let side = packed.first, side > 0 else { return nil }
        let count = Int(side)
        guard packed.count == 1 + (count * count + 7) / 8 else { return nil }
        size = count
        bits = packed
    }

    public init?(_ text: String, correction: Correction) {
        let utf8 = Array(text.utf8)
        guard !utf8.isEmpty else { return nil }
        self.init(packed: telegram_qr_write_text(correction.level, utf8, utf8.count).bytes)
    }

    public init?(_ bytes: [UInt8], correction: Correction) {
        guard !bytes.isEmpty else { return nil }
        self.init(packed: telegram_qr_write_bytes(correction.level, bytes, bytes.count).bytes)
    }

    public subscript(x: Int, y: Int) -> Bool {
        guard x >= 0, y >= 0, x < size, y < size else { return false }
        let index = y * size + x
        return (bits[1 + (index >> 3)] >> (index & 7)) & 1 != 0
    }
}
