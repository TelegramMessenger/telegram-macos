import Foundation
import LoomCore
import PlatformServices

func composerStyleRange(of editor: PlatformTextEditor, style: ComposerAttributeStyle, storage: NSAttributedString) -> NSRange {
    NSRange(location: 0, length: storage.length)
}

func fixFonts(in text: NSMutableAttributedString) {}

func isSameAttribute(_ value: AnyObject, _ other: Any?) -> Bool {
    guard let value = value as? AnyHashable, let other = other as? AnyHashable else { return false }
    return value == other
}

let writesRichText = false

func richText(_ text: NSAttributedString) -> Data? { nil }

public final class TextViewFormattedDateData {
    public let fullDate: String
    public let menuPick: ((String) -> Void)?

    public init(text _: String, date _: Int32, isRelative _: Bool = false, fullDate: String = "", menuPick: ((String) -> Void)? = nil) {
        self.fullDate = fullDate
        self.menuPick = menuPick
    }
}

final class TextViewBlockQuoteData {
    let id: Int
    let isCode: Bool
    let collapsable: Bool

    init(id: Int, isCode: Bool = false, collapsable: Bool = false) {
        self.id = id
        self.isCode = isCode
        self.collapsable = collapsable
    }
}

extension LoomFont {
    var stored: Any { [self] as NSArray }
    static func stored(_ value: Any?) -> LoomFont? { attribute((value as? NSArray)?.firstObject) }
}
