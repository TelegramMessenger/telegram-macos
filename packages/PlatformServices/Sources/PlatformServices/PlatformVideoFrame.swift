import Foundation

public struct PlatformVideoFrame: Equatable {
    public enum Matrix: UInt32 { case bt601, bt709 }
    public enum Turn: UInt32 { case none, quarter, half, threeQuarters }

    public struct Look: Equatable {
        public var matrix: Matrix
        public var isFullRange: Bool
        public var turn: Turn

        public init(matrix: Matrix = .bt709, isFullRange: Bool = false, turn: Turn = .none) {
            (self.matrix, self.isFullRange, self.turn) = (matrix, isFullRange, turn)
        }
    }

    public static let maximumEdge = 4096

    public let width: Int
    public let height: Int
    public let look: Look
    public let planes: [UInt8]

    public static func bytes(width: Int, height: Int) -> Int { width * height + (width + 1) / 2 * ((height + 1) / 2) * 2 }

    public init?(width: Int, height: Int, look: Look = Look(), planes: [UInt8]) {
        guard (1 ... Self.maximumEdge).contains(width), (1 ... Self.maximumEdge).contains(height), planes.count == Self.bytes(width: width, height: height) else { return nil }
        (self.width, self.height, self.look, self.planes) = (width, height, look, planes)
    }

    public init?(width: Int, height: Int, look: Look = Look(), y: [UInt8], u: [UInt8], v: [UInt8], strideY: Int, strideU: Int, strideV: Int) {
        guard (1 ... Self.maximumEdge).contains(width), (1 ... Self.maximumEdge).contains(height) else { return nil }
        let chroma = (width: (width + 1) / 2, height: (height + 1) / 2)
        var planes: [UInt8] = []
        planes.reserveCapacity(Self.bytes(width: width, height: height))
        for (plane, stride, row, rows) in [(y, strideY, width, height), (u, strideU, chroma.width, chroma.height), (v, strideV, chroma.width, chroma.height)] {
            guard stride >= row, plane.count >= row, (plane.count - row) / stride >= rows - 1 else { return nil }
            for line in 0 ..< rows { planes += plane[line * stride ..< line * stride + row] }
        }
        self.init(width: width, height: height, look: look, planes: planes)
    }

    public var displaySize: CGSize {
        let rotated = look.turn == .quarter || look.turn == .threeQuarters
        return CGSize(width: CGFloat(rotated ? height : width), height: CGFloat(rotated ? width : height))
    }
}

public protocol PlatformVideoSurface: AnyObject {
    func show(_ frame: PlatformVideoFrame)
    func clear()
}
