import Foundation
import FoundationUtils

struct QrCodeMatrix: Equatable {
    let size: Int
    private let bits: [Bool]

    init?(size: Int, bits: [Bool]) {
        guard size > 0, bits.count == size * size else {
            return nil
        }
        self.size = size
        self.bits = bits
    }

    subscript(x: Int, y: Int) -> Bool {
        return x >= 0 && y >= 0 && x < self.size && y < self.size && self.bits[y * self.size + x]
    }
}

func qrCodeMatrix(string: String, ecl: String) -> QrCodeMatrix? {
    guard let correction = QRCodeEncoder.Correction(rawValue: ecl), let code = QRCodeEncoder(string, correction: correction) else {
        return nil
    }
    let bits = (0 ..< code.size).flatMap { y in (0 ..< code.size).map { x in code[x, y] } }
    return QrCodeMatrix(size: code.size, bits: bits)
}
