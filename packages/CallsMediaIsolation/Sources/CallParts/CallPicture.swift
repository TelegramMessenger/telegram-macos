import Foundation

public struct CallPicture {
    public struct Planes {
        public let width, height: Int
        public let y, u, v: Data
        public let strideY, strideU, strideV: Int

        public init(width: Int, height: Int, y: Data, strideY: Int, u: Data, strideU: Int, v: Data, strideV: Int) {
            (self.width, self.height) = (width, height)
            (self.y, self.u, self.v) = (y, u, v)
            (self.strideY, self.strideU, self.strideV) = (strideY, strideU, strideV)
        }
    }

    public enum Pixels {
        case native(AnyObject)
        case planes(Planes)
    }

    public let pixels: Pixels
    public let turns: Int
    public let deviceTurns: Int?
    public let isMirroredHorizontally: Bool
    public let isMirroredVertically: Bool

    public init(pixels: Pixels, turns: Int = 0, deviceTurns: Int? = nil, isMirroredHorizontally: Bool = false, isMirroredVertically: Bool = false) {
        self.pixels = pixels
        self.turns = turns
        self.deviceTurns = deviceTurns
        self.isMirroredHorizontally = isMirroredHorizontally
        self.isMirroredVertically = isMirroredVertically
    }
}

public enum CallVideoTuning {
    public static let isOptimized: Bool = !ProcessInfo.processInfo.arguments.contains("-CallVideoLegacy")
}
