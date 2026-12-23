import Foundation

struct UniqueGiftPatternRng {
    private var seed: Float

    init(seed0: UInt, seed1: UInt, seed2: UInt) {
        let s0 = UInt32(truncatingIfNeeded: seed0) &* 1099087573
        let s1 = UInt32(truncatingIfNeeded: seed1) &* 1099087573
        let s2 = UInt32(truncatingIfNeeded: seed2) &* 1099087573
        let mixed = Self.mix(Self.mix(Self.mix(s0) ^ s1) ^ s2)
        self.seed = Float(mixed) * 2.3283064365387e-10
    }

    mutating func next() -> Float {
        let hashed = UInt32(self.seed * Float(1099087573 as UInt32))
        let previous = self.seed
        self.seed = Float(Self.mix(hashed)) * 2.3283064365387e-10
        return previous
    }

    private static func tausStep(_ z: UInt32, _ s1: UInt32, _ s2: UInt32, _ s3: UInt32, _ mask: UInt32) -> UInt32 {
        let b = ((z &<< s1) ^ z) &>> s2
        return ((z & mask) &<< s3) ^ b
    }

    private static func mix(_ value: UInt32) -> UInt32 {
        let z1 = tausStep(value, 13, 19, 12, 429496729)
        let z2 = tausStep(value, 2, 25, 4, 4294967288)
        let z3 = tausStep(value, 3, 11, 17, 429496280)
        let z4 = value &* 1664525 &+ 1013904223
        return z1 ^ z2 ^ z3 ^ z4
    }
}

public struct UniqueGiftColors: Hashable {
    public let center: UInt32
    public let edge: UInt32
    public let pattern: UInt32

    private init(rawCenter: UInt32, edge: UInt32, pattern: UInt32) {
        self.center = rawCenter & 0xffffff
        self.edge = edge & 0xffffff
        self.pattern = pattern & 0xffffff
    }

    public func mapped(_ transform: (UInt32) -> UInt32) -> UniqueGiftColors {
        return UniqueGiftColors(rawCenter: transform(center), edge: transform(edge), pattern: transform(pattern))
    }

    public init(center: Int32, edge: Int32, pattern: Int32) {
        self.center = UInt32(bitPattern: center) & 0xffffff
        self.edge = UInt32(bitPattern: edge) & 0xffffff
        self.pattern = UInt32(bitPattern: pattern) & 0xffffff
    }

    public init(centerRGB: UInt32, edgeRGB: UInt32, patternRGB: UInt32) {
        self.center = centerRGB & 0xffffff
        self.edge = edgeRGB & 0xffffff
        self.pattern = patternRGB & 0xffffff
    }
}

public struct UniqueGiftEllipse: Equatable {
    public let center: CGPoint
    public let radii: CGSize

    public static func == (lhs: UniqueGiftEllipse, rhs: UniqueGiftEllipse) -> Bool {
        return lhs.center.coordinates == rhs.center.coordinates && lhs.radii.lengths == rhs.radii.lengths
    }
}

public struct UniqueGiftPatternItem: Equatable {
    public let frame: CGRect
    public let alpha: CGFloat

    public static func == (lhs: UniqueGiftPatternItem, rhs: UniqueGiftPatternItem) -> Bool {
        return lhs.frame.edges == rhs.frame.edges && lhs.alpha == rhs.alpha
    }
}

extension CGPoint {
    var coordinates: [CGFloat] {
        return [self.x, self.y]
    }
}

extension CGSize {
    var lengths: [CGFloat] {
        return [self.width, self.height]
    }

    var isDrawable: Bool {
        return self.width > 0.0 && self.height > 0.0
    }
}

extension CGRect {
    var edges: [CGFloat] {
        return self.origin.coordinates + self.size.lengths
    }

    init(left: CGFloat, top: CGFloat, width: CGFloat, height: CGFloat) {
        self.init(origin: CGPoint(x: left, y: top), size: CGSize(width: width, height: height))
    }

    var left: CGFloat { return self.origin.x }
    var top: CGFloat { return self.origin.y }
    var right: CGFloat { return self.origin.x + self.size.width }
    var bottom: CGFloat { return self.origin.y + self.size.height }

    func overlap(with other: CGRect) -> CGRect {
        let origin = CGPoint(x: max(self.left, other.left), y: max(self.top, other.top))
        return CGRect(left: origin.x, top: origin.y, width: max(0.0, min(self.right, other.right) - origin.x), height: max(0.0, min(self.bottom, other.bottom) - origin.y))
    }
}

public struct UniqueGiftBackgroundGeometry: Hashable {
    public enum Gradient {
        case gift
        case profile(center: CGPoint)
    }

    public enum PatternDensity: Hashable {
        case small
        case compact
        case regular

        public static func forWidth(_ width: CGFloat) -> PatternDensity {
            if width <= 60.0 {
                return .small
            } else if width < 150.0 {
                return .compact
            } else {
                return .regular
            }
        }
    }

    public static let patternTintWidth: CGFloat = 380.0
    public static let patternTintAlpha: CGFloat = 0.6
    public static let patternGlyphAlpha: CGFloat = 0.8

    public var size: CGSize
    public var patternCenter: CGPoint
    public var defaultHeight: CGFloat
    public var avatarSize: CGFloat
    public var topExtension: CGFloat
    public var gradientOnTop: Bool
    public var patternIconScale: CGFloat
    public var gradient: Gradient
    public var cornerRadius: CGFloat
    public var patternDensity: PatternDensity
    public var patternOnly = false

    public init(size: CGSize, patternCenter: CGPoint, defaultHeight: CGFloat, avatarSize: CGFloat = 100.0, topExtension: CGFloat = 0.0, gradientOnTop: Bool = false, patternIconScale: CGFloat = 1.0, gradient: Gradient = .gift, cornerRadius: CGFloat = 0.0, patternDensity: PatternDensity? = nil) {
        self.size = size
        self.patternCenter = patternCenter
        self.defaultHeight = defaultHeight
        self.avatarSize = avatarSize
        self.topExtension = topExtension
        self.gradientOnTop = gradientOnTop
        self.patternIconScale = patternIconScale
        self.gradient = gradient
        self.cornerRadius = cornerRadius
        self.patternDensity = patternDensity ?? .forWidth(size.width)
    }

    private var gradientCenter: CGPoint? {
        guard case let .profile(center) = self.gradient else { return nil }
        return center
    }

    public static func == (lhs: UniqueGiftBackgroundGeometry, rhs: UniqueGiftBackgroundGeometry) -> Bool {
        return lhs.size.width == rhs.size.width && lhs.size.height == rhs.size.height
            && lhs.patternCenter.x == rhs.patternCenter.x && lhs.patternCenter.y == rhs.patternCenter.y
            && lhs.gradientCenter?.x == rhs.gradientCenter?.x && lhs.gradientCenter?.y == rhs.gradientCenter?.y
            && lhs.defaultHeight == rhs.defaultHeight && lhs.avatarSize == rhs.avatarSize && lhs.topExtension == rhs.topExtension
            && lhs.patternIconScale == rhs.patternIconScale && lhs.cornerRadius == rhs.cornerRadius
            && lhs.gradientOnTop == rhs.gradientOnTop && lhs.patternDensity == rhs.patternDensity && lhs.patternOnly == rhs.patternOnly
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(self.size.width)
        hasher.combine(self.size.height)
        hasher.combine(self.patternCenter.x)
        hasher.combine(self.patternCenter.y)
        hasher.combine(self.gradientCenter?.y)
        hasher.combine(self.cornerRadius)
        hasher.combine(self.patternOnly)
    }

    public static func item(size: CGSize, giftCenterY: CGFloat, cornerRadius: CGFloat, patternOnly: Bool = false) -> UniqueGiftBackgroundGeometry {
        var geometry = UniqueGiftBackgroundGeometry(size: size, patternCenter: CGPoint(x: size.width / 2.0, y: giftCenterY), defaultHeight: size.height, cornerRadius: cornerRadius, patternDensity: size.width <= 60.0 ? .small : .compact)
        geometry.patternOnly = patternOnly
        return geometry
    }

    public static func header(size: CGSize, patternCenterY: CGFloat = 104.0, topExtension: CGFloat = 0.0) -> UniqueGiftBackgroundGeometry {
        return UniqueGiftBackgroundGeometry(size: size, patternCenter: CGPoint(x: size.width / 2.0, y: patternCenterY + topExtension), defaultHeight: 300.0, topExtension: topExtension, gradientOnTop: true)
    }

    public static func message(size: CGSize, patternCenterY: CGFloat = 104.0, cornerRadius: CGFloat) -> UniqueGiftBackgroundGeometry {
        return UniqueGiftBackgroundGeometry(size: size, patternCenter: CGPoint(x: size.width / 2.0, y: patternCenterY), defaultHeight: size.height, cornerRadius: cornerRadius)
    }

    public static func profile(size: CGSize, avatarCenter: CGPoint, avatarSize: CGFloat, defaultHeight: CGFloat, gradientCenter: CGPoint) -> UniqueGiftBackgroundGeometry {
        return UniqueGiftBackgroundGeometry(size: size, patternCenter: avatarCenter, defaultHeight: defaultHeight, avatarSize: avatarSize, gradient: .profile(center: gradientCenter))
    }

    public var gradientFrame: CGRect {
        let gradientHeight = self.defaultHeight + self.topExtension
        let gradientWidth: CGFloat
        switch self.gradient {
        case .gift:
            gradientWidth = self.defaultHeight
        case .profile:
            gradientWidth = self.size.width
        }
        return CGRect(left: (self.size.width - gradientWidth) / 2.0, top: self.gradientOnTop ? 0.0 : self.size.height - gradientHeight, width: gradientWidth, height: gradientHeight)
    }

    public var gradientEllipse: UniqueGiftEllipse {
        let frame = self.gradientFrame
        let start: CGPoint
        switch self.gradient {
        case .gift:
            start = CGPoint(x: 0.5, y: frame.size.height > 0.0 ? self.patternCenter.y / frame.size.height : 0.5)
        case let .profile(center):
            start = center
        }
        return UniqueGiftEllipse(center: CGPoint(x: frame.left + start.x * frame.size.width, y: frame.top + start.y * frame.size.height), radii: CGSize(width: abs(1.0 - start.x) * frame.size.width, height: abs(1.0 - start.y) * frame.size.height))
    }

    public var patternTintFrame: CGRect {
        let height = floor(self.defaultHeight)
        return CGRect(left: self.patternCenter.x - UniqueGiftBackgroundGeometry.patternTintWidth / 2.0, top: self.patternCenter.y - height / 2.0, width: UniqueGiftBackgroundGeometry.patternTintWidth, height: height)
    }

    public func patternItems() -> [UniqueGiftPatternItem] {
        var baseDistance = self.avatarSize / 2.0 + 22.0
        var baseRowDistance: CGFloat = 28.0
        var baseItemSize: CGFloat = 26.0 * self.patternIconScale
        switch self.patternDensity {
        case .small:
            baseDistance *= 0.35
            baseRowDistance *= 0.3
            baseItemSize *= 0.4
        case .compact:
            baseDistance *= 0.6
            baseRowDistance *= 0.6
            baseItemSize *= 0.83
        case .regular:
            break
        }

        var random = UniqueGiftPatternRng(seed0: 123, seed1: 0, seed2: 0)
        let rows = 5
        let countPerRow = 7
        let angleSpan = CGFloat.pi * 2.0 / CGFloat(countPerRow - 1)
        var items: [UniqueGiftPatternItem] = []
        items.reserveCapacity(rows * (countPerRow - 1))
        for row in 0 ..< rows {
            for i in 0 ..< countPerRow - 1 {
                let distance = baseDistance + CGFloat(row) * baseRowDistance
                var angle = -CGFloat.pi * 0.5 + CGFloat(i) * angleSpan
                if row % 2 != 0 {
                    angle += angleSpan * 0.5
                }
                let position = CGPoint(x: self.patternCenter.x + cos(angle) * distance, y: self.patternCenter.y + sin(angle) * distance)
                let scale = 0.7 + CGFloat(random.next()) * (1.0 - 0.7)
                let itemSize = floor(baseItemSize * scale)
                items.append(UniqueGiftPatternItem(frame: CGRect(left: position.x - itemSize / 2.0, top: position.y - itemSize / 2.0, width: itemSize, height: itemSize), alpha: UniqueGiftBackgroundGeometry.patternGlyphAlpha))
            }
        }
        return items
    }
}
