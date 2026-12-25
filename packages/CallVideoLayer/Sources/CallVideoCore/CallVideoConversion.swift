import Foundation

public struct CallVideoBitmap: Equatable {
    public enum Order: Equatable { case bgra, rgba }

    public let width: Int
    public let height: Int
    public let order: Order
    public let bytes: [UInt8]
}

public extension CallVideoFrame {
    func bitmap(_ pixels: Pixels, size: CallVideoPictureSize? = nil, order: CallVideoBitmap.Order = .bgra) -> CallVideoBitmap? {
        guard var planes = CallVideoPlanes(self, pixels), let turn = CallVideoTurn(rotationAngle, mirrorDirection) else { return nil }
        if let size {
            guard (1 ... planes.width).contains(size.width), (1 ... planes.height).contains(size.height) else { return nil }
            planes = planes.reduced(toWidth: size.width, height: size.height)
        }
        return planes.bitmap(order, turn)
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
        var sums = [UInt32](repeating: 0, count: width)
        for line in 0 ..< newHeight {
            let top = line * height / newHeight, bottom = (line + 1) * height / newHeight
            for x in 0 ..< width { sums[x] = 0 }
            for row in top ..< bottom { add(plane[row * stride ..< row * stride + width], to: &sums) }
            var x = 0
            for column in 0 ..< newWidth {
                let end = columns[column + 1], count = UInt32((bottom - top) * (end - x))
                var sum = count / 2
                while x < end {
                    sum &+= sums[x]
                    x &+= 1
                }
                result[line * newWidth + column] = UInt8(sum / count)
            }
        }
        return result
    }

    private static func add(_ row: ArraySlice<UInt8>, to sums: inout [UInt32]) {
        let first = row.startIndex, count = row.count
        precondition(count <= sums.count)
        for x in 0 ..< count { sums[x] = sums[x] &+ UInt32(row[first &+ x]) }
    }

    func bitmap(_ order: CallVideoBitmap.Order, _ turn: CallVideoTurn) -> CallVideoBitmap {
        let tables = CallVideoColorTables.shared, levels = tables.levels
        let red = order == .bgra ? 2 : 0, blue = 2 - red
        let (start, across, down) = turn.steps(width, height)
        var result = [UInt8](repeating: 255, count: width * height * 4)
        var reds = [Int](repeating: 0, count: width - width / 2), greens = reds, blues = reds
        for row in 0 ..< height {
            if row % 2 == 0 {
                let uBase = row / 2 * strideU, vBase = row / 2 * strideV
                for x in 0 ..< reds.count {
                    let u = Int(self.u[uBase + x]), v = Int(self.v[vBase + x])
                    (reds[x], greens[x], blues[x]) = (tables.redV[v], tables.green(u, v), tables.blueU[u])
                }
            }
            let lumaBase = row * strideY
            var target = (start + row * down) * 4
            for x in 0 ..< width {
                let luma = Int(y[lumaBase &+ x]), chroma = x >> 1
                result[target &+ red] = levels[luma &+ reds[chroma]]
                result[target &+ 1] = levels[luma &+ greens[chroma]]
                result[target &+ blue] = levels[luma &+ blues[chroma]]
                target &+= across &* 4
            }
        }
        return CallVideoBitmap(width: turn.quarter ? height : width, height: turn.quarter ? width : height, order: order, bytes: result)
    }
}

struct CallVideoColorTables {
    static let shared = CallVideoColorTables()
    private static let zero = 256

    let redV: [Int]
    let blueU: [Int]
    let levels: [UInt8]
    private let greenU: [Float]
    private let greenV: [Float]

    private init() {
        let centred = (0 ..< 256).map { Float($0) - 127.5 }
        redV = centred.map { Self.place(1.403 * $0) }
        blueU = centred.map { Self.place(1.770 * $0) }
        greenU = centred.map { 0.344 * $0 }
        greenV = centred.map { 0.714 * $0 }
        levels = (0 ..< Self.zero * 3).map { UInt8(clamping: $0 - Self.zero) }
    }

    @inline(__always)
    func green(_ u: Int, _ v: Int) -> Int { Self.place(-greenU[u] - greenV[v]) }

    @inline(__always)
    private static func place(_ shift: Float) -> Int { Int(shift + Float(zero) + 0.5) }
}

struct CallVideoTurn {
    let quarter: Bool
    private let across: Int
    private let down: Int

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
        (self.quarter, self.across, self.down) = (quarter, across, down)
    }

    func steps(_ width: Int, _ height: Int) -> (start: Int, across: Int, down: Int) {
        let across = quarter ? across * height : across, down = quarter ? down : down * width
        return ((across < 0 ? (1 - width) * across : 0) + (down < 0 ? (1 - height) * down : 0), across, down)
    }
}
