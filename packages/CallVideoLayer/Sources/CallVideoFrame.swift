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

    public var resolution: CGSize {
        switch pixelLayout {
        case let .bgra(plane), let .biPlanar(plane, _):
            return CGSize(width: plane.width, height: plane.height)
        }
    }
}
