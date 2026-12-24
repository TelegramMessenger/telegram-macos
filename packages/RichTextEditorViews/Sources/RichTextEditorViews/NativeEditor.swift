#if os(macOS)
import Foundation
import LoomCore; import LoomUI; import PlatformServices

@available(macOS 12, *)
protocol PaintedBlock: AnyObject {
    func contextualPaint() -> [LoomContextPaint]
}

func wordRanges(in text: NSString) -> [NSRange] {
    var ranges: [NSRange] = []
    text.enumerateSubstrings(in: NSRange(location: 0, length: text.length), options: [.byWords, .substringNotRequired]) { _, range, _, _ in
        ranges.append(range)
    }
    return ranges
}

extension LoomCoreTextBackend.Label.Span {
    var hasAttachment: Bool { attachment != nil }

    mutating func attach(_ value: AnyObject?) {
        func native<Value>(_ value: AnyObject?) -> Value? { value as? Value }
        attachment = native(value)
    }
}

extension LoomCoreTextBackend.Label {
    var inkMetrics: TextLineMetrics { Platform.current.textStyles.metrics(of: bridged) }
}

extension NSMutableAttributedString {
    func replaceUnits(in range: NSRange, with text: NSAttributedString) { replaceCharacters(in: range, with: text) }
}

extension LoomFont {
    var stored: Any { self }
    static func stored(_ value: Any?) -> LoomFont? { attribute(value) }

    var hasColorGlyphs: Bool { Platform.current.textStyles.isColorGlyphFont(self) }

    func styled(bold: Bool? = nil, italic: Bool? = nil, weight: LoomFontWeight? = nil) -> LoomFont {
        .attribute(Platform.current.textStyles.font(self, bold: bold, italic: italic, weight: weight?.rawValue)) ?? self
    }
}

extension LoomContextInk {
    var attachmentPicture: AnyObject? { attachmentImage()?.nsImage }
}
#endif
