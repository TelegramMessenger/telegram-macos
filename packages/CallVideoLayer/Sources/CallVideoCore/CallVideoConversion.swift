#if !canImport(Darwin)
import Foundation
import PlatformServices

public enum CallVideoColor: Equatable {
    case callFrame
    case portable(PlatformVideoFrame.Look)
}

public struct CallVideoBitmap: Equatable {
    public enum Order: Equatable { case bgra, rgba }

    public let width: Int
    public let height: Int
    public let order: Order
    public let bytes: [UInt8]
}

public extension CallVideoFrame {
    func bitmap(_ pixels: Pixels, size: CallVideoPictureSize? = nil, order: CallVideoBitmap.Order = .bgra, color: CallVideoColor = .callFrame) -> CallVideoBitmap? {
        guard var planes = CallVideoPlanes(self, pixels), let turn = CallVideoTurn(rotationAngle, mirrorDirection) else { return nil }
        if let size {
            guard (1 ... planes.width).contains(size.width), (1 ... planes.height).contains(size.height) else { return nil }
            planes = planes.reduced(toWidth: size.width, height: size.height)
        }
        return turn.apply(to: CallVideoBitmap(width: planes.width, height: planes.height, order: order, bytes: planes.pixels(order, color)))
    }
}

struct CallVideoPlanes {
    let width: Int
    let height: Int
    let y: [UInt8]
    let strideY: Int
    let u: [UInt8]
    let strideU: Int
    let v: [UInt8]
    let strideV: Int

    init?(_ frame: CallVideoFrame, _ pixels: CallVideoFrame.Pixels) {
        guard frame.fitsSoftwareRenderer, case let .biPlanar(size, chroma) = frame.pixelLayout, let layout = CallVideoFrame.I420Layout(width: size.width, height: size.height), layout.chroma == chroma,
              layout.acceptsI420(y: (pixels.y.count, pixels.strideY), u: (pixels.u.count, pixels.strideU), v: (pixels.v.count, pixels.strideV)) else { return nil }
        (width, height, y, strideY, u, strideU, v, strideV) = (size.width, size.height, pixels.y, pixels.strideY, pixels.u, pixels.strideU, pixels.v, pixels.strideV)
    }

    private init(width: Int, height: Int, y: [UInt8], u: [UInt8], v: [UInt8]) {
        (self.width, self.height, self.y, strideY) = (width, height, y, width)
        let chroma = width - width / 2
        (self.u, strideU, self.v, strideV) = (u, chroma, v, chroma)
    }

    func reduced(toWidth newWidth: Int, height newHeight: Int) -> CallVideoPlanes {
        guard newWidth != width || newHeight != height else { return self }
        let chroma = (width: width - width / 2, height: height - height / 2), newChroma = (width: newWidth - newWidth / 2, height: newHeight - newHeight / 2)
        return CallVideoPlanes(width: newWidth, height: newHeight,
                               y: Self.reduce(y, strideY, width, height, newWidth, newHeight),
                               u: Self.reduce(u, strideU, chroma.width, chroma.height, newChroma.width, newChroma.height),
                               v: Self.reduce(v, strideV, chroma.width, chroma.height, newChroma.width, newChroma.height))
    }

    private static func reduce(_ plane: [UInt8], _ stride: Int, _ width: Int, _ height: Int, _ newWidth: Int, _ newHeight: Int) -> [UInt8] {
        let columns = (0 ... newWidth).map { $0 * width / newWidth }
        var result = [UInt8](repeating: 0, count: newWidth * newHeight)
        var sums = [UInt32](repeating: 0, count: newWidth)
        for line in 0 ..< newHeight {
            let top = line * height / newHeight, bottom = (line + 1) * height / newHeight
            for column in 0 ..< newWidth { sums[column] = 0 }
            for row in top ..< bottom {
                let base = row * stride
                for column in 0 ..< newWidth {
                    var sum: UInt32 = 0
                    for x in columns[column] ..< columns[column + 1] { sum += UInt32(plane[base + x]) }
                    sums[column] += sum
                }
            }
            for column in 0 ..< newWidth {
                let count = UInt32((bottom - top) * (columns[column + 1] - columns[column]))
                result[line * newWidth + column] = UInt8((sums[column] + count / 2) / count)
            }
        }
        return result
    }

    func pixels(_ order: CallVideoBitmap.Order, _ color: CallVideoColor) -> [UInt8] {
        switch color {
        case .callFrame: return callFramePixels(order)
        case let .portable(look): return portablePixels(order, look)
        }
    }

    private func callFramePixels(_ order: CallVideoBitmap.Order) -> [UInt8] {
        let tables = CallVideoColorTables.shared
        let red = order == .bgra ? 2 : 0, blue = 2 - red
        var result = [UInt8](repeating: 255, count: width * height * 4)
        for row in 0 ..< height {
            let lumaBase = row * strideY, uBase = row / 2 * strideU, vBase = row / 2 * strideV
            var target = row * width * 4
            for x in 0 ..< width {
                let u = Int(self.u[uBase + x / 2]), v = Int(self.v[vBase + x / 2])
                let luma = Float(y[lumaBase + x])
                result[target + red] = CallVideoColorTables.level(luma + tables.redV[v])
                result[target + 1] = CallVideoColorTables.level(luma - tables.greenU[u] - tables.greenV[v])
                result[target + blue] = CallVideoColorTables.level(luma + tables.blueU[u])
                target += 4
            }
        }
        return result
    }

    private func portablePixels(_ order: CallVideoBitmap.Order, _ look: PlatformVideoFrame.Look) -> [UInt8] {
        let weights = CallVideoFixedWeights(look)
        let red = order == .bgra ? 2 : 0, blue = 2 - red
        var result = [UInt8](repeating: 255, count: width * height * 4)
        for row in 0 ..< height {
            let lumaBase = row * strideY, uBase = row / 2 * strideU, vBase = row / 2 * strideV
            var target = row * width * 4
            for x in 0 ..< width {
                let u = Int(self.u[uBase + x / 2]), v = Int(self.v[vBase + x / 2])
                let luma = (Int(y[lumaBase + x]) - weights.base) * weights.gain
                result[target + red] = CallVideoFixedWeights.byte(luma + weights.redV[v])
                result[target + 1] = CallVideoFixedWeights.byte(luma - weights.greenV[v] - weights.greenU[u])
                result[target + blue] = CallVideoFixedWeights.byte(luma + weights.blueU[u])
                target += 4
            }
        }
        return result
    }
}

struct CallVideoFixedWeights {
    let base: Int
    let gain: Int
    let redV: [Int]
    let greenV: [Int]
    let greenU: [Int]
    let blueU: [Int]

    init(_ look: PlatformVideoFrame.Look) {
        let (red, blue) = look.matrix == .bt709 ? (0.2126, 0.0722) : (0.299, 0.114)
        let green = 1 - red - blue
        let (luma, chroma, base) = look.isFullRange ? (1.0, 1.0, 0) : (219.0 / 255, 224.0 / 255, 16)
        func fixed(_ value: Double) -> Int { Int((value * 65536).rounded()) }
        let factors = (red: fixed(2 * (1 - red) / chroma), blue: fixed(2 * (1 - blue) / chroma),
                       greenRed: fixed(2 * (1 - red) * red / green / chroma), greenBlue: fixed(2 * (1 - blue) * blue / green / chroma))
        self.base = base
        gain = fixed(1 / luma)
        redV = (0 ..< 256).map { ($0 - 128) * factors.red }
        greenV = (0 ..< 256).map { ($0 - 128) * factors.greenRed }
        greenU = (0 ..< 256).map { ($0 - 128) * factors.greenBlue }
        blueU = (0 ..< 256).map { ($0 - 128) * factors.blue }
    }

    @inline(__always)
    static func byte(_ value: Int) -> UInt8 { UInt8(min(255, max(0, (value + 32768) >> 16))) }
}

struct CallVideoColorTables {
    static let shared = CallVideoColorTables()

    let redV: [Float]
    let greenU: [Float]
    let greenV: [Float]
    let blueU: [Float]

    private init() {
        let centred = (0 ..< 256).map { Float($0) - 127.5 }
        redV = centred.map { 1.403 * $0 }
        greenU = centred.map { 0.344 * $0 }
        greenV = centred.map { 0.714 * $0 }
        blueU = centred.map { 1.770 * $0 }
    }

    @inline(__always)
    static func level(_ value: Float) -> UInt8 {
        guard value > 0 else { return 0 }
        guard value < 254.5 else { return 255 }
        let whole = Int32(value)
        return UInt8(truncatingIfNeeded: whole + (value - Float(whole) >= 0.5 ? 1 : 0))
    }
}

struct CallVideoTurn {
    private let quarter: Bool
    private let across: Int
    private let down: Int
    let isIdentity: Bool

    init?(_ angle: Float, _ mirror: CallVideoFrame.MirrorDirection) {
        let quarter: Bool
        var across: Int, down: Int
        switch angle {
        case 0: (quarter, across, down) = (false, 1, 1)
        case Float.pi / 2: (quarter, across, down) = (true, 1, -1)
        case Float.pi: (quarter, across, down) = (false, -1, -1)
        case Float.pi * 3 / 2: (quarter, across, down) = (true, -1, 1)
        default: return nil
        }
        if mirror.contains(.horizontal) { across = -across }
        if mirror.contains(.vertical) { down = -down }
        (self.quarter, self.across, self.down, isIdentity) = (quarter, across, down, angle == 0 && mirror.isEmpty)
    }

    func apply(to bitmap: CallVideoBitmap) -> CallVideoBitmap {
        guard !isIdentity else { return bitmap }
        let w = bitmap.width, h = bitmap.height
        let dx = quarter ? across * h : across, dy = quarter ? down : down * w
        let start = (dx < 0 ? (1 - w) * dx : 0) + (dy < 0 ? (1 - h) * dy : 0)
        let source = bitmap.bytes
        var result = [UInt8](repeating: 255, count: source.count)
        for row in 0 ..< h {
            var from = row * w * 4
            var to = (start + row * dy) * 4
            for _ in 0 ..< w {
                result[to] = source[from]
                result[to + 1] = source[from + 1]
                result[to + 2] = source[from + 2]
                result[to + 3] = source[from + 3]
                from += 4
                to += dx * 4
            }
        }
        return CallVideoBitmap(width: quarter ? h : w, height: quarter ? w : h, order: bitmap.order, bytes: result)
    }
}
#endif
