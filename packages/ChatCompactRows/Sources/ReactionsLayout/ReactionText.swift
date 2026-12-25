import Foundation
import LoomCore
import LoomUI

public struct ReactionText {
    public let label: LoomCoreTextBackend.Label
    public let size: CGSize

    public var string: String { label.string }

    public init(_ string: String, font: LoomFont, color: LoomColor) {
        label = LoomCoreTextBackend.Label(string, font: font, color: color)
        var options = TextSystem.AttributedParagraphOptions()
        options.rules = .textView
        options.lineLimit = 0
        size = TextSystem.AttributedParagraph(label).shape(width: .greatestFiniteMagnitude, options: options).size
    }

    public init?<ID>(_ reaction: ReactionFacts<ID>, tagTitle: String?, avatars: Int, mode: ReactionsMode, font: LoomFont, color: LoomColor,
                     counter: (Int) -> String) {
        guard !reaction.isEmpty,
              let title = tagTitle ?? (avatars == 0 && mode != .tag ? counter(Int(reaction.count)) : nil) else { return nil }
        self.init(title, font: font, color: color)
    }
}
