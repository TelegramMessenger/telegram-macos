import Foundation

typealias PDFColor = SIMD4<Float>

final class PDFColorSpace {
    enum Kind {
        case gray, rgb, cmyk, lab([Double]), calibrated(gamma: [Double], matrix: [Double]), indexed(PDFColorSpace, [UInt8], highest: Int), tint(PDFColorSpace, PDFFunction, isNone: Bool), pattern(PDFColorSpace?)
    }

    static let gray = PDFColorSpace(.gray, 1), rgb = PDFColorSpace(.rgb, 3), cmyk = PDFColorSpace(.cmyk, 4), pattern = PDFColorSpace(.pattern(nil), 0)

    private static let inks: [SIMD3<Double>] = {
        let levels: [[Double]] = [[255, 255, 255], [0, 174, 239], [236, 0, 140], [46, 49, 146], [255, 242, 0], [0, 166, 81], [237, 28, 36], [54, 54, 57]]
        let inks = levels.map { SIMD3<Double>($0[0], $0[1], $0[2]) / 255 }, black = SIMD3<Double>(35, 31, 32) / 255
        return inks + inks.map { $0 * black }
    }()

    let kind: Kind
    let components: Int

    init(_ kind: Kind, _ components: Int) { (self.kind, self.components) = (kind, components) }

    static func read(_ object: PDFObject?, _ resources: [String: PDFObject], _ file: PDFFile, _ depth: Int = 0) -> PDFColorSpace? {
        guard depth < 8, file.budget.spend(256) else { return nil }
        let object = file.resolve(object)
        if let name = object.name {
            switch name {
            case "DeviceGray", "G", "CalGray": return .gray
            case "DeviceRGB", "RGB", "CalRGB": return .rgb
            case "DeviceCMYK", "CMYK": return .cmyk
            case "Pattern": return .pattern
            default:
                guard let named = file.dictionary(resources["ColorSpace"])?[name] else { return nil }
                return read(named, [:], file, depth + 1)
            }
        }
        guard case let .array(values) = object, let family = file.name(values.first) else { return nil }
        func inner(_ index: Int) -> PDFColorSpace? { values.count > index ? read(values[index], resources, file, depth + 1) : nil }
        switch family {
        case "ICCBased":
            guard let profile = file.stream(values.count > 1 ? values[1] : nil) else { return nil }
            if let other = read(profile.dictionary["Alternate"], resources, file, depth + 1), case .lab = other.kind { return other }
            switch file.integer(profile.dictionary["N"]) {
            case 1: return .gray
            case 3: return .rgb
            case 4: return .cmyk
            default: return nil
            }
        case "CalRGB", "CalGray":
            let settings = file.dictionary(values.count > 1 ? values[1] : nil) ?? [:], isGray = family == "CalGray"
            guard let white = file.numbers(settings["WhitePoint"]), white.count >= 3, white.allSatisfy({ $0 > 0 }) else { return isGray ? .gray : .rgb }
            if isGray { return PDFColorSpace(.calibrated(gamma: [file.number(settings["Gamma"]) ?? 1], matrix: []), 1) }
            let gamma = file.numbers(settings["Gamma"]).flatMap { $0.count >= 3 ? $0 : nil } ?? [1, 1, 1], matrix = file.numbers(settings["Matrix"]).flatMap { $0.count >= 9 ? $0 : nil } ?? [1, 0, 0, 0, 1, 0, 0, 0, 1]
            return PDFColorSpace(.calibrated(gamma: gamma, matrix: matrix.enumerated().map { $1 / white[$0 % 3] }), 3)
        case "Lab":
            let settings = file.dictionary(values.count > 1 ? values[1] : nil) ?? [:]
            let range = file.numbers(settings["Range"]).flatMap { $0.count >= 4 ? $0 : nil } ?? [-100, 100, -100, 100]
            return PDFColorSpace(.lab(range), 3)
        case "Indexed", "I":
            guard let base = inner(1), base.components > 0, values.count > 3, let highest = file.integer(values[2]) else { return nil }
            let table = file.stream(values[3]).flatMap { PDFFilters.data($0, file) } ?? file.resolve(values[3]).string ?? []
            return PDFColorSpace(.indexed(base, Array(table.prefix(256 * base.components)), highest: PDFCheck.nearest(Double(highest), 0 ... 255)), 1)
        case "Separation", "DeviceN":
            guard let base = inner(2), base.components > 0, values.count > 3, let function = PDFFunction.read(values[3], file) else { return nil }
            let names = file.array(values[1])?.compactMap(file.name) ?? [file.name(values[1]) ?? ""]
            guard (1 ... 32).contains(names.count), function.outputs >= base.components else { return nil }
            return PDFColorSpace(.tint(base, function, isNone: names.allSatisfy { $0 == "None" }), names.count)
        case "Pattern": return PDFColorSpace(.pattern(inner(1)), 0)
        default: return read(.name(family), resources, file, depth + 1)
        }
    }

    var cost: Int {
        switch kind {
        case .gray, .rgb, .pattern: return 8
        case .cmyk, .lab, .calibrated: return 48
        case let .indexed(base, _, _), let .tint(base, _, _): return 16 + base.cost
        }
    }

    var start: [Double] {
        switch kind {
        case .cmyk: return [0, 0, 0, 1]
        case .tint: return [Double](repeating: 1, count: components)
        default: return [Double](repeating: 0, count: components)
        }
    }

    func ranges(bits: Int) -> [Double] {
        switch kind {
        case let .lab(range): return [0, 100] + range[0 ..< 4]
        case .indexed: return [0, Double(1 << bits - 1)]
        default: return (0 ..< components).flatMap { _ in [0, 1] }
        }
    }

    func color(_ values: [Double]) -> PDFColor {
        func value(_ index: Int) -> Double { index < values.count ? max(0, min(1, values[index])) : 0 }
        switch kind {
        case .gray: return Self.color(value(0), value(0), value(0))
        case .rgb: return Self.color(value(0), value(1), value(2))
        case .cmyk: return Self.mixed(value(0), value(1), value(2), value(3))
        case let .lab(range):
            guard values.count >= 3 else { return Self.color(0, 0, 0) }
            let light = (values[0] + 16) / 116, first = max(range[0], min(range[1], values[1])), second = max(range[2], min(range[3], values[2]))
            func open(_ value: Double) -> Double { value >= 6.0 / 29 ? value * value * value : 108.0 / 841 * (value - 4.0 / 29) }
            let x = open(light + first / 500) * 0.9505, y = open(light), z = open(light - second / 200) * 1.089
            return Self.color(x: x, y: y, z: z)
        case let .calibrated(gamma, matrix):
            guard matrix.count == 9 else {
                let light = Self.close(pow(value(0), gamma[0]))
                return Self.color(light, light, light)
            }
            let red = pow(value(0), gamma[0]), green = pow(value(1), gamma[1]), blue = pow(value(2), gamma[2])
            func sum(_ row: Int) -> Double { red * matrix[row] + green * matrix[row + 3] + blue * matrix[row + 6] }
            return Self.color(x: sum(0) * 0.9505, y: sum(1), z: sum(2) * 1.089)
        case let .indexed(base, table, highest):
            let index = PDFCheck.nearest(values.first ?? 0, 0 ... highest), count = base.components, ranges = base.ranges(bits: 8)
            guard (index + 1) * count <= table.count else { return Self.color(0, 0, 0) }
            return base.color((0 ..< count).map { part -> Double in
                let low = ranges[part * 2], share = Double(table[index * count + part]) / 255
                return low + share * (ranges[part * 2 + 1] - low)
            })
        case let .tint(base, function, isNone): return isNone ? PDFColor(0, 0, 0, 0) : base.color(function(values))
        case .pattern: return Self.color(0, 0, 0)
        }
    }

    private static func close(_ value: Double) -> Double { value <= 0.0031308 ? 12.92 * max(0, value) : 1.055 * pow(value, 1 / 2.4) - 0.055 }

    private static func color(x: Double, y: Double, z: Double) -> PDFColor {
        let red = 3.2406 * x - 1.5372 * y - 0.4986 * z, green = -0.9689 * x + 1.8758 * y + 0.0415 * z, blue = 0.0557 * x - 0.204 * y + 1.057 * z
        return color(close(red), close(green), close(blue))
    }

    private static func color(_ red: Double, _ green: Double, _ blue: Double) -> PDFColor { PDFColor(Float(min(1, red)), Float(min(1, green)), Float(min(1, blue)), 1) }

    static func mixed(_ cyan: Double, _ magenta: Double, _ yellow: Double, _ black: Double) -> PDFColor {
        var sum = SIMD3<Double>(0, 0, 0)
        for (index, ink) in inks.enumerated() {
            var weight = index & 1 != 0 ? cyan : 1 - cyan
            weight *= index & 2 != 0 ? magenta : 1 - magenta
            weight *= index & 4 != 0 ? yellow : 1 - yellow
            weight *= index & 8 != 0 ? black : 1 - black
            sum += ink * weight
        }
        return color(sum.x, sum.y, sum.z)
    }
}
