import Foundation
import LoomCore
import LoomUI
import PlatformServices

func composerStyleRange(of editor: PlatformTextEditor, style: ComposerAttributeStyle, storage: NSAttributedString) -> NSRange {
    ChatInputTextView.owner(of: editor)?.rangeForStyleRefresh(style, storage: storage) ?? NSRange(location: 0, length: storage.length)
}

func fixFonts(in text: NSMutableAttributedString) { text.fixFontAttribute(in: NSRange(location: 0, length: text.length)) }

func isSameAttribute(_ value: AnyObject, _ other: Any?) -> Bool { value.isEqual(other) }

let writesRichText = true

func richText(_ text: NSAttributedString) -> Data? {
    try? text.data(from: NSRange(location: 0, length: text.length), documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf])
}

extension LoomFont {
    var stored: Any { self }
    static func stored(_ value: Any?) -> LoomFont? { attribute(value) }
}
