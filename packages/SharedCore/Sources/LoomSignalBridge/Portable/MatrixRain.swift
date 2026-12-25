import Foundation
import LoomCore
import LoomUI

final class MatrixRain {
    private typealias Place = (first: Int, second: Int, part: Float)

    private struct Texture {
        let side: Int
        let texels: [UInt16]

        init?(_ image: LoomPixelImage, channel: Int) {
            guard image.width == image.height, image.width.nonzeroBitCount == 1, image.width <= 4096, let pixels = LoomBitmap.packedRows(image) else { return nil }
            let side = image.width
            (self.side, texels) = (side, (0 ..< side).flatMap { column in (0 ..< side).map { MatrixRain.linear[Int(pixels[($0 * side + column) * 4 + channel])] } })
        }

        func place(_ coordinate: Float) -> Place {
            let position = Float(MatrixRain.nearest((coordinate * Float(side) - 0.5) * 256)) / 256, start = MatrixRain.floor(position)
            let first = start & (side - 1)
            return (first, (first + 1) & (side - 1), position - Float(start))
        }

        func sample(_ x: Place, _ y: Place) -> UInt16 {
            let left = x.first * side, right = x.second * side
            let upper = Float(texels[left + y.first]) * (1 - x.part) + Float(texels[right + y.first]) * x.part
            let lower = Float(texels[left + y.second]) * (1 - x.part) + Float(texels[right + y.second]) * x.part
            return UInt16(truncatingIfNeeded: MatrixRain.nearest(upper * (1 - y.part) + lower * y.part))
        }
    }

    private struct Tile {
        let block: Float
        let cell: Float
        let speed: Float
        let offset: Float
        var glyph = -1
        var line = 0
        var light: Float = 0
        var isChanged = false
    }

    private struct Run {
        let column: Int
        let tile: Int
        let first: Int
        var end: Int
    }

    private static let count: Float = 32
    private static let linear: [UInt16] = (0 ... 255).map {
        let value = Double($0) / 255
        return UInt16(((value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)) * 4095).rounded())
    }

    private let symbols: Texture
    private let across: Texture
    private let down: Texture
    private var size = (width: 0, height: 0)
    private var insets: [Float] = []
    private var slopes: [Float] = []
    private var heights: [Float] = []
    private var tiles: [Tile] = []
    private var runs: [Run] = []
    private var ink: [UInt16] = []

    init?(symbols: LoomPixelImage, noise: LoomPixelImage) {
        guard let symbols = Texture(symbols, channel: 1), let across = Texture(noise, channel: 2), let down = Texture(noise, channel: 1) else { return nil }
        (self.symbols, self.across, self.down) = (symbols, across, down)
    }

    @inline(__always) private static func floor(_ value: Float) -> Int {
        let whole = Int(value)
        return Float(whole) > value ? whole - 1 : whole
    }

    @inline(__always) private static func nearest(_ value: Float) -> Int {
        let whole = Int(value), rest = value - Float(whole)
        return rest >= 0.5 ? whole + 1 : rest <= -0.5 ? whole - 1 : whole
    }

    func image(width: Int, height: Int, time: Float) -> LoomPixelImage? {
        guard width > 0, height > 0, width <= 4096, height <= 4096, time.magnitude < 1e9 else { return nil }
        if size != (width, height) { arrange(width, height) }
        let drift = time * 0.00025
        for index in tiles.indices { turn(&tiles[index], drift: drift, time: time) }
        var pixels = [UInt8](repeating: 0, count: width * height * 4), lights = [Float](repeating: 0, count: width), next = 0
        for row in 0 ..< height {
            while next < runs.count, runs[next].first == row {
                let run = runs[next], tile = tiles[run.tile]
                lights[run.column] = tile.light
                if tile.isChanged { write(tile, in: run) }
                next += 1
            }
            let start = row * width
            for x in 0 ..< width {
                let level = ink[start + x]
                guard level > 0 else { continue }
                let ink = Float(level) / 4095, alpha = min(1, max(0, ink * lights[x])), at = (start + x) * 4
                let color = UInt8(truncatingIfNeeded: Self.nearest(ink * alpha * 255))
                (pixels[at], pixels[at + 1], pixels[at + 2], pixels[at + 3]) = (color, color, color, UInt8(truncatingIfNeeded: Self.nearest(alpha * alpha * 255)))
            }
        }
        return LoomBitmap.image(pixels, width: width, height: height, bytesPerRow: width * 4, space: LoomRasterSpace.sRGB)
    }

    private func arrange(_ width: Int, _ height: Int) {
        size = (width, height)
        (insets, slopes, tiles, runs) = ([], [], [], [])
        ink = [UInt16](repeating: 0, count: width * height)
        heights = (0 ..< height).map { (Float($0) + 0.5) / Float(height) - 0.5 - 0.1 }
        let ends = [heights[0], heights[height - 1]].map { Int($0 * -2 * Self.count) }, low = min(0, ends[0], ends[1]), high = max(0, ends[0], ends[1])
        var last = Float.nan
        for column in 0 ..< width {
            let x = (Float(column) + 0.5) / Float(width) - 0.5, place = 0.08 / x * 2 * Self.count, block = place.rounded(.towardZero), slope = 0.9 - abs(x)
            slopes.append(slope)
            insets.append(place - block)
            guard block.isFinite else { continue }
            if block != last {
                let pixel = block / Self.count * Float(width)
                last = block
                tiles += (low ... high).map { Tile(block: block, cell: Float($0), speed: cos(pixel * 3) * 0.3 + 0.7, offset: sin(pixel * 15)) }
            }
            var tile = -1
            for row in 0 ..< height {
                let next = tiles.count - (high - low + 1) + Int(slope * heights[row] * -2 * Self.count) - low
                if next != tile {
                    tile = next
                    runs.append(Run(column: column, tile: tile, first: row, end: row + 1))
                } else {
                    runs[runs.count - 1].end = row + 1
                }
            }
        }
        runs.sort { $0.first < $1.first }
    }

    private func turn(_ tile: inout Tile, drift: Float, time: Float) {
        let x = across.place(tile.block / 256 + drift), y = across.place(tile.cell / 256 + drift)
        let glyph = Int(across.sample(x, y)) * 256 / 4095, line = Int(down.sample(x, y)) * 256 / 4095
        let phase = tile.cell / Self.count + time * tile.speed + tile.offset
        tile.isChanged = glyph != tile.glyph || line != tile.line
        (tile.glyph, tile.line) = (glyph, line)
        tile.light = 1 / ((phase - phase.rounded(.down)) * 30) - 0.02
    }

    private func write(_ tile: Tile, in run: Run) {
        let glyph = symbols.place((insets[run.column] * 0.8 + Float(tile.glyph)) * -0.25), slope = slopes[run.column], line = Float(tile.line)
        for row in run.first ..< run.end {
            let place = slope * heights[row] * -2 * Self.count
            ink[row * size.width + run.column] = symbols.sample(glyph, symbols.place(((place - tile.cell) * 0.8 + line) * -0.25))
        }
    }
}
