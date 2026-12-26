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

    public static func bytes(width: Int, height: Int) -> Int {
        guard (1 ... maximumEdge).contains(width), (1 ... maximumEdge).contains(height) else { return 0 }
        return width * height + (width + 1) / 2 * ((height + 1) / 2) * 2
    }

    public init?(width: Int, height: Int, look: Look = Look(), planes: [UInt8]) {
        guard !planes.isEmpty, planes.count == Self.bytes(width: width, height: height) else { return nil }
        (self.width, self.height, self.look, self.planes) = (width, height, look, planes)
    }

    public init?(width: Int, height: Int, look: Look = Look(), y: [UInt8], u: [UInt8], v: [UInt8], strideY: Int, strideU: Int, strideV: Int) {
        let count = Self.bytes(width: width, height: height)
        guard count > 0 else { return nil }
        let chroma = (width: (width + 1) / 2, height: (height + 1) / 2)
        let input = [(y, strideY, width, height), (u, strideU, chroma.width, chroma.height), (v, strideV, chroma.width, chroma.height)]
        for (plane, stride, row, rows) in input {
            guard stride >= row, plane.count >= row, (plane.count - row) / stride >= rows - 1 else { return nil }
        }
        var planes: [UInt8] = []
        planes.reserveCapacity(count)
        for (plane, stride, row, rows) in input {
            for line in 0 ..< rows { planes += plane[line * stride ..< line * stride + row] }
        }
        self.init(width: width, height: height, look: look, planes: planes)
    }

    public init?(width: Int, height: Int, look: Look = Look(), nv12: [UInt8], stride: Int) {
        let count = Self.bytes(width: width, height: height)
        guard count > 0 else { return nil }
        let pairs = (width + 1) / 2, rows = (height + 1) / 2
        guard stride >= pairs * 2, nv12.count >= pairs * 2, (nv12.count - pairs * 2) / stride >= height + rows - 1 else { return nil }
        var planes: [UInt8] = []
        planes.reserveCapacity(count)
        for line in 0 ..< height { planes += nv12[line * stride ..< line * stride + width] }
        for component in 0 ... 1 {
            for line in height ..< height + rows {
                let start = line * stride + component
                for pair in 0 ..< pairs { planes.append(nv12[start + pair * 2]) }
            }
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
    func setAspectFill(_ fill: Bool)
    var isShown: Bool { get }
}

public extension PlatformVideoSurface {
    func setAspectFill(_ fill: Bool) {}
    var isShown: Bool { true }
}

public struct PlatformVideoFrameDisplay<Sample> {
    public let enqueue: (Sample) -> UInt32?
    public let displayedFrame: () -> (readable: Bool, id: UInt32?)
    public let isReadyForDisplay: () -> Bool

    public init(enqueue: @escaping (Sample) -> UInt32?, displayedFrame: @escaping () -> (readable: Bool, id: UInt32?),
                isReadyForDisplay: @escaping () -> Bool) {
        self.enqueue = enqueue
        self.displayedFrame = displayedFrame
        self.isReadyForDisplay = isReadyForDisplay
    }
}

public struct PlatformVideoFramePresentation {
    private let frameID: UInt32?
    private let enqueuedAt: Double

    public init(frameID: UInt32?, enqueuedAt: Double) {
        self.frameID = frameID
        self.enqueuedAt = enqueuedAt
    }

    public func isReady(at now: Double, preventsCapture: @autoclosure () -> Bool,
                        displayedFrame: @autoclosure () -> (readable: Bool, id: UInt32?),
                        isReadyForDisplay: @autoclosure () -> Bool) -> Bool {
        let elapsed = now - enqueuedAt
        if elapsed >= 0.25 { return true }
        if let frameID, !preventsCapture() {
            let frame = displayedFrame()
            if frame.readable { return frame.id == frameID }
        }
        return elapsed >= 1.0 / 30.0 && isReadyForDisplay()
    }
}
