import Cocoa
import TGUIKit
import LocalAnimations

final class PeerInfoHeaderAction {
    let text: String
    let image: CGImage
    let animation: LocalAnimatedSticker
    let destruct: Bool
    let action: () -> Void
    let subItems: [SubActionItem]?
    let topicItem: ActionItem?

    init(text: String, color: NSColor, image: CGImage, animation: LocalAnimatedSticker, destruct: Bool,
         action: @escaping () -> Void, subItems: [SubActionItem]?, usesTopicLayout: Bool) {
        self.text = text
        self.animation = animation
        self.destruct = destruct
        self.action = action
        self.subItems = subItems
        if usesTopicLayout {
            let item = ActionItem(text: text, color: color, image: image, animation: animation, destruct: destruct, action: action, subItems: subItems)
            self.image = item.image
            topicItem = item
        } else {
            self.image = image.highlight(color: color)
            topicItem = nil
        }
    }
}

struct PeerInfoLoomActionsLayout {
    static let profileCircleSize: CGFloat = 54
    private static let profileLabelHeight: CGFloat = 18
    static let profileHeight: CGFloat = profileCircleSize + 6 + profileLabelHeight

    let columnWidth: CGFloat
    let inset: CGFloat
    let height: CGFloat
    let ink: NSColor
    let tint: NSColor?
    var tileFill: NSColor? = nil

    static func profileRow(bandWidth: CGFloat, count: Int) -> (columnWidth: CGFloat, inset: CGFloat, width: CGFloat, height: CGFloat) {
        let circle = profileCircleSize
        let gaps = CGFloat(max(0, count - 1))
        let preferredGap: CGFloat = count <= 3 ? 42 : count == 4 ? 30 : 21
        let availableGap = (bandWidth - 32 - CGFloat(count) * circle) / max(1, gaps)
        let pitch = circle + min(preferredGap, max(0, availableGap))
        let columnWidth = min(74, pitch)
        let inset = pitch - columnWidth
        let width = count > 0 ? columnWidth * CGFloat(count) + gaps * inset : 0
        return (columnWidth, inset, width, profileHeight)
    }
}
