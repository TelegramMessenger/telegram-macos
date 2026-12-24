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
        guard frame.width.isFinite, frame.height.isFinite, frame.width > 0, frame.height > 0 else { return CallVideoPictureSize(width: 1, height: 1) }
        let wanted = max(size.width / frame.width, size.height / frame.height)
        let scale = wanted.isNaN ? 0 : max(0, min(1, wanted))
        return CallVideoPictureSize(width: max(1, Int((frame.width * scale).rounded(.up))), height: max(1, Int((frame.height * scale).rounded(.up))))
    }

    public static func plan(for frame: CGSize, wanted: [Int: CGSize]) -> [Int: CallVideoPictureSize] {
        wanted.mapValues { fitted(frame, covering: $0) }
    }
}
