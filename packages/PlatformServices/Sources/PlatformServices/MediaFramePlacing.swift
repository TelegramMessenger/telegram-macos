import Foundation

private struct MediaResampling {
    private static let slack = 0.5
    static let shift = 14
    let width: Int
    private(set) var first: [Int] = []
    private(set) var weights: [Int32] = []

    init?(count: Int, from edge: Int, scale: Double, offset: Double) {
        let ends = [offset, offset + scale * Double(count)], reach = max(1, abs(scale))
        guard count > 0, edge > 0, ends.allSatisfy({ $0 >= -Self.slack && $0 <= Double(edge) + Self.slack }) else { return nil }
        width = min(edge, Int((reach * 2).rounded(.up)) + 1)
        first.reserveCapacity(count)
        weights.reserveCapacity(count * width)
        let one = Double(1 << Self.shift)
        for index in 0 ..< count {
            let center = (Double(index) + 0.5) * scale + offset - 0.5
            let start = Int((center - reach).rounded(.up)), from = min(max(0, start), edge - width)
            var parts = [Double](repeating: 0, count: width)
            for place in start ... max(start, Int((center + reach).rounded(.down))) {
                parts[min(max(place, 0), edge - 1) - from] += max(0, 1 - abs(Double(place) - center) / reach)
            }
            let sum = parts.reduce(0, +)
            var fixed = parts.map { Int32(($0 / sum * one).rounded()) }
            if let peak = fixed.indices.max(by: { fixed[$0] < fixed[$1] }) { fixed[peak] += Int32(1 << Self.shift) - fixed.reduce(0, +) }
            first.append(from)
            weights += fixed
        }
    }
}

extension PlatformVideoFrame {
    var upright: PlatformVideoFrame? {
        let turn: AffineTransform
        switch look.turn {
        case .none: return self
        case .quarter: turn = AffineTransform(m11: 0, m12: 1, m21: -1, m22: 0, tX: 0, tY: 0)
        case .half: turn = AffineTransform(m11: -1, m12: 0, m21: 0, m22: -1, tX: 0, tY: 0)
        case .threeQuarters: turn = AffineTransform(m11: 0, m12: -1, m21: 1, m22: 0, tX: 0, tY: 0)
        }
        return turned(by: turn).flatMap {
            PlatformVideoFrame(width: $0.width, height: $0.height, look: Look(matrix: look.matrix, isFullRange: look.isFullRange), planes: $0.planes)
        }
    }

    public var picture: PlatformImage? { upright?.image }

    func shown(by transform: AffineTransform) -> PlatformVideoFrame? {
        let turn: Turn
        switch (transform.m11, transform.m12, transform.m21, transform.m22) {
        case (1, 0, 0, 1): return self
        case (0, 1, -1, 0): turn = .quarter
        case (-1, 0, 0, -1): turn = .half
        case (0, -1, 1, 0): turn = .threeQuarters
        default: return nil
        }
        return PlatformVideoFrame(width: width, height: height, look: Look(matrix: look.matrix, isFullRange: look.isFullRange, turn: turn), planes: planes)
    }

    func placed(by transform: AffineTransform, width target: Int, height rows: Int) -> PlatformVideoFrame? {
        guard Self.bytes(width: target, height: rows) > 0, let back = transform.inverted() else { return nil }
        let isUpright = back.m12 == 0 && back.m21 == 0
        guard isUpright || (back.m11 == 0 && back.m22 == 0) else { return nil }
        var result: [UInt8] = []
        result.reserveCapacity(Self.bytes(width: target, height: rows))
        var start = 0
        for part in [1, 2, 2] {
            let size = ((width + part - 1) / part, (height + part - 1) / part), output = ((target + part - 1) / part, (rows + part - 1) / part)
            guard let across = MediaResampling(count: isUpright ? output.0 : output.1, from: size.0, scale: isUpright ? back.m11 : back.m21, offset: back.tX / Double(part)),
                  let down = MediaResampling(count: isUpright ? output.1 : output.0, from: size.1, scale: isUpright ? back.m22 : back.m12, offset: back.tY / Double(part)) else { return nil }
            let plane = resampled(start, size.0, across, down)
            if isUpright {
                result += plane
            } else {
                for y in 0 ..< output.1 { for x in 0 ..< output.0 { result.append(plane[x * output.1 + y]) } }
            }
            start += size.0 * size.1
        }
        return PlatformVideoFrame(width: target, height: rows, look: look, planes: result)
    }

    private func resampled(_ start: Int, _ row: Int, _ across: MediaResampling, _ down: MediaResampling) -> [UInt8] {
        let count = across.first.count, half = Int32(1 << (MediaResampling.shift - 1))
        var lines = [[Int32]](repeating: [], count: down.width), held = [Int](repeating: -1, count: down.width)
        var result: [UInt8] = []
        result.reserveCapacity(count * down.first.count)
        for index in down.first.indices {
            var sums = [Int32](repeating: half, count: count)
            for tap in 0 ..< down.width {
                let weight = down.weights[index * down.width + tap], line = down.first[index] + tap, slot = line % down.width
                guard weight != 0 else { continue }
                if held[slot] != line {
                    lines[slot] = squeezed(start + line * row, across)
                    held[slot] = line
                }
                let source = lines[slot]
                for x in 0 ..< count { sums[x] += source[x] * weight }
            }
            for sum in sums { result.append(UInt8(clamping: sum >> Int32(MediaResampling.shift))) }
        }
        return result
    }

    private func squeezed(_ start: Int, _ across: MediaResampling) -> [Int32] {
        let half = Int32(1 << (MediaResampling.shift - 1))
        var line = [Int32]()
        line.reserveCapacity(across.first.count)
        var tap = 0
        for first in across.first {
            var sum = half
            for index in start + first ..< start + first + across.width {
                sum += Int32(planes[index]) * across.weights[tap]
                tap += 1
            }
            line.append(sum >> Int32(MediaResampling.shift))
        }
        return line
    }
}
