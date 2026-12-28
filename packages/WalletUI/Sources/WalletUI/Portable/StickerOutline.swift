import Foundation
import TelegramRust

enum StickerOutline {
    static func trace(_ rgba: Data, side: Int) -> [CGPoint]? {
        guard (1...256).contains(side), rgba.count == side * side * 4 else { return nil }
        let input = [UInt8](rgba)
        guard let raw = telegram_sticker_outline_trace(UInt64(side), input, input.count).bytes,
              raw.count % 16 == 0 else { return nil }
        var points: [CGPoint] = []
        points.reserveCapacity(raw.count / 16)
        func double(at offset: Int) -> Double {
            var bits: UInt64 = 0
            for i in 0 ..< 8 { bits |= UInt64(raw[offset + i]) << (i * 8) }
            return Double(bitPattern: bits)
        }
        for offset in stride(from: 0, to: raw.count, by: 16) {
            points.append(CGPoint(x: double(at: offset), y: double(at: offset + 8)))
        }
        return points
    }
}
