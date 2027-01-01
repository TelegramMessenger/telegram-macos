import Foundation

struct GroupCallLottieRequest: Equatable {
    let sticker: String
    let mode: String
    let side: Double
    let run: String
    let tintName: String

    var bundleCacheKey: String {
        mode == "wave" || mode == "resume" ? sticker + run : sticker
    }

    static func parse(_ source: String, prefix: String = "gcLottie:") -> GroupCallLottieRequest? {
        guard source.hasPrefix(prefix) else { return nil }
        let parts = source.dropFirst(prefix.count).split(separator: ":").map(String.init)
        guard parts.count == 6, let side = Double(parts[3]) else { return nil }
        return GroupCallLottieRequest(
            sticker: parts[1],
            mode: parts[2],
            side: side,
            run: parts[4],
            tintName: parts[5]
        )
    }
}

struct GroupVideoPauseState: Equatable {
    var isOccluded = false
    var isCovered = false
    private(set) var isRenderingPaused = false

    mutating func update(isOccluded: Bool? = nil, isCovered: Bool? = nil) -> Bool? {
        if let isOccluded { self.isOccluded = isOccluded }
        if let isCovered { self.isCovered = isCovered }
        let paused = self.isOccluded || self.isCovered
        guard paused != isRenderingPaused else { return nil }
        isRenderingPaused = paused
        return paused
    }
}
