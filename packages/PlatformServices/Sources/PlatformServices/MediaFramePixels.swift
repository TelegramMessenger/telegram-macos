import Foundation

struct MediaOrientation {
    let transform: AffineTransform
    let size: CGSize

    init(_ track: MediaTimeline) { self.init(track.transform, track.size) }

    init(_ t: AffineTransform, _ edges: CGSize) {
        let x = [0, t.m11 * edges.width], y = [0, t.m21 * edges.height]
        let u = [0, t.m12 * edges.width], v = [0, t.m22 * edges.height]
        let across = (min: min(x[0], x[1]) + min(y[0], y[1]), max: max(x[0], x[1]) + max(y[0], y[1]))
        let down = (min: min(u[0], u[1]) + min(v[0], v[1]), max: max(u[0], u[1]) + max(v[0], v[1]))
        size = CGSize(width: across.max - across.min, height: down.max - down.min)
        transform = AffineTransform(m11: t.m11, m12: -t.m12, m21: -t.m21, m22: t.m22,
                                    tX: t.m21 * edges.height - across.min, tY: size.height + down.min - t.m22 * edges.height)
    }

    var isIdentity: Bool { transform == AffineTransform() }

    static func upward(_ t: AffineTransform, _ edges: CGSize, in size: CGSize) -> AffineTransform {
        AffineTransform(m11: t.m11, m12: -t.m12, m21: -t.m21, m22: t.m22, tX: t.tX + t.m21 * edges.height, tY: size.height - t.tY - t.m22 * edges.height)
    }
}

struct MediaColorWeights {
    let red, green, blue: Double
    let luma, chroma: Double
    let base: Int

    init(_ look: PlatformVideoFrame.Look) {
        (red, blue) = look.matrix == .bt709 ? (0.2126, 0.0722) : (0.299, 0.114)
        green = 1 - red - blue
        (luma, chroma, base) = look.isFullRange ? (1, 1, 0) : (219.0 / 255, 224.0 / 255, 16)
    }

    static func fixed(_ value: Double) -> Int { Int((value * 65536).rounded()) }
}

extension PlatformVideoFrame {
    public var upright: PlatformVideoFrame? {
        let turn: AffineTransform, across = CGFloat(width), down = CGFloat(height)
        switch look.turn {
        case .none: return self
        case .quarter: turn = AffineTransform(m11: 0, m12: 1, m21: -1, m22: 0, tX: down, tY: 0)
        case .half: turn = AffineTransform(m11: -1, m12: 0, m21: 0, m22: -1, tX: across, tY: down)
        case .threeQuarters: turn = AffineTransform(m11: 0, m12: -1, m21: 1, m22: 0, tX: 0, tY: across)
        }
        guard let turned = turned(by: turn) ?? placed(by: turn, width: Int(displaySize.width), height: Int(displaySize.height)) else { return nil }
        return PlatformVideoFrame(width: turned.width, height: turned.height, look: Look(matrix: look.matrix, isFullRange: look.isFullRange), planes: turned.planes)
    }

    func turned(by transform: AffineTransform) -> PlatformVideoFrame? {
        let isUpright = transform.m12 == 0 && transform.m21 == 0
        let across = isUpright ? transform.m11 : transform.m21, down = isUpright ? transform.m22 : transform.m12
        guard abs(across) == 1, abs(down) == 1, isUpright || (transform.m11 == 0 && transform.m22 == 0) else { return nil }
        if isUpright, across > 0, down > 0 { return self }
        guard width.isMultiple(of: 2), height.isMultiple(of: 2) else { return nil }
        var result = [UInt8](repeating: 0, count: planes.count)
        let luma = width * height
        for (start, row, rows) in [(0, width, height), (luma, width / 2, height / 2), (luma + luma / 4, width / 2, height / 2)] {
            let edges = isUpright ? (row, rows) : (rows, row), steps = isUpright ? (1, row) : (row, 1)
            let step = across > 0 ? steps.0 : -steps.0, line = down > 0 ? steps.1 : -steps.1
            let first = start + (across > 0 ? 0 : (edges.0 - 1) * steps.0) + (down > 0 ? 0 : (edges.1 - 1) * steps.1)
            Self.copy(planes, from: first, step: step, line: line, to: &result, at: start, edges: edges)
        }
        return PlatformVideoFrame(width: isUpright ? width : height, height: isUpright ? height : width, look: look, planes: result)
    }

    private static func copy(_ source: [UInt8], from first: Int, step: Int, line: Int, to target: inout [UInt8], at start: Int, edges: (Int, Int)) {
        let tile = abs(step) == 1 ? edges.0 : 32
        for left in stride(from: 0, to: edges.0, by: tile) {
            let count = min(tile, edges.0 - left)
            for y in 0 ..< edges.1 {
                var index = first + y * line + left * step
                let place = start + y * edges.0 + left
                for output in place ..< place + count {
                    target[output] = source[index]
                    index &+= step
                }
            }
        }
    }

    var image: PlatformImage? { PlatformPixelBuffer(width: width, height: height, framePixels: pixels())?.image }

    public func pixels(blueFirst: Bool = false) -> [UInt8] {
        let weights = MediaColorWeights(look)
        let gain = MediaColorWeights.fixed(1 / weights.luma), base = weights.base
        let red = MediaColorWeights.fixed(2 * (1 - weights.red) / weights.chroma), blue = MediaColorWeights.fixed(2 * (1 - weights.blue) / weights.chroma)
        let greenRed = MediaColorWeights.fixed(2 * (1 - weights.red) * weights.red / weights.green / weights.chroma)
        let greenBlue = MediaColorWeights.fixed(2 * (1 - weights.blue) * weights.blue / weights.green / weights.chroma)
        let limits = (0 ..< 1024).map { UInt8(min(255, max(0, $0 - Self.limitsZero))) }
        let row = (width + 1) / 2, u = width * height, v = u + row * ((height + 1) / 2)
        var bytes = [UInt8](repeating: 255, count: width * height * 4)
        for y in 0 ..< height {
            Self.paint(planes, luma: y * width, blue: u + y / 2 * row, red: v + y / 2 * row, width: width, to: &bytes, limits,
                       light: (base, gain), tints: (red, greenRed, greenBlue, blue), places: blueFirst ? (2, 0) : (0, 2))
        }
        return bytes
    }

    private static let limitsZero = 320

    private static func paint(_ planes: [UInt8], luma: Int, blue: Int, red: Int, width: Int, to bytes: inout [UInt8], _ limits: [UInt8],
                              light: (base: Int, gain: Int), tints: (red: Int, greenRed: Int, greenBlue: Int, blue: Int), places: (red: Int, blue: Int)) {
        let half = 32768 + limitsZero << 16
        precondition(limits.count == 1024 && luma >= 0 && blue >= luma + width && red >= blue && red + (width + 1) / 2 <= planes.count && luma + width <= bytes.count / 4)
        for pair in 0 ..< (width + 1) / 2 {
            let cb = Int(planes[blue &+ pair]) &- 128, cr = Int(planes[red &+ pair]) &- 128
            let r = half &+ cr &* tints.red, g = half &- cr &* tints.greenRed &- cb &* tints.greenBlue, b = half &+ cb &* tints.blue
            @inline(__always)
            func put(_ x: Int) {
                let value = (Int(planes[x]) &- light.base) &* light.gain, place = x &* 4
                bytes[place &+ places.red] = limits[(value &+ r) >> 16 & 1023]
                bytes[place &+ 1] = limits[(value &+ g) >> 16 & 1023]
                bytes[place &+ places.blue] = limits[(value &+ b) >> 16 & 1023]
            }
            put(luma &+ pair &* 2)
            put(luma &+ min(pair &* 2 &+ 1, width &- 1))
        }
    }

    public init?(_ image: PlatformImage, look: Look = Look()) {
        if let buffer = image.storage as? PlatformPixelBuffer, let bytes = buffer.framePixels {
            self.init(width: image.width, height: image.height, look: look, pixels: bytes)
            return
        }
        guard let pixels = image.pixels?.converted(to: .sRGB) else { return nil }
        self.init(width: image.width, height: image.height, look: look, pixels: [UInt8](pixels.premultipliedRGBA))
    }

    public init?(width: Int, height: Int, look: Look = Look(), pixels bytes: [UInt8], blueFirst: Bool = false) {
        guard Self.bytes(width: width, height: height) > 0, bytes.count == width * height * 4 else { return nil }
        let weights = MediaColorWeights(look)
        let luma = [weights.red, weights.green, weights.blue].map { MediaColorWeights.fixed($0 * weights.luma) }
        let share = [weights.red, weights.green, weights.blue].map(MediaColorWeights.fixed)
        let across = MediaColorWeights.fixed(weights.chroma / 2 / (1 - weights.blue)), down = MediaColorWeights.fixed(weights.chroma / 2 / (1 - weights.red))
        let row = (width + 1) / 2, u = width * height, v = u + row * ((height + 1) / 2)
        var planes = [UInt8](repeating: 0, count: Self.bytes(width: width, height: height))
        for y in stride(from: 0, to: height, by: 2) {
            Self.split(bytes, y * width, min(y + 1, height - 1) * width, width: width, to: &planes, blue: u + y / 2 * row, red: v + y / 2 * row,
                       luma: (luma[0], luma[1], luma[2], weights.base), share: (share[0], share[1], share[2]), scales: (across, down), places: blueFirst ? (2, 0) : (0, 2))
        }
        self.init(width: width, height: height, look: look, planes: planes)
    }

    @inline(__always)
    private static func split(_ bytes: [UInt8], _ upper: Int, _ lower: Int, width: Int, to planes: inout [UInt8], blue: Int, red: Int,
                              luma: (Int, Int, Int, Int), share: (Int, Int, Int), scales: (Int, Int), places: (red: Int, blue: Int)) {
        func component(_ value: Int, _ gray: Int, _ scale: Int) -> UInt8 {
            let product = (value << 16 &- gray) &* scale
            return UInt8(truncatingIfNeeded: min(255, max(0, 128 &+ (product &+ 1 << 33 &+ product >> 63) >> 34)))
        }
        precondition(upper >= 0 && lower >= upper && lower + width <= bytes.count / 4 && blue >= lower + width && red >= blue && red + (width + 1) / 2 <= planes.count)
        for pair in 0 ..< (width + 1) / 2 {
            let x = pair &* 2, side = min(x &+ 1, width &- 1)
            var r = 0, g = 0, b = 0
            func add(_ place: Int) {
                let start = place &* 4, i = Int(bytes[start &+ places.red]), j = Int(bytes[start &+ 1]), k = Int(bytes[start &+ places.blue])
                planes[place] = UInt8(truncatingIfNeeded: min(255, luma.3 &+ (i &* luma.0 &+ j &* luma.1 &+ k &* luma.2 &+ 32768) >> 16))
                r &+= i
                g &+= j
                b &+= k
            }
            add(upper &+ x)
            add(upper &+ side)
            add(lower &+ x)
            add(lower &+ side)
            let gray = r &* share.0 &+ g &* share.1 &+ b &* share.2
            planes[blue &+ pair] = component(b, gray, scales.0)
            planes[red &+ pair] = component(r, gray, scales.1)
        }
    }
}
