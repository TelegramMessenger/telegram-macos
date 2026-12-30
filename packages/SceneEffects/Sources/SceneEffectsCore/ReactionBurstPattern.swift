import Foundation
import TelegramRust

public struct ReactionBurstPattern {
    public struct Sample {
        public let position: CGPoint
        public let scale: CGSize
        public let opacity: CGFloat
    }

    public static let frameRate: CGFloat = 60
    public static let frameCount: CGFloat = 91
    public static let copyCount = 7

    public static var duration: Double {
        return Double(frameCount / frameRate)
    }

    public static let tracks: [[Sample]] = {
        let input: [UInt8] = []
        guard let bytes = telegram_particles_reaction_tracks(0, input, 0).bytes else {
            return []
        }
        let numbers = stride(from: 0, to: bytes.count, by: 8).map { at in
            Double(bitPattern: bytes[at ..< at + 8].reversed().reduce(0) { $0 << 8 | UInt64($1) })
        }
        let samples = stride(from: 0, to: numbers.count, by: 5).map { at in sample { numbers[at + $0] } }
        let length = samples.count / copyCount
        return (0 ..< copyCount).map { Array(samples[$0 * length ..< ($0 + 1) * length]) }
    }()

    public static func sample(copy: Int, frame: CGFloat) -> Sample {
        precondition(0 ..< copyCount ~= copy)
        let input = [UInt64(copy), Double(frame).bitPattern]
        var output = [Double](repeating: 0, count: 5)
        _ = telegram_particles_reaction_sample(0, input, 16, &output, 40)
        return sample { output[$0] }
    }

    private static func sample(_ value: (Int) -> Double) -> Sample {
        return Sample(position: CGPoint(x: value(0), y: value(1)), scale: CGSize(width: value(2), height: value(3)), opacity: CGFloat(value(4)))
    }
}
