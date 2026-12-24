import Foundation

public struct CallVideoFrame: Equatable {
    public struct Plane: Equatable {
        public let width: Int
        public let height: Int

        public init(width: Int, height: Int) {
            self.width = width
            self.height = height
        }
    }

    public enum PixelLayout: Equatable {
        case bgra(Plane)
        case biPlanar(y: Plane, uv: Plane)
    }

    public struct MirrorDirection: OptionSet {
        public let rawValue: Int32

        public init(rawValue: Int32) {
            self.rawValue = rawValue
        }

        public static let horizontal = MirrorDirection(rawValue: 1 << 0)
        public static let vertical = MirrorDirection(rawValue: 1 << 1)
    }

    public let pixelLayout: PixelLayout
    public let rotationAngle: Float
    public let followsDeviceOrientation: Bool
    public let mirrorDirection: MirrorDirection
    public let sourceId: Int

    public init?(pixelLayout: PixelLayout, rotationAngle: Float = 0, followsDeviceOrientation: Bool = false, mirrorDirection: MirrorDirection = [], sourceId: Int = 0) {
        switch pixelLayout {
        case let .bgra(plane):
            guard plane.width > 0, plane.height > 0 else { return nil }
        case let .biPlanar(y, uv):
            guard y.width > 0, y.height > 0, uv.width <= y.width, uv.height <= y.height, uv.width >= y.width - y.width / 2, uv.height >= y.height - y.height / 2 else { return nil }
        }
        self.pixelLayout = pixelLayout
        self.rotationAngle = rotationAngle
        self.followsDeviceOrientation = followsDeviceOrientation
        self.mirrorDirection = mirrorDirection
        self.sourceId = sourceId
    }

    public init?(pixelLayout: PixelLayout, turns: Int, deviceTurns: Int?, horizontal: Bool, vertical: Bool) {
        let shown = deviceTurns ?? turns
        guard (0...3).contains(shown), (0...3).contains(turns) else { return nil }
        var mirror: MirrorDirection = []
        if horizontal { mirror.insert(.horizontal) }
        if vertical { mirror.insert(.vertical) }
        if !mirror.isEmpty && shown != turns { mirror = shown.isMultiple(of: 2) ? .horizontal : .vertical }
        self.init(pixelLayout: pixelLayout, rotationAngle: Float.pi * Float(shown) / 2,
                  followsDeviceOrientation: deviceTurns != nil, mirrorDirection: mirror, sourceId: mirror.isEmpty ? 0 : 1)
    }

    public var mirrorAxes: SIMD2<UInt32> {
        SIMD2(mirrorDirection.contains(.horizontal) ? 1 : 0, mirrorDirection.contains(.vertical) ? 1 : 0)
    }

    public var resolution: CGSize {
        switch pixelLayout {
        case let .bgra(plane), let .biPlanar(plane, _):
            return CGSize(width: CGFloat(plane.width), height: CGFloat(plane.height))
        }
    }
}

public extension CallVideoFrame {
    struct I420Layout {
        public let luma: Plane
        public let chroma: Plane

        public init?(width: Int, height: Int) {
            guard width > 0, height > 0, width < Int32.max, height <= Int32.max else { return nil }
            luma = Plane(width: width, height: height)
            chroma = Plane(width: width - width / 2, height: height - height / 2)
        }

        public func acceptsI420(y: (Int, Int), u: (Int, Int), v: (Int, Int)) -> Bool {
            luma.covers(count: y.0, stride: y.1) && chroma.covers(count: u.0, stride: u.1) && chroma.covers(count: v.0, stride: v.1)
        }

        public func acceptsNV12(strideY: Int, strideUV: Int) -> Bool {
            strideY >= luma.width && strideUV >= chroma.width * 2 && strideY <= Int32.max && strideUV <= Int32.max
        }
    }
}

public extension CallVideoFrame.Plane {
    func covers(count: Int, stride: Int) -> Bool {
        guard width > 0, height > 0, stride >= width, stride <= Int32.max, count >= width else { return false }
        return (count - width) / stride >= height - 1
    }
}
