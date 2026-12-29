import Foundation
import LoomCore
import LoomUI
import QrStudioModel
import TelegramRust

struct QrStudioParticle {
    var x: CGFloat
    var y: CGFloat
    var radius: CGFloat
    var alpha: Double
    var heat: Double
    var halo: Bool
}

enum QrStudioPillRust {
    private static func values(_ operation: UInt64, _ values: [Double], stride: Int, limit: Int) -> ArraySlice<UInt64> {
        let input = values.map { $0.bitPattern.littleEndian }
        var output = [UInt64](repeating: 0, count: 1 + stride * limit)
        guard telegram_particles_qr_pill(operation, input, input.count * 8, &output, output.count * 8) == TELEGRAM_RUST_DONE else { return [] }
        let count = Double(bitPattern: UInt64(littleEndian: output[0]))
        guard count >= 0, count <= Double(limit), count.rounded(.towardZero) == count else { return [] }
        return output[1..<(1 + Int(count) * stride)]
    }

    private static func particles(_ operation: UInt64, _ input: [Double], limit: Int) -> [QrStudioParticle] {
        let values = self.values(operation, input, stride: 6, limit: limit)
        func value(_ i: Int) -> Double { Double(bitPattern: UInt64(littleEndian: values[i])) }
        return stride(from: values.startIndex, to: values.endIndex, by: 6).map { (i: Int) -> QrStudioParticle in
            let x = CGFloat(value(i)), y = CGFloat(value(i + 1)), radius = CGFloat(value(i + 2))
            return QrStudioParticle(x: x, y: y, radius: radius, alpha: value(i + 3), heat: value(i + 4), halo: value(i + 5) != 0)
        }
    }

    static func timerParticles(_ state: QrStudioCodeState, pill: CGSize, at time: Double) -> [QrStudioParticle] {
        guard state.removeFee, state.expires, pill.width > 0 else { return [] }
        return particles(0, [state.issuedAt, state.pourFrom, state.lifetime, Double(pill.width), Double(pill.height), time], limit: 512)
    }

    static func shatterParticles(_ shatter: QrStudioShatter, at time: Double) -> [QrStudioParticle] {
        let since = time - shatter.at
        guard since >= 0, since < QrStudioShatter.duration, shatter.front > 1 else { return [] }
        return particles(1, [shatter.at, Double(shatter.width), shatter.level, time], limit: 600)
    }

    static func cutOutline(front: CGFloat, rect: CGRect, time: Double, liquid: CGFloat) -> [CGPoint] {
        guard front > rect.minX else { return [] }
        let values = self.values(2, [Double(front), Double(rect.minX), Double(rect.minY), Double(rect.width), Double(rect.height), time, Double(liquid)], stride: 2, limit: 29)
        return stride(from: values.startIndex, to: values.endIndex, by: 2).map { i in
            CGPoint(x: Double(bitPattern: UInt64(littleEndian: values[i])), y: Double(bitPattern: UInt64(littleEndian: values[i + 1])))
        }
    }
}
