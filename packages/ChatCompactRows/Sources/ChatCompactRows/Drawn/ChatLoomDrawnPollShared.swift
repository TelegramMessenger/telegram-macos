import PlatformServices; import Colors; import Foundation
import LoomCore

public enum ChatLoomDrawnPoll {
    public static let shimmerKind = "pollShimmer"
    public static let shimmerBase = PlatformColor(rgb: 0x748391, alpha: 0.2)
    public static let shimmerShine = PlatformColor(rgb: 0x748391, alpha: 0.35)

    public static func custom(_ kind: String, id: String, frame: CGRect, color: PlatformColor? = nil, radius: CGFloat = 0, continuous: Bool = true,
                       alpha: CGFloat = 1, animation: Double = 0, name: String? = nil, extra: [String: Value] = [:]) -> ChatLoomDrawnElement {
        var element = ChatLoomDrawnElement(kind: name == nil ? .rect : .image, id: id, frame: frame, color: color, radius: radius)
        element.continuous = continuous
        element.name = name
        element.alpha = alpha
        element.animation = animation
        element.custom = kind
        element.extra = extra
        return element
    }

    public static func shimmer(_ id: String, mask block: LoomPixelImage, at origin: CGPoint) -> ChatLoomDrawnElement? {
        let size = block.backingSize
        let frame = CGRect(x: origin.x - 5, y: origin.y - 1, width: size.width, height: size.height)
        guard ChatLoomDrawnRecord.validRect(frame) else { return nil }
        var element = custom(shimmerKind, id: id, frame: frame, color: shimmerBase, name: ChatLoomDrawnGeneratedImages.name(block),
                             extra: ["sh": .string(ChatLoomTextBubble.color(shimmerShine))])
        element.overlay = true
        return element
    }
}
