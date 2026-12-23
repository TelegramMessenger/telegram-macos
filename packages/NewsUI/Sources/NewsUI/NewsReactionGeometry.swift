import Foundation

enum NewsReactionGeometry {
    static func flight(from: CGRect?, to icon: CGRect, reduced: Bool, sameWindow: Bool,
                       convert: (CGRect) -> CGRect) -> (start: CGPoint, end: CGPoint)? {
        guard !reduced, let from, !icon.isEmpty else { return nil }
        let source = sameWindow ? from : convert(from)
        return (CGPoint(x: source.midX, y: source.midY), CGPoint(x: icon.midX, y: icon.midY))
    }

    static func origin(icon: CGRect, animation: CGSize, convert: (CGPoint) -> CGPoint) -> CGPoint {
        let anchor = convert(CGPoint(x: icon.minX, y: icon.maxY))
        return CGPoint(x: anchor.x - (animation.width - icon.width) / 2,
                       y: anchor.y - (animation.height - icon.height) / 2)
    }
}
