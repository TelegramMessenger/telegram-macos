import Foundation
import LoomCore
import TelegramCore

public struct EditImageCanvasReaction: Codable, Equatable {
    public let reaction: MessageReaction.Reaction
    let icon: EditImageCanvasEntity.Sticker
    var isDark = false
    let isTemplate: Bool

    public init(reaction: MessageReaction.Reaction, image: LoomPixelImage, isTemplate: Bool = false) {
        self.reaction = reaction
        self.icon = EditImageCanvasEntity.Sticker(image: image, baseSize: CGSize(width: image.width, height: image.height), fileId: nil)
        self.isTemplate = isTemplate
    }

    static func size(in referenceSize: CGSize) -> CGSize {
        let side = max(10, min(referenceSize.width, referenceSize.height) * 0.25)
        return CGSize(width: side, height: side)
    }
}
