import Cocoa

public struct AnalyticsContext {
    func beginPresentation() -> Self { self }
    func end() {}
}

public enum LocalAnimatedSticker: String {
    case diamond
    case monkey_unsee
}

extension CGImage {
    var backingSize: CGSize {
        CGSize(width: CGFloat(width) / 2, height: CGFloat(height) / 2)
    }
}
