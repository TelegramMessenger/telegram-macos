import Foundation

public struct TextLineMetrics: Equatable {
    public let width: CGFloat
    public let ascent: CGFloat
    public let descent: CGFloat
    public let leading: CGFloat

    public init(width: CGFloat, ascent: CGFloat, descent: CGFloat, leading: CGFloat) {
        (self.width, self.ascent, self.descent, self.leading) = (width, ascent, descent, leading)
    }
}

public protocol PlatformTextLine {
    var metrics: TextLineMetrics { get }
    var width: CGFloat { get }
    var trailingWhitespace: CGFloat { get }
    var stringRange: NSRange { get }
    func offset(at index: Int) -> CGFloat
    func index(at position: CGPoint) -> Int
    func spans(of range: NSRange) -> [(minX: CGFloat, maxX: CGFloat)]
}
