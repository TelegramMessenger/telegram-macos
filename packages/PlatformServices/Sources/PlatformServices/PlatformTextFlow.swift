import Foundation

public protocol PlatformTextAttachment: AnyObject {
    var attachmentImage: AnyObject? { get }
    func attachmentBounds(for attributes: [NSAttributedString.Key: Any]) -> CGRect
}

public extension PlatformTextAttachment {
    var attribute: AnyObject { Platform.current.textStyles.attachment(self) }
    static func attribute(_ value: Any?) -> Self? { Platform.current.textStyles.attachment(in: value) as? Self }
}

public protocol PlatformTextScroller: AnyObject {
    var surface: PlatformHost { get }
    var content: PlatformHost? { get set }
    var showsBar: Bool { get set }
}

public struct PlatformTextFlowLine {
    public let paragraphStart: Int
    public let range: NSRange
    public let origin: CGPoint
    public let bounds: CGRect
    public let baseline: CGFloat
    public let index: (CGPoint) -> Int

    public init(paragraphStart: Int, range: NSRange, origin: CGPoint, bounds: CGRect, baseline: CGFloat, index: @escaping (CGPoint) -> Int) {
        (self.paragraphStart, self.range, self.origin) = (paragraphStart, range, origin)
        (self.bounds, self.baseline, self.index) = (bounds, baseline, index)
    }
}

public protocol PlatformTextFlow: AnyObject {
    var text: NSMutableAttributedString { get }
    var onEdit: (() -> Void)? { get set }
    var width: CGFloat { get set }
    var height: CGFloat { get }
    func invalidate()
    func hide(_ ranges: [NSRange])
    func segments(in range: NSRange) -> [CGRect]
    func visitLines(_ visit: (PlatformTextFlowLine) -> Bool)
    func paint(at origin: CGPoint) -> Any
}
