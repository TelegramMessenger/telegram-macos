import Foundation
import PictureCompression

struct PDFPicture {
    let width: Int, height: Int
    let pixels: [UInt8]
    let hasAlpha: Bool, isSmooth: Bool, hold: PDFHold

    func color(_ u: Double, _ v: Double) -> PDFColor {
        if !isSmooth {
            let place = (PDFCheck.nearest(v * Double(height), 0 ... height - 1) * width + PDFCheck.nearest(u * Double(width), 0 ... width - 1)) * 4
            return PDFColor(Float(pixels[place]), Float(pixels[place + 1]), Float(pixels[place + 2]), Float(pixels[place + 3])) / 255
        }
        let x = max(0, min(Double(width - 1), u * Double(width) - 0.5)), y = max(0, min(Double(height - 1), v * Double(height) - 0.5))
        let left = Int(x), top = Int(y), right = min(width - 1, left + 1), bottom = min(height - 1, top + 1)
        let across = Float(x - Double(left)), down = Float(y - Double(top))
        let first = pixel(left, top) * (1 - across) + pixel(right, top) * across, second = pixel(left, bottom) * (1 - across) + pixel(right, bottom) * across
        let sum = first * (1 - down) + second * down
        guard hasAlpha else { return sum }
        guard sum.w > 0 else { return PDFColor() }
        var color = sum / sum.w
        color.w = sum.w
        return color
    }

    private func pixel(_ x: Int, _ y: Int) -> PDFColor {
        let place = (y * width + x) * 4
        let color = PDFColor(Float(pixels[place]), Float(pixels[place + 1]), Float(pixels[place + 2]), Float(pixels[place + 3])) / 255
        return hasAlpha ? PDFColor(color.x * color.w, color.y * color.w, color.z * color.w, color.w) : color
    }
}

struct PDFVeil {
    let width: Int, height: Int
    private(set) var values: [Float]
    let hold: PDFHold

    mutating func turn() { for index in values.indices { values[index] = 1 - values[index] } }
}

struct PDFPlate {
    static let mostPixels = 1 << 28

    let width: Int, height: Int, bits: Int, components: Int
    let line: Int
    let bytes: [UInt8]
    private let budget: PDFBudget
    let space: PDFColorSpace
    let isStencil: Bool
    let decode: [Double]
    let key: [Int]?, isSmooth: Bool

    init?(_ bytes: ArraySlice<UInt8>, _ values: [String: PDFObject], _ resources: [String: PDFObject], _ file: PDFFile, isGray: Bool = false) {
        guard var (width, height) = file.integer(values["Width"] ?? values["W"]).flatMap({ width in file.integer(values["Height"] ?? values["H"]).map { (width, $0) } }),
              width > 0, height > 0, width <= 1 << 17, height <= 1 << 17, PDFCheck.product(width, height, most: Self.mostPixels) != nil, let decoded = PDFFilters.decode(bytes, values, file) else { return nil }
        budget = file.budget
        isStencil = file.resolve(values["ImageMask"] ?? values["IM"]).flag ?? false
        var bits = isStencil ? 1 : file.integer(values["BitsPerComponent"] ?? values["BPC"]) ?? 8
        var space = isStencil ? PDFColorSpace.gray : PDFColorSpace.read(values["ColorSpace"] ?? values["CS"], resources, file), data = decoded.bytes
        if let image = decoded.image {
            switch image.kind {
            case "DCTDecode", "DCT":
                guard let picture = PDFJPEG(data, transform: file.integer(image.settings["ColorTransform"]), budget) else { return nil }
                (width, height, bits, data) = (picture.width, picture.height, 8, picture.samples)
                if space?.components != picture.components { space = picture.components == 1 ? .gray : picture.components == 3 ? .rgb : .cmyk }
            case "CCITTFaxDecode", "CCF":
                let rows = file.integer(image.settings["Rows"]) ?? height, columns = file.integer(image.settings["Columns"]) ?? 1728
                let scheme = file.integer(image.settings["K"]) ?? 0, layout: FaxReader.Layout = scheme < 0 ? .compared : .lines(isCompared: scheme > 0)
                guard let picture = Self.fax(data, columns, max(rows, height), layout, budget, isAligned: file.resolve(image.settings["EncodedByteAlign"]).flag ?? false,
                                             isBlackOne: file.resolve(image.settings["BlackIs1"]).flag ?? false) else { return nil }
                (bits, data) = (1, picture)
                if (columns + 7) / 8 != (width + 7) / 8 { width = columns }
            case "JBIG2Decode":
                let shared = file.stream(image.settings["JBIG2Globals"]).flatMap { PDFFilters.data($0, file) } ?? []
                guard let picture = PDFJBIG2.decode(data, shared: shared, width: width, height: height, budget) else { return nil }
                (bits, data) = (1, picture)
            default: return nil
            }
        }
        if isGray, space?.components != 1 { return nil }
        guard let space, space.components > 0, [1, 2, 4, 8, 16].contains(bits) else { return nil }
        (self.width, self.height, self.bits, self.space, components) = (width, height, bits, space, space.components)
        line = (width * space.components * bits + 7) / 8
        guard let whole = PDFCheck.product(line, height, most: PDFFilters.largest * 4), budget.take(max(0, whole - data.count)) else { return nil }
        if data.count < whole { data += repeatElement(isStencil ? 255 : 0, count: whole - data.count) }
        self.bytes = data
        decode = file.numbers(values["Decode"] ?? values["D"]).flatMap { $0.count >= space.components * 2 ? $0 : nil } ?? space.ranges(bits: bits)
        isSmooth = file.resolve(values["Interpolate"]).flag ?? false
        key = file.numbers(values["Mask"]).flatMap { $0.count >= space.components * 2 ? $0.map { PDFCheck.nearest($0, -1 ... 65536) } : nil }
    }

    private static func fax(_ bytes: [UInt8], _ columns: Int, _ rows: Int, _ layout: FaxReader.Layout, _ budget: PDFBudget, isAligned: Bool, isBlackOne: Bool) -> [UInt8]? {
        guard (1 ... 1 << 16).contains(columns), (1 ... 1 << 16).contains(rows), let size = PDFCheck.product((columns + 7) / 8, rows, most: budget.data), budget.take(size) else { return nil }
        var reader = FaxReader(bytes, in: 0 ..< bytes.count, width: columns)
        var output = reader.rows(rows, layout, alignment: isAligned ? 8 : 1) { !budget.spend(max(256, columns), 64) }
        guard !output.isEmpty else { return nil }
        output += repeatElement(0, count: size - output.count)
        if !isBlackOne { for index in output.indices { output[index] = ~output[index] } }
        return output
    }

    private func value(_ row: Int, _ column: Int, _ component: Int) -> Int {
        let index = column * components + component, start = row * line
        switch bits {
        case 8: return Int(bytes[start + index])
        case 16: return Int(bytes[start + index * 2]) << 8 | Int(bytes[start + index * 2 + 1])
        default: return Int(bytes[start + (index * bits) >> 3]) >> (8 - bits - (index * bits) & 7) & (1 << bits - 1)
        }
    }

    func veil(across: Int, down: Int) -> PDFVeil? {
        let columns = (width + across - 1) / across, rows = (height + down - 1) / down
        guard let hold = budget.hold(columns * rows * 4) else { return nil }
        var sums = [Float](repeating: 0, count: columns * rows)
        let low = decode[0], step = (decode[1] - decode[0]) / Double(1 << bits - 1)
        let levels: [Float] = (0 ..< 1 << min(bits, 8)).map { Float(max(0, min(1, low + step * Double(bits == 16 ? $0 * 257 : $0)))) }
        for row in 0 ..< height {
            guard budget.spend(width, 2) else { return nil }
            let place = row / down * columns
            for column in 0 ..< width { sums[place + column / across] += levels[bits == 16 ? value(row, column, 0) >> 8 : value(row, column, 0)] }
        }
        for row in 0 ..< rows {
            let tall = Float(min(down, height - row * down))
            for column in 0 ..< columns { sums[row * columns + column] /= tall * Float(min(across, width - column * across)) }
        }
        return PDFVeil(width: columns, height: rows, values: sums, hold: hold)
    }

    func picture(across: Int, down: Int, mask: PDFVeil?, matte: PDFColor?, isSmooth: Bool) -> PDFPicture? {
        let columns = (width + across - 1) / across, rows = (height + down - 1) / down, isSmall = components == 1 && bits <= 8
        guard let hold = budget.hold(columns * rows * 4) else { return nil }
        let highest = Double(1 << bits - 1)
        let steps = (0 ..< components).map { part -> (low: Double, step: Double) in (decode[part * 2], (decode[part * 2 + 1] - decode[part * 2]) / highest) }
        let palette: [PDFColor] = isSmall ? (0 ..< 1 << bits).map { space.color([steps[0].low + steps[0].step * Double($0)]) * 255 } : []
        var isPlain = false
        if case .rgb = space.kind, bits == 8, decode == [0, 1, 0, 1, 0, 1] { isPlain = true }
        var known: [Int: PDFColor] = [:], lastKey = -1, last = PDFColor(), found = 0
        let weight = isSmall || isPlain ? 2 : 4 + components * 4, cost = space.cost
        var pixels = [UInt8](repeating: 255, count: columns * rows * 4), sums = [PDFColor](repeating: PDFColor(), count: columns), values = [Double](repeating: 0, count: components), raw = [Int](repeating: 0, count: components)
        for row in 0 ..< rows {
            for index in sums.indices { sums[index] = PDFColor() }
            for inner in row * down ..< min(height, (row + 1) * down) {
                guard budget.spend(width, weight), budget.spend(found, cost) else { return nil }
                found = 0
                let start = inner * line
                for column in 0 ..< width {
                    var color: PDFColor
                    if isSmall {
                        raw[0] = value(inner, column, 0)
                        color = palette[raw[0]]
                    } else if isPlain {
                        let place = start + column * 3
                        color = PDFColor(Float(bytes[place]), Float(bytes[place + 1]), Float(bytes[place + 2]), 255)
                        if key != nil { for index in 0 ..< 3 { raw[index] = Int(bytes[place + index]) } }
                    } else {
                        var mark = 0
                        for index in 0 ..< components {
                            raw[index] = value(inner, column, index)
                            mark = mark << 8 | (bits == 16 ? raw[index] >> 8 : raw[index])
                        }
                        if components <= 4, mark == lastKey {
                            color = last
                        } else if components <= 4, let same = known[mark] {
                            color = same
                        } else {
                            for index in 0 ..< components { values[index] = steps[index].low + steps[index].step * Double(raw[index]) }
                            color = space.color(values) * 255
                            found += 1
                            if known.count > 1 << 16 { known = [:] }
                            if components <= 4 { known[mark] = color }
                        }
                        (lastKey, last) = (mark, color)
                    }
                    if let key, (0 ..< components).allSatisfy({ raw[$0] >= key[$0 * 2] && raw[$0] <= key[$0 * 2 + 1] }) { color = PDFColor() }
                    sums[column / across] += color
                }
            }
            let tall = Float(min(height, (row + 1) * down) - row * down)
            for column in 0 ..< columns {
                let count = tall * Float(min(across, width - column * across)), place = (row * columns + column) * 4
                var color = sums[column] / count
                if color.w > 0, color.w < 255 { color = PDFColor(color.x, color.y, color.z, 0) * (255 / color.w) + PDFColor(0, 0, 0, color.w) }
                for channel in 0 ..< 4 { pixels[place + channel] = UInt8(max(0, min(255, color[channel] + 0.5))) }
            }
        }
        let picture = PDFPicture(width: columns, height: rows, pixels: pixels, hasAlpha: key != nil, isSmooth: isSmooth, hold: hold)
        return mask.map { picture.masked($0, matte, budget) } ?? picture
    }
}

private extension PDFPicture {
    func masked(_ mask: PDFVeil, _ matte: PDFColor?, _ budget: PDFBudget) -> PDFPicture? {
        let wide = max(width, mask.width), tall = max(height, mask.height)
        guard let size = PDFCheck.product(wide, tall, 4, most: PDFBudget.mostHeld), let hold = budget.hold(size), budget.spend(size, 2) else { return nil }
        var result = [UInt8](repeating: 0, count: wide * tall * 4)
        for row in 0 ..< tall {
            let source = row * height / tall * width, veil = row * mask.height / tall * mask.width
            for column in 0 ..< wide {
                let place = (row * wide + column) * 4, from = (source + column * width / wide) * 4
                let share = mask.values[veil + column * mask.width / wide]
                for channel in 0 ..< 3 {
                    var level = Float(pixels[from + channel])
                    if let matte, share > 0 { level = matte[channel] + (level - matte[channel]) / share }
                    result[place + channel] = UInt8(max(0, min(255, level + 0.5)))
                }
                result[place + 3] = UInt8(max(0, min(255, Float(pixels[from + 3]) * share + 0.5)))
            }
        }
        return PDFPicture(width: wide, height: tall, pixels: result, hasAlpha: true, isSmooth: isSmooth, hold: hold)
    }
}
