#if !canImport(Darwin)
import Foundation

public struct CallVideoPictureSize: Hashable {
    public let width: Int
    public let height: Int

    public init(width: Int, height: Int) {
        self.width = width
        self.height = height
    }
}

public enum CallVideoPictureSizes {
    public static func fitted(_ frame: CGSize, covering size: CGSize) -> CallVideoPictureSize {
        let scale = min(1, max(size.width / frame.width, size.height / frame.height))
        func edge(_ length: CGFloat) -> Int {
            let scaled = (length * scale).rounded(.up)
            return scaled.isFinite && scaled < 1e15 ? max(1, Int(scaled)) : 1
        }
        return CallVideoPictureSize(width: edge(frame.width), height: edge(frame.height))
    }

    public static func plan(for frame: CGSize, wanted: [Int: CGSize]) -> [Int: CallVideoPictureSize] {
        wanted.mapValues { fitted(frame, covering: $0) }
    }
}
#endif
