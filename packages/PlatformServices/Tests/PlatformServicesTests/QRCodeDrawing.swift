import Foundation
@testable import PlatformServices

struct QRCodeDrawing {
    private static let masks: [(Int, Int) -> Bool] = [
        { ($0 + $1) % 2 == 0 }, { $1 % 2 == 0 }, { x, _ in x % 3 == 0 }, { ($0 + $1) % 3 == 0 }, { ($0 / 3 + $1 / 2) % 2 == 0 },
        { $0 * $1 % 2 + $0 * $1 % 3 == 0 }, { ($0 * $1 % 2 + $0 * $1 % 3) % 2 == 0 }, { (($0 + $1) % 2 + $0 * $1 % 3) % 2 == 0 },
    ]

    private static let versions: [Int: (centers: [Int], blocks: [(count: Int, checkLength: Int)])] = [
        1: ([], [(1, 10)]), 2: ([6, 18], [(1, 16)]), 3: ([6, 22], [(1, 26), (1, 15), (2, 22)]), 7: ([6, 22, 38], [(4, 18)]),
        8: ([6, 24, 42], [(4, 22), (2, 24), (6, 26), (6, 22)]), 12: ([6, 32, 58], [(8, 22)]),
        25: ([6, 32, 58, 84, 110], [(21, 28)]), 40: ([6, 30, 58, 86, 114, 142, 170], [(49, 28)]),
    ]

    let size: Int
    var modules: [Bool]

    init?(_ bytes: [UInt8], version: Int, level: Int, mask: Int) {
        guard let (centers, blocks) = Self.versions[version], blocks.indices.contains(level) else { return nil }
        let size = 17 + 4 * version, last = centers.last ?? 0
        var modules = [Bool](repeating: false, count: size * size), isFixed = modules
        func put(_ x: Int, _ y: Int, _ isDark: Bool) {
            guard min(x, y) >= 0, max(x, y) < size else { return }
            (modules[y * size + x], isFixed[y * size + x]) = (isDark, true)
        }
        func square(_ x: Int, _ y: Int, _ rings: [Bool]) {
            for row in 1 - rings.count ..< rings.count {
                for column in 1 - rings.count ..< rings.count { put(x + column, y + row, rings[max(abs(row), abs(column))]) }
            }
        }
        for place in 0 ..< size {
            put(6, place, place % 2 == 0)
            put(place, 6, place % 2 == 0)
        }
        for (x, y) in [(3, 3), (size - 4, 3), (3, size - 4)] { square(x, y, [true, true, false, true, false]) }
        for y in centers {
            for x in centers where ![[6, 6], [6, last], [last, 6]].contains([x, y]) { square(x, y, [true, false, true]) }
        }
        let format = Self.checked(level << 3 | mask, by: 0x537, length: 10) ^ 0x5412, number = Self.checked(version, by: 0x1F25, length: 12)
        for place in 0 ..< 15 {
            let bit = format >> place & 1 == 1
            if place < 8 {
                put(8, place < 6 ? place : place + 1, bit)
                put(size - 1 - place, 8, bit)
            } else {
                put(place == 8 ? 7 : 14 - place, 8, bit)
                put(8, size - 15 + place, bit)
            }
        }
        put(8, size - 8, true)
        for place in 0 ..< (version < 7 ? 0 : 18) {
            put(place / 3, size - 11 + place % 3, number >> place & 1 == 1)
            put(size - 11 + place % 3, place / 3, number >> place & 1 == 1)
        }
        let codewords = Self.codewords(bytes, version: version, count: isFixed.filter { !$0 }.count / 8, blocks: blocks[level])
        var place = 0
        for right in stride(from: size - 1, to: 0, by: -2).map({ $0 > 6 ? $0 : $0 - 1 }) {
            for step in 0 ..< size {
                let y = (right + 1) % 4 < 2 ? size - 1 - step : step
                for x in [right, right - 1] where !isFixed[y * size + x] {
                    let isSet = place / 8 < codewords.count && codewords[place / 8] >> (7 - place % 8) & 1 == 1
                    modules[y * size + x] = isSet != Self.masks[mask](x, y)
                    place += 1
                }
            }
        }
        (self.size, self.modules) = (size, modules)
    }

    private static func codewords(_ bytes: [UInt8], version: Int, count: Int, blocks: (count: Int, checkLength: Int)) -> [UInt8] {
        let fields = [(4, 4), (bytes.count, version < 10 ? 8 : 16)] + bytes.map { (Int($0), 8) } + [(0, 4)]
        let bits = fields.flatMap { value, length in (0 ..< length).reversed().map { value >> $0 & 1 } }
        let content = stride(from: 0, to: bits.count, by: 8).map { start in
            bits[start ..< start + 8].reduce(UInt8(0)) { $0 << 1 | UInt8($1) }
        }
        let padding = count - blocks.count * blocks.checkLength - content.count
        var rest = (content + (0 ..< padding).map { $0 % 2 == 0 ? 0xEC : 0x11 })[...]
        let data = (0 ..< blocks.count).map { index -> [UInt8] in
            let part = rest.prefix((count + index) / blocks.count - blocks.checkLength)
            rest = rest.dropFirst(part.count)
            return Array(part)
        }
        var result: [UInt8] = []
        for parts in [data, data.map { check($0, length: blocks.checkLength) }] {
            for index in 0 ..< (parts.map(\.count).max() ?? 0) { result += parts.compactMap { index < $0.count ? $0[index] : nil } }
        }
        return result
    }

    private static func check(_ data: [UInt8], length: Int) -> [UInt8] {
        var divisor = [Int](repeating: 0, count: length - 1) + [1], root = 1, rest = [Int](repeating: 0, count: length)
        for _ in 0 ..< length {
            divisor = divisor.indices.map { product(divisor[$0], root) ^ ($0 + 1 < length ? divisor[$0 + 1] : 0) }
            root = product(root, 2)
        }
        for value in data {
            let factor = Int(value) ^ rest[0]
            rest = rest.indices.map { ($0 + 1 < length ? rest[$0 + 1] : 0) ^ product(divisor[$0], factor) }
        }
        return rest.map { UInt8($0) }
    }

    private static func product(_ a: Int, _ b: Int) -> Int {
        var result = 0
        for place in (0 ..< 8).reversed() { result = (result << 1) ^ ((result >> 7) * 0x11D) ^ ((b >> place & 1) * a) }
        return result
    }

    private static func checked(_ value: Int, by generator: Int, length: Int) -> Int {
        var rest = value
        for _ in 0 ..< length { rest = (rest << 1) ^ ((rest >> (length - 1)) * generator) }
        return value << length | rest
    }
}

struct QRCodePose {
    private let center: SIMD2<Double>
    private let across: SIMD2<Double>
    private let down: SIMD2<Double>
    private let height: Double
    private let slope: Double

    init(center: SIMD2<Double> = SIMD2(120, 120), module: Double = 4, turn: Double = 0, tilt: Double = 0, distance: Double = 100, isMirrored: Bool = false) {
        let turn = turn * .pi / 180, tilt = tilt * .pi / 180
        self.center = center
        across = SIMD2(cos(turn), sin(turn)) * (isMirrored ? -module : module)
        down = SIMD2(-sin(turn), cos(turn)) * module
        (height, slope) = (cos(tilt), sin(tilt) / (module * distance))
    }

    func place(_ x: Double, _ y: Double) -> SIMD2<Double> {
        let flat = across * x + down * y
        return center + SIMD2(flat.x, flat.y * height) / (1 + flat.y * slope)
    }

    func module(at place: SIMD2<Double>) -> SIMD2<Double> {
        let offset = place - center, y = offset.y / (height - offset.y * slope), flat = SIMD2(offset.x * (1 + y * slope), y)
        return SIMD2((flat * across).sum(), (flat * down).sum()) / (down * down).sum()
    }
}

struct QRCodePainting {
    let width: Int
    let height: Int
    var gray: [Double]

    init(width: Int = 240, height: Int = 240, ground: Double = 220) {
        (self.width, self.height, gray) = (width, height, [Double](repeating: ground, count: width * height))
    }

    mutating func add(_ code: QRCodeDrawing, _ pose: QRCodePose = QRCodePose(), dark: Double = 30, light: Double = 220, softness: Double = 1, bend: Double = 0) {
        let half = Double(code.size) / 2, side = softness > 1 ? 5 : 3, corners = [pose.place(-half, -half), pose.place(half, -half), pose.place(-half, half), pose.place(half, half)]
        let low = corners.reduce(corners[0]) { pointwiseMin($0, $1) } - 9, high = corners.reduce(corners[0]) { pointwiseMax($0, $1) } + 9
        for y in max(0, Int(low.y)) ..< min(height, Int(high.y)) {
            for x in max(0, Int(low.x)) ..< min(width, Int(high.x)) {
                let ground = gray[y * width + x], middle = SIMD2(Double(x), Double(y)) + 0.5
                var sum = 0.0
                for sample in 0 ..< side * side {
                    var module = pose.module(at: middle + (SIMD2(Double(sample % side), Double(sample / side)) * 2 + 1 - Double(side)) * softness / Double(side * 2))
                    if bend > 0 { module.x = asin(min(max(-1, module.x / half * sin(bend)), 1)) / bend * half }
                    module += half
                    let isInside = min(module.x, module.y) >= 0 && max(module.x, module.y) < Double(code.size)
                    sum += !isInside ? ground : code.modules[Int(module.y) * code.size + Int(module.x)] ? dark : light
                }
                gray[y * width + x] = sum / Double(side * side)
            }
        }
    }

    func image(noise: Int = 0) -> PlatformImage? {
        var random = QRCodeRandom()
        return Self.image(width, height, gray.flatMap { value -> [UInt8] in
            let value = UInt8(min(max(0, value + Double(random.next(2 * noise + 1) - noise)), 255))
            return [value, value, value, 255]
        })
    }

    static func image(_ width: Int, _ height: Int, _ rgba: [UInt8]) -> PlatformImage? {
        PlatformImage(width: width, height: height, pixels: PlatformPixels(premultipliedRGBA: Data(rgba), colorSpace: .sRGB))
    }
}

struct QRCodeRandom {
    private var state: UInt64 = 0x9E37_79B9_7F4A_7C15

    mutating func next(_ limit: Int) -> Int {
        state ^= state << 13
        state ^= state >> 7
        state ^= state << 17
        return Int(state >> 33) % limit
    }
}
