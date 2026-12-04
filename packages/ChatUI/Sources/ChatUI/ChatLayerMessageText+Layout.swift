import Cocoa
import TGUIKit
import InputTextView
import InputView
import InlineStickerLayer

enum ChatLayerMessageTextPresentation {
    private enum AttributeKeys {
        static let quote = TextInputAttributes.quote.rawValue as NSString
        static let spoiler = TextInputAttributes.spoiler.rawValue as NSString
        static let customEmoji = TextInputAttributes.customEmoji.rawValue as NSString
        static let embedded = TextInputAttributes.embedded.rawValue as NSString
        static let formattedDate = TextInputAttributes.formattedDate.rawValue as NSString
    }

    @inline(__always)
    private static func attribute(_ attributes: CFDictionary, _ key: NSString) -> UnsafeRawPointer? {
        return CFDictionaryGetValue(attributes, Unmanaged.passUnretained(key).toOpaque())
    }

    private static func supportsInlineEmoji(_ raw: UnsafeRawPointer, attributes: CFDictionary, measuredItems: Set<ObjectIdentifier>) -> Bool {
        guard let emoji = Unmanaged<AnyObject>.fromOpaque(raw).takeUnretainedValue() as? TextInputTextCustomEmojiAttribute,
              let embedded = Self.attribute(attributes, AttributeKeys.embedded),
              let sticker = Unmanaged<AnyObject>.fromOpaque(embedded).takeUnretainedValue() as? InlineStickerItem,
              case let .attribute(source) = sticker.source, source.fileId == emoji.fileId else { return false }
        return measuredItems.contains(ObjectIdentifier(sticker))
    }

    static func isSimpleText(_ layout: FoldingTextLayout) -> Bool {
        guard !layout.appendingAnimation, !layout.blocks.isEmpty else { return false }
        var requiresRevealAction = false
        var hasInlineEmoji = false
        for block in layout.blocks {
            let text = block.text
            let canReveal = block.canReveal
            let inlineEmoji = !text.embeddedItems.isEmpty && ChatLayerInlineEmoji.supports(text)
            let measuredItems: Set<ObjectIdentifier> = inlineEmoji ? Set(text.embeddedItems.compactMap { ($0.value as? InlineStickerItem).map(ObjectIdentifier.init) }) : []
            hasInlineEmoji = hasInlineEmoji || inlineEmoji
            guard (block.isRevealed || canReveal), (text.embeddedItems.isEmpty || inlineEmoji),
                  !text.hasBlock, text.maskBlockImage.1 == nil else { return false }
            let string = text.attributedString as CFAttributedString
            let length = CFAttributedStringGetLength(string)
            var hasQuote = false
            var index = 0
            while index < length {
                var range = CFRange()
                let attributes = CFAttributedStringGetAttributes(string, index, &range)!
                guard Self.attribute(attributes, AttributeKeys.spoiler) == nil else { return false }
                if let emoji = Self.attribute(attributes, AttributeKeys.customEmoji) {
                    guard inlineEmoji, Self.supportsInlineEmoji(emoji, attributes: attributes, measuredItems: measuredItems) else { return false }
                }
                if let date = Self.attribute(attributes, AttributeKeys.formattedDate) {
                    guard Unmanaged<AnyObject>.fromOpaque(date).takeUnretainedValue() is TextViewFormattedDateData else { return false }
                }
                if let quote = Self.attribute(attributes, AttributeKeys.quote) {
                    guard Unmanaged<AnyObject>.fromOpaque(quote).takeUnretainedValue() is TextViewBlockQuoteData else { return false }
                    hasQuote = true
                }
                index = range.location + range.length
            }
            if inlineEmoji && (!block.isRevealed || canReveal || hasQuote) { return false }
            requiresRevealAction = requiresRevealAction || canReveal
        }
        if hasInlineEmoji && requiresRevealAction { return false }
        return true
    }
}
