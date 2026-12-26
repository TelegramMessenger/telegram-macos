import Foundation

struct PDFShading {
    private enum Kind {
        case plain(PDFMatrix, [Double])
        case line([Double], domain: [Double], extend: (Bool, Bool))
        case rings([Double], domain: [Double], extend: (Bool, Bool))
        case mesh([Triangle])
    }

    private struct Triangle { let first: PDFPoint, second: PDFPoint, third: PDFPoint, colors: (PDFColor, PDFColor, PDFColor) }

    private static let mostTriangles = 1 << 19

    let background: PDFColor?, box: PDFBox?
    private let kind: Kind
    private let space: PDFColorSpace, function: PDFFunction?, budget: PDFBudget

    init?(_ object: PDFObject?, _ resources: [String: PDFObject], _ file: PDFFile) {
        guard let values = file.dictionary(object), let space = PDFColorSpace.read(values["ColorSpace"], resources, file), space.components > 0 else { return nil }
        (self.space, budget) = (space, file.budget)
        function = values["Function"].flatMap { PDFFunction.read($0, file) }
        background = file.numbers(values["Background"]).map(space.color)
        box = file.box(values["BBox"])
        let places = file.numbers(values["Coords"]) ?? [], ends = file.array(values["Extend"])?.map { file.resolve($0).flag ?? false } ?? [], extend = ends.count > 1 ? (ends[0], ends[1]) : (false, false)
        let domain = file.numbers(values["Domain"]) ?? [0, 1]
        switch file.integer(values["ShadingType"]) {
        case 1:
            guard function != nil else { return nil }
            kind = .plain(file.matrix(values["Matrix"]), domain.count >= 4 ? domain : [0, 1, 0, 1])
        case 2:
            guard function != nil, places.count >= 4, domain.count >= 2 else { return nil }
            kind = .line(places, domain: domain, extend: extend)
        case 3:
            guard function != nil, places.count >= 6, domain.count >= 2 else { return nil }
            kind = .rings(places, domain: domain, extend: extend)
        case let type? where (4 ... 7).contains(type):
            guard let stream = file.stream(object), let bytes = PDFFilters.data(stream, file), let mesh = Self.mesh(type, bytes, values, file, space, function) else { return nil }
            kind = .mesh(mesh)
        default: return nil
        }
    }

    private static func color(_ values: [Double], _ space: PDFColorSpace, _ function: PDFFunction?) -> PDFColor { space.color(function.map { $0(values) } ?? values) }

    func paint(_ matrix: PDFMatrix, width: Int, height: Int) -> ((Double, Double) -> PDFColor)? {
        guard let box else { return open(matrix, width: width, height: height) }
        guard let back = matrix.inverse, let paint = open(matrix, width: width, height: height) else { return nil }
        return { x, y in
            let point = back(PDFPoint(x, y))
            return point.x >= box.left && point.x <= box.right && point.y >= box.bottom && point.y <= box.top ? paint(x, y) : PDFColor()
        }
    }

    private func open(_ matrix: PDFMatrix, width: Int, height: Int) -> ((Double, Double) -> PDFColor)? {
        let clear = background ?? PDFColor()
        guard let back = matrix.inverse else { return nil }
        func table(_ domain: [Double]) -> [PDFColor] { (0 ... 255).map { Self.color([domain[0] + (domain[1] - domain[0]) * Double($0) / 255], space, function) } }
        switch kind {
        case let .plain(inner, domain):
            guard let place = inner.inverse else { return nil }
            let space = space, function = function
            return { x, y in
                let point = place(back(PDFPoint(x, y)))
                guard point.x >= domain[0], point.x <= domain[1], point.y >= domain[2], point.y <= domain[3] else { return clear }
                return Self.color([point.x, point.y], space, function)
            }
        case let .line(places, domain, extend):
            let colors = table(domain), start = PDFPoint(places[0], places[1]), way = PDFPoint(places[2], places[3]) - start, size = way.x * way.x + way.y * way.y
            guard size > 0 else { return { _, _ in clear } }
            return { x, y in
                let step = back(PDFPoint(x, y)) - start, share = (step.x * way.x + step.y * way.y) / size
                if share < 0 && !extend.0 || share > 1 && !extend.1 { return clear }
                return colors[PDFCheck.nearest(share * 255 + 0.5, 0 ... 255)]
            }
        case let .rings(places, domain, extend):
            let colors = table(domain), start = PDFPoint(places[0], places[1]), way = PDFPoint(places[3], places[4]) - start, first = places[2], grow = places[5] - places[2]
            let a = way.x * way.x + way.y * way.y - grow * grow
            return { x, y in
                let step = back(PDFPoint(x, y)) - start, b = step.x * way.x + step.y * way.y + first * grow, c = step.x * step.x + step.y * step.y - first * first
                var shares: [Double] = []
                if abs(a) < 1e-9 {
                    if b != 0 { shares = [c / (2 * b)] }
                } else {
                    let root = b * b - a * c
                    guard root >= 0 else { return clear }
                    let side = root.squareRoot()
                    shares = [(b + side) / a, (b - side) / a].sorted(by: >)
                }
                for share in shares where first + share * grow >= 0 && (share >= 0 || extend.0) && (share <= 1 || extend.1) { return colors[PDFCheck.nearest(share * 255 + 0.5, 0 ... 255)] }
                return clear
            }
        case let .mesh(triangles):
            guard let hold = budget.hold(width * height * 16), budget.spend(width, height) else { return nil }
            var pixels = [PDFColor](repeating: clear, count: width * height)
            for triangle in triangles {
                let points = [matrix(triangle.first), matrix(triangle.second), matrix(triangle.third)]
                let area = (points[1].x - points[0].x) * (points[2].y - points[0].y) - (points[2].x - points[0].x) * (points[1].y - points[0].y)
                guard area != 0, area.isFinite else { continue }
                func side(_ value: Double, _ limit: Int) -> Int { PDFCheck.nearest(value, 0 ... limit) }
                let left = side((points.map(\.x).min() ?? 0).rounded(.down), width), right = side((points.map(\.x).max() ?? 0).rounded(.up), width)
                let top = side((points.map(\.y).min() ?? 0).rounded(.down), height), bottom = side((points.map(\.y).max() ?? 0).rounded(.up), height)
                guard budget.spend(max(0, right - left) * max(0, bottom - top) + 32, 4) else { return nil }
                for y in top ..< max(top, bottom) {
                    for x in left ..< max(left, right) {
                        let place = PDFPoint(Double(x) + 0.5, Double(y) + 0.5)
                        let second = ((place.x - points[0].x) * (points[2].y - points[0].y) - (points[2].x - points[0].x) * (place.y - points[0].y)) / area
                        let third = ((points[1].x - points[0].x) * (place.y - points[0].y) - (place.x - points[0].x) * (points[1].y - points[0].y)) / area
                        guard second >= -0.001, third >= -0.001, second + third <= 1.001 else { continue }
                        var color = triangle.colors.0 * Float(1 - second - third) + triangle.colors.1 * Float(second) + triangle.colors.2 * Float(third)
                        color.w = 1
                        pixels[y * width + x] = color
                    }
                }
            }
            let sheet = PDFSheet(pixels, hold)
            return { x, y in
                let column = Int(x), row = Int(y)
                return column >= 0 && row >= 0 && column < width && row < height ? sheet.values[row * width + column] : clear
            }
        }
    }

    private static func mesh(_ type: Int, _ bytes: [UInt8], _ values: [String: PDFObject], _ file: PDFFile, _ space: PDFColorSpace, _ function: PDFFunction?) -> [Triangle]? {
        guard let coordinate = file.integer(values["BitsPerCoordinate"]), [1, 2, 4, 8, 12, 16, 24, 32].contains(coordinate), let component = file.integer(values["BitsPerComponent"]), [1, 2, 4, 8, 12, 16].contains(component),
              let decode = file.numbers(values["Decode"]) else { return nil }
        let flag = type == 5 ? 0 : file.integer(values["BitsPerFlag"]) ?? 8, count = function == nil ? space.components : 1
        guard [0, 2, 4, 8].contains(flag), decode.count >= 4 + count * 2 else { return nil }
        var at = 0, triangles: [Triangle] = []
        let end = bytes.count * 8
        func number(_ bits: Int, _ index: Int) -> Double {
            defer { at += bits }
            return decode[index * 2] + Double(PDFFunction.bits(bytes, at, bits)) / Double(1 << bits - 1) * (decode[index * 2 + 1] - decode[index * 2])
        }
        func point() -> PDFPoint {
            let x = number(coordinate, 0)
            return PDFPoint(x, number(coordinate, 1))
        }
        func shade() -> PDFColor { color((0 ..< count).map { number(component, 2 + $0) }, space, function) }
        func mark() -> Int {
            defer { at += flag }
            return PDFFunction.bits(bytes, at, flag) & 3
        }
        typealias Corner = (place: PDFPoint, color: PDFColor)
        func add(_ first: Corner, _ second: Corner, _ third: Corner) {
            guard file.budget.spend(128) else { return }
            triangles.append(Triangle(first: first.place, second: second.place, third: third.place, colors: (first.color, second.color, third.color)))
        }
        guard file.budget.spend(bytes.count, 4) else { return nil }
        if type < 6 {
            let size = flag + coordinate * 2 + component * count
            var corners: [Corner] = [], columns = 0
            if type == 5 {
                guard let across = file.integer(values["VerticesPerRow"]), across >= 2, across < 1 << 16 else { return nil }
                columns = across
            }
            while at + size <= end, triangles.count < mostTriangles, corners.count < mostTriangles, !file.budget.isSpent {
                let kind = type == 4 ? mark() : 0, place = point(), corner = (place, shade())
                at = (at + 7) / 8 * 8
                if type == 5 {
                    corners.append(corner)
                } else {
                    if kind == 0 || corners.count < 3 {
                        if corners.count == 3 { corners = [] }
                        corners.append(corner)
                    } else {
                        corners = kind == 1 ? [corners[1], corners[2], corner] : [corners[0], corners[2], corner]
                    }
                    if corners.count == 3 { add(corners[0], corners[1], corners[2]) }
                }
            }
            if type == 5 {
                for row in 0 ..< max(0, corners.count / columns - 1) {
                    for column in 0 ..< columns - 1 {
                        let place = row * columns + column
                        add(corners[place], corners[place + 1], corners[place + columns])
                        add(corners[place + 1], corners[place + columns], corners[place + columns + 1])
                    }
                }
            }
            return triangles
        }
        var points: [PDFPoint] = [], colors: [PDFColor] = []
        let total = type == 6 ? 12 : 16
        while at + flag < end, triangles.count < mostTriangles, !file.budget.isSpent {
            let kind = mark(), known = kind == 0 || points.isEmpty ? 0 : 4
            guard at + (total - known) * coordinate * 2 + (known == 0 ? 4 : 2) * component * count <= end else { break }
            if known > 0 {
                points = (0 ..< 4).map { points[(kind * 3 + $0) % 12] }
                colors = [colors[kind], colors[(kind + 1) % 4]]
            } else {
                (points, colors) = ([], [])
            }
            while points.count < total { points.append(point()) }
            while colors.count < 4 { colors.append(shade()) }
            at = (at + 7) / 8 * 8
            let p = points
            var grid = [[p[0], p[11], p[10], p[9]], [p[1], PDFPoint(), PDFPoint(), p[8]], [p[2], PDFPoint(), PDFPoint(), p[7]], [p[3], p[4], p[5], p[6]]]
            if type == 7 {
                (grid[1][1], grid[2][1], grid[2][2], grid[1][2]) = (p[12], p[13], p[14], p[15])
            } else {
                for (row, column) in [(1, 1), (1, 2), (2, 1), (2, 2)] {
                    let near = row == 1 ? 0 : 3, side = column == 1 ? 0 : 3, far = 3 - near, other = 3 - side
                    var sum: PDFPoint = (grid[near][column] + grid[row][side]) * 6
                    sum -= grid[near][side] * 4
                    sum -= (grid[near][other] + grid[far][side]) * 2
                    sum += (grid[far][column] + grid[row][other]) * 3
                    sum -= grid[far][other]
                    grid[row][column] = sum / 9
                }
            }
            let parts = 10
            func weights(_ t: Double) -> [Double] {
                let s = 1 - t
                return [s * s * s, 3 * t * s * s, 3 * t * t * s, t * t * t]
            }
            let steps = (0 ... parts).map { weights(Double($0) / Double(parts)) }
            var corners: [Corner] = []
            for u in 0 ... parts {
                for v in 0 ... parts {
                    var place = PDFPoint()
                    for i in 0 ..< 4 { for j in 0 ..< 4 { place += grid[i][j] * (steps[u][i] * steps[v][j]) } }
                    let across = Float(u) / Float(parts), up = Float(v) / Float(parts)
                    let near = colors[0] * (1 - across) + colors[1] * across, far = colors[3] * (1 - across) + colors[2] * across
                    corners.append((place, near * (1 - up) + far * up))
                }
            }
            for u in 0 ..< parts {
                for v in 0 ..< parts {
                    let place = u * (parts + 1) + v
                    add(corners[place], corners[place + 1], corners[place + parts + 1])
                    add(corners[place + 1], corners[place + parts + 1], corners[place + parts + 2])
                }
            }
        }
        return triangles
    }
}
