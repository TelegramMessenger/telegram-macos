import Foundation

struct PlaneScale {
    struct Axis {
        let taps: Int
        let starts: [Int]
        let weights: [Int32]
        let groups: Int
        let packed: [SIMD4<Int32>]

        init(from offset: Double, length: Double, of limit: Int, to count: Int) {
            let ratio = length / Double(count), taps = min(limit, ratio >= 1 ? Int(ratio.rounded(.up)) + 1 : 2)
            var starts: [Int] = [], weights: [Int32] = []
            for index in 0 ..< count {
                let low = offset + Double(index) * ratio, high = low + ratio, center = (low + high) / 2 - 0.5
                let first = Int((ratio >= 1 ? low : center).rounded(.down)), start = min(max(0, first), limit - taps)
                var parts = (start ..< start + taps).map { place -> Double in
                    let left = Double(place)
                    if ratio >= 1 { return max(0, min(high, left + 1) - max(low, left)) }
                    return max(0, 1 - abs(left - center))
                }
                if parts.reduce(0, +) <= 0 { parts[center < Double(start) ? 0 : taps - 1] = 1 }
                let scale = 16_384 / parts.reduce(0, +)
                var row = parts.map { Int32(($0 * scale).rounded()) }
                let largest = row.indices.max { row[$0] < row[$1] } ?? 0
                row[largest] += 16_384 - row.reduce(0, +)
                starts.append(start)
                weights += row
            }
            (self.taps, self.starts, self.weights) = (taps, starts, weights)
            groups = (taps + 3) / 4
            var packed = [SIMD4<Int32>](repeating: .zero, count: count * groups)
            for (index, weight) in weights.enumerated() { packed[index / taps * groups + index % taps / 4][index % taps % 4] = weight }
            self.packed = packed
        }
    }

    let stride: Int
    let rows: Axis
    let columns: Axis

    init(stride: Int, rows: Axis, columns: Axis) { (self.stride, self.rows, self.columns) = (stride, rows, columns) }

    init(width: Int, height: Int, to size: (width: Int, height: Int)) {
        self.init(stride: width, rows: Axis(from: 0, length: Double(height), of: height, to: size.height), columns: Axis(from: 0, length: Double(width), of: width, to: size.width))
    }

    func callAsFunction(_ plane: ArraySlice<UInt8>) -> [UInt8] {
        let width = columns.starts.count
        var result = [UInt8](repeating: 0, count: width * rows.starts.count)
        write(plane, to: &result, from: 0, row: width, column: 1)
        return result
    }

    func write(_ plane: ArraySlice<UInt8>, to result: inout [UInt8], from corner: Int, row rowStep: Int, column columnStep: Int) {
        guard let left = columns.starts.first, let right = columns.starts.last else { return }
        let used = right + columns.taps - left, starts = columns.starts, weights = columns.packed, groups = columns.groups
        var line = [Int32](repeating: 32, count: used + 3)
        for (row, first) in rows.starts.enumerated() {
            Self.reset(&line)
            for tap in 0 ..< rows.taps {
                let weight = rows.weights[row * rows.taps + tap], start = plane.startIndex + (first + tap) * stride + left
                if weight != 0 { Self.add(plane[start ..< start + used], weight, to: &line) }
            }
            var place = corner + row * rowStep, group = 0
            for first in starts {
                var sum = SIMD4<Int32>(1 << 21, 0, 0, 0), start = first &- left
                for _ in 0 ..< groups {
                    sum &+= (SIMD4(line[start], line[start &+ 1], line[start &+ 2], line[start &+ 3]) &>> 6) &* weights[group]
                    start &+= 4
                    group &+= 1
                }
                result[place] = UInt8(clamping: sum.wrappedSum() >> 22)
                place += columnStep
            }
        }
    }

    private static func reset(_ line: inout [Int32]) {
        let count = line.count
        for index in 0 ..< count { line[index] = 32 }
    }

    private static func add(_ source: ArraySlice<UInt8>, _ weight: Int32, to line: inout [Int32]) {
        let first = source.startIndex
        precondition(source.count <= line.count)
        for index in 0 ..< source.count { line[index] = line[index] &+ weight &* Int32(truncatingIfNeeded: source[first &+ index]) }
    }
}

final class PortableVideoMessageRenderer {
    private struct Input: Equatable {
        let width, height: Int
        let turn: PlatformVideoFrame.Turn
    }

    private struct Cover {
        let place: Int
        let outside: Int32
        let corners: (Int, Int, Int, Int)
        let shares: (Int32, Int32, Int32, Int32)
    }

    private struct Overlay {
        let cover: Int
        let pixel: Int
    }

    private struct Layer {
        let pixels: [(value: Int32, alpha: Int32)]
        let origin: (x: Int, y: Int)
        let side: Int

        func overlays(_ covers: [Cover], _ row: Int) -> [Overlay] {
            covers.enumerated().compactMap { index, cover in
                let x = cover.place % row - origin.x, y = cover.place / row - origin.y
                return x >= 0 && y >= 0 && x < side && y < side ? Overlay(cover: index, pixel: y * side + x) : nil
            }
        }
    }

    private struct Channel {
        let side: Int
        let zero: Int32
        let covers: [Cover]
        let blur: PlaneScale
        let layers: [(layer: Layer, overlays: [Overlay], moves: Bool)]
    }

    private static let grid = 12
    let side: Int
    let look: PlatformVideoFrame.Look
    private let channels: [Channel]
    private let planeFrameCount: Int
    private var input: Input?
    private var scales: [PlaneScale] = []

    init?(_ frame: PlatformVideoFrame, side: Int, decoration: PlatformVideoMessageDecoration?) {
        guard min(frame.width, frame.height) >= 16, side >= 16, side % 2 == 0 else { return nil }
        self.side = side
        look = PlatformVideoFrame.Look(matrix: frame.look.matrix, isFullRange: frame.look.isFullRange)
        let colors = VideoColors(look)
        let watermark = decoration.flatMap { Self.picture($0.watermark, frames: 1, side: side / 8 * 2) }
        let planes = decoration.flatMap { $0.planeFrameCount > 0 ? Self.picture($0.planeFrames, frames: $0.planeFrameCount, side: side * 17 / 200 * 2) : nil }
        let isDecorated = watermark != nil && planes != nil
        planeFrameCount = isDecorated ? decoration?.planeFrameCount ?? 0 : 0
        channels = (0 ..< 3).map { index in
            let size = index == 0 ? side : side / 2
            func layer(_ picture: (pixels: [UInt8], side: Int, frames: Int), _ isRight: Bool) -> Layer {
                let part = index == 0 ? picture.side : picture.side / 2
                return Layer(pixels: colors.channel(index, of: picture.pixels, side: picture.side, frames: picture.frames, to: part), origin: (isRight ? size - part : 0, size - part), side: part)
            }
            let covers = Self.covers(size)
            let layers = isDecorated ? [watermark.map { (layer($0, true), false) }, planes.map { (layer($0, false), true) }].compactMap { $0 } : []
            return Channel(side: size, zero: index == 0 ? colors.black : 128, covers: covers, blur: PlaneScale(width: size, height: size, to: (Self.grid, Self.grid)),
                           layers: layers.map { ($0.0, $0.0.overlays(covers, size), $0.1) })
        }
    }

    func render(_ frame: PlatformVideoFrame, decorationFrame: Int) -> PlatformVideoFrame? {
        guard min(frame.width, frame.height) >= 16, frame.look.matrix == look.matrix, frame.look.isFullRange == look.isFullRange else { return nil }
        prepare(Input(width: frame.width, height: frame.height, turn: frame.look.turn))
        let chroma = (width: (frame.width + 1) / 2, height: (frame.height + 1) / 2), luma = frame.width * frame.height
        let ranges = [0 ..< luma, luma ..< luma + chroma.width * chroma.height, luma + chroma.width * chroma.height ..< frame.planes.count]
        let picture = planeFrameCount > 0 ? max(0, decorationFrame) % planeFrameCount : 0
        var planes = [UInt8](repeating: 0, count: PlatformVideoFrame.bytes(width: side, height: side)), offset = 0
        for (index, channel) in channels.enumerated() {
            let (corner, row, column) = Self.upright(channel.side, frame.look.turn)
            scales[min(index, 1)].write(frame.planes[ranges[index]], to: &planes, from: offset + corner, row: row, column: column)
            Self.surround(&planes, offset, channel, picture)
            offset += channel.side * channel.side
        }
        return PlatformVideoFrame(width: side, height: side, look: look, planes: planes)
    }

    private func prepare(_ input: Input) {
        guard self.input != input else { return }
        self.input = input
        let edge = Double(min(input.width, input.height))
        scales = [1, 2].map { part in
            func axis(_ length: Int) -> PlaneScale.Axis {
                PlaneScale.Axis(from: (Double(length) - edge) / 2 / Double(part), length: edge / Double(part), of: (length + part - 1) / part, to: side / part)
            }
            return PlaneScale(stride: (input.width + part - 1) / part, rows: axis(input.height), columns: axis(input.width))
        }
    }

    private static func upright(_ side: Int, _ turn: PlatformVideoFrame.Turn) -> (corner: Int, row: Int, column: Int) {
        switch turn {
        case .none: (side - 1, side, -1)
        case .quarter: (0, 1, side)
        case .half: ((side - 1) * side, -side, 1)
        case .threeQuarters: (side * side - 1, -1, -side)
        }
    }

    private static func surround(_ planes: inout [UInt8], _ offset: Int, _ channel: Channel, _ picture: Int) {
        let blur = channel.blur(planes[offset ..< offset + channel.side * channel.side]).map(Int32.init), zero = channel.zero
        var values = channel.covers.map { cover -> Int32 in
            let (corners, shares) = (cover.corners, cover.shares)
            let soft = blur[corners.0] * shares.0 + blur[corners.1] * shares.1 + blur[corners.2] * shares.2 + blur[corners.3] * shares.3
            return (soft - zero * 4096) / 4
        }
        for (layer, overlays, moves) in channel.layers {
            let first = moves ? picture * layer.side * layer.side : 0
            for overlay in overlays {
                let top = layer.pixels[first + overlay.pixel]
                values[overlay.cover] = top.value * 4096 + values[overlay.cover] / 255 * (255 - top.alpha)
            }
        }
        for (cover, value) in zip(channel.covers, values) {
            let place = offset + cover.place, inside = (Int32(planes[place]) - zero) * 4096
            let mixed = (inside / 256 * (256 - cover.outside) + value / 256 * cover.outside)
            planes[place] = UInt8(clamping: ((mixed + 2048) >> 12) + zero)
        }
    }

    private static func covers(_ side: Int) -> [Cover] {
        let centers = (0 ..< side).map { index -> Double in
            let share = (Double(index) + 0.5) / Double(side)
            return (share * 2 - 1) * 0.996
        }
        let spots = (0 ..< side).map { spot($0, side) }
        var result: [Cover] = []
        for row in 0 ..< side {
            let y = spots[row], lower = Int32((y.share * 4096).rounded()), upper = 4096 - lower
            for column in 0 ..< side {
                let outside = outside(centers[column], centers[row])
                guard outside > 0 else { continue }
                let x = spots[column], first = y.first * grid + x.first, right = x.share
                let upperRight = Int32((Double(upper) * right).rounded()), lowerRight = Int32((Double(lower) * right).rounded())
                result.append(Cover(place: row * side + column, outside: Int32(outside * 64), corners: (first, first + 1, first + grid, first + grid + 1),
                                    shares: (upper - upperRight, upperRight, lower - lowerRight, lowerRight)))
            }
        }
        return result
    }

    private static func outside(_ x: Double, _ y: Double) -> Int {
        let distance = x * x + y * y
        if distance < 0.98 { return 0 }
        if distance > 1.02 { return 4 }
        func isOutside(_ right: Double, _ down: Double) -> Int { hypot(x + right, y + down) >= 1 ? 1 : 0 }
        return isOutside(-0.005, -0.005) + isOutside(-0.005, 0.005) + isOutside(0.005, -0.005) + isOutside(0.005, 0.005)
    }

    private static func spot(_ index: Int, _ side: Int) -> (first: Int, share: Double) {
        let place = min(max(0, (Double(index) + 0.5) * Double(grid) / Double(side) - 0.5), Double(grid - 1)), first = min(Int(place), grid - 2)
        return (first, place - Double(first))
    }

    private static func picture(_ image: PlatformImage, frames: Int, side: Int) -> (pixels: [UInt8], side: Int, frames: Int)? {
        let count = image.width * image.height
        guard side >= 2, count > 0, let source = image.pixels.map({ [UInt8]($0.premultipliedRGBA) }), source.count == count * 4 else { return nil }
        let scale = PlaneScale(width: image.width, height: image.height, to: (side, side * frames))
        var pixels = [UInt8](repeating: 0, count: side * side * frames * 4), plane = [UInt8](repeating: 0, count: count)
        for part in 0 ..< 4 {
            for index in 0 ..< count { plane[index] = source[index * 4 + part] }
            scale.write(plane[...], to: &pixels, from: part, row: side * 4, column: 4)
        }
        return (pixels, side, frames)
    }
}

struct VideoColors {
    let black: Int32
    private let red, green, blue: [Double]
    private let lumaScale, chromaScale: Double

    init(_ look: PlatformVideoFrame.Look) {
        let (r, b) = look.matrix == .bt601 ? (0.299, 0.114) : (0.2126, 0.0722)
        (lumaScale, chromaScale) = look.isFullRange ? (1, 1) : (219.0 / 255, 224.0 / 255)
        black = look.isFullRange ? 0 : 16
        let (toBlue, toRed) = (chromaScale / (2 - 2 * b), chromaScale / (2 - 2 * r))
        red = [r * lumaScale, -r * toBlue, (1 - r) * toRed]
        green = [(1 - r - b) * lumaScale, -(1 - r - b) * toBlue, -(1 - r - b) * toRed]
        blue = [b * lumaScale, (1 - b) * toBlue, -b * toRed]
    }

    func channel(_ index: Int, of pixels: [UInt8], side: Int, frames: Int, to part: Int) -> [(value: Int32, alpha: Int32)] {
        let step = index == 0 ? 1 : 2, share = Double(step * step)
        return (0 ..< part * part * frames).map { place in
            var (value, alpha) = (0.0, 0.0)
            for y in 0 ..< step {
                for x in 0 ..< step {
                    let frame = place / (part * part), row = place / part % part * step + y, column = place % part * step + x
                    let pixel = ((frame * side + row) * side + column) * 4
                    value += Double(pixels[pixel]) * red[index] + Double(pixels[pixel + 1]) * green[index] + Double(pixels[pixel + 2]) * blue[index]
                    alpha += Double(pixels[pixel + 3])
                }
            }
            return (Int32((value / share).rounded()), Int32((alpha / share).rounded()))
        }
    }

    static func image(_ frame: PlatformVideoFrame) -> PlatformImage? {
        let colors = VideoColors(frame.look), (width, height) = (frame.width, frame.height), row = (width + 1) / 2
        let (r, b) = frame.look.matrix == .bt601 ? (0.299, 0.114) : (0.2126, 0.0722), g = 1 - r - b
        let luma = width * height, chroma = row * ((height + 1) / 2)
        var pixels: [UInt8] = []
        pixels.reserveCapacity(luma * 4)
        for y in 0 ..< height {
            for x in 0 ..< width {
                let light = Double(Int32(frame.planes[y * width + x]) - colors.black) / colors.lumaScale, place = luma + y / 2 * row + x / 2
                let u = (Double(frame.planes[place]) - 128) / colors.chromaScale, v = (Double(frame.planes[place + chroma]) - 128) / colors.chromaScale
                let (toRed, toBlue) = ((2 - 2 * r) * v, (2 - 2 * b) * u)
                for value in [light + toRed, light - (r * toRed + b * toBlue) / g, light + toBlue] { pixels.append(UInt8(min(255, max(0, value.rounded())))) }
                pixels.append(255)
            }
        }
        return PlatformImage(width: width, height: height, pixels: PlatformPixels(premultipliedRGBA: Data(pixels)))
    }
}

extension PlatformVideoFrame {
    var mirrored: PlatformVideoFrame? {
        var result: [UInt8] = []
        result.reserveCapacity(planes.count)
        let chroma = (width: (width + 1) / 2, height: (height + 1) / 2)
        for (row, rows) in [(width, height), (chroma.width, chroma.height * 2)] {
            let first = result.count
            for line in 0 ..< rows { result += planes[first + line * row ..< first + (line + 1) * row].reversed() }
        }
        var look = look
        switch look.turn {
        case .quarter: look.turn = .threeQuarters
        case .threeQuarters: look.turn = .quarter
        case .none, .half: break
        }
        return PlatformVideoFrame(width: width, height: height, look: look, planes: result)
    }
}
