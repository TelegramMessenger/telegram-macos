import Cocoa
import Strings
import TelegramUtils
import TelegramTheme
import LoomAppKit; import FoundationUtils
import TelegramCore
import SwiftSignalKit
import RangeSet

import Postbox
import InputView



import LoomUI

public struct InstantPageUrlItem: Hashable {
    public let url: String
    public let webpageId: MediaId?
    public let tonAddress: String?
    
    public init(url: String, webpageId: MediaId?, tonAddress: String? = nil) {
        self.url = url
        self.webpageId = webpageId
        self.tonAddress = tonAddress
    }

}

public struct InstantPageTextMarkedItem {
    public let frame: CGRect
    public let color: NSColor
}

public struct InstantPageTextStrikethroughItem {
    public let frame: CGRect
    public let color: NSColor
}

public struct InstantPageTextSpoilerItem {
    public let frame: CGRect
    public let range: NSRange
}

public struct InstantPageTextEmojiItem {
    public let frame: CGRect
    public let range: NSRange
    public let emoji: TextInputTextCustomEmojiAttribute
    public let textColor: NSColor?
}

private struct PendingInstantPageTextEmojiItem {
    let xOffset: CGFloat
    let range: NSRange
    let emoji: TextInputTextCustomEmojiAttribute
    let size: CGFloat
    let textColor: NSColor?
}

public struct InstantPageTextImageItem {
    public fileprivate(set) var frame: CGRect
    public let range: NSRange
    public let id: MediaId
}

public struct InstantPageTextFormulaItem {
    public fileprivate(set) var frame: CGRect
    public let range: NSRange
    public let attachment: InstantPageMathAttachment
}

public struct InstantPageTextButtonItem {
    public fileprivate(set) var frame: CGRect
    public let range: NSRange
    public let attachment: InstantPageInlineButtonAttachment
}

public struct InstantPageTextAnchorItem {
    public let name: String
    public let empty: Bool
}

public final class InstantPageTextLine {
    public let line: CTLine
    public let range: NSRange
    public let frame: CGRect
    public let strikethroughItems: [InstantPageTextStrikethroughItem]
    public let markedItems: [InstantPageTextMarkedItem]
    public let imageItems: [InstantPageTextImageItem]
    public let formulaItems: [InstantPageTextFormulaItem]
    public let buttonItems: [InstantPageTextButtonItem]
    public let anchorItems: [InstantPageTextAnchorItem]
    public let spoilerItems: [InstantPageTextSpoilerItem]
    public let emojiItems: [InstantPageTextEmojiItem]
    public let isRTL: Bool

    public let characterRects: [CGRect]?

    public var selectRect: NSRect = NSZeroRect

    public init(line: CTLine, range: NSRange, frame: CGRect, strikethroughItems: [InstantPageTextStrikethroughItem], markedItems: [InstantPageTextMarkedItem], imageItems: [InstantPageTextImageItem], formulaItems: [InstantPageTextFormulaItem] = [], buttonItems: [InstantPageTextButtonItem] = [], anchorItems: [InstantPageTextAnchorItem], spoilerItems: [InstantPageTextSpoilerItem] = [], emojiItems: [InstantPageTextEmojiItem] = [], isRTL: Bool, characterRects: [CGRect]? = nil) {
        self.line = line
        self.range = range
        self.frame = frame
        self.strikethroughItems = strikethroughItems
        self.markedItems = markedItems
        self.imageItems = imageItems
        self.formulaItems = formulaItems
        self.buttonItems = buttonItems
        self.anchorItems = anchorItems
        self.spoilerItems = spoilerItems
        self.emojiItems = emojiItems
        self.isRTL = isRTL
        self.characterRects = characterRects
    }
}


public final class InstantPageTextItem {
    public var codeHighlight: InstantPageCodeHighlight?
    public let text: InstantPageText
    public let label: LoomCoreTextBackend.Label
    public let lines: [InstantPageTextLine]
    public let containsRTL: Bool
    public var frame: CGRect
    public let alignment: NSTextAlignment
    public let anchors: [String: (Int, Bool)]
    public var isSpoilerRevealed: Bool = false

    init(frame: CGRect, text: InstantPageText, label: LoomCoreTextBackend.Label, alignment: NSTextAlignment, lines: [InstantPageTextLine]) {
        self.text = text
        self.label = label
        self.alignment = alignment
        self.frame = frame
        self.lines = lines
        var anchors: [String: (Int, Bool)] = [:]
        for (index, line) in lines.enumerated() {
            for anchor in line.anchorItems {
                anchors[anchor.name] = (index, anchor.empty)
            }
        }
        self.containsRTL = lines.contains(where: \.isRTL)
        self.anchors = anchors
    }

    public func alignedLineFrame(_ line: InstantPageTextLine) -> CGRect {
        var lineFrame = line.frame
        if alignment == .center {
            lineFrame.origin.x = floor((frame.size.width - lineFrame.size.width) / 2.0)
        } else if alignment == .right || (alignment == .natural && line.isRTL) {
            lineFrame.origin.x = frame.size.width - lineFrame.size.width
        }
        return lineFrame
    }

    public func visualLineFrame(_ line: InstantPageTextLine) -> CGRect {
        let lineFrame = self.alignedLineFrame(line)
        var result = lineFrame
        for button in line.buttonItems {
            result = result.union(button.frame.offsetBy(dx: lineFrame.minX, dy: 0.0))
        }
        return result
    }

    public func effectiveWidth() -> CGFloat {
        var width: CGFloat = 0.0
        for line in self.lines {
            width = max(width, line.frame.width)
        }
        return ceil(width)
    }
}


public func instantPageText(_ text: RichText, styleStack: InstantPageTextStyleStack, url: InstantPageUrlItem? = nil, boundingWidth: CGFloat? = nil, inlineButtonMaxWidth: CGFloat? = nil, isInsideTableCell: Bool = false) -> InstantPageText {
    func renderChild(_ text: RichText, url: InstantPageUrlItem?) -> InstantPageText {
        return instantPageText(text, styleStack: styleStack, url: url, inlineButtonMaxWidth: inlineButtonMaxWidth, isInsideTableCell: isInsideTableCell)
    }

    func styled(_ text: RichText, _ style: InstantPageTextStyle<NSColor>, url childURL: InstantPageUrlItem? = nil, secondStyle: InstantPageTextStyle<NSColor>? = nil) -> InstantPageText {
        styleStack.push(style)
        if let secondStyle {
            styleStack.push(secondStyle)
        }
        defer {
            if secondStyle != nil {
                styleStack.pop()
            }
            styleStack.pop()
        }
        return renderChild(text, url: childURL ?? url)
    }

    switch text {
    case .empty:
        return InstantPageText()
    case let .plain(string):
        return InstantPageText(styleStack.span(string, url: url))
    case let .bold(text): return styled(text, .bold)
    case let .italic(text): return styled(text, .italic)
    case let .underline(text): return styled(text, .underline)
    case let .strikethrough(text): return styled(text, .strikethrough)
    case let .fixed(text): return styled(text, .fontFixed(true))
    case let .url(text, url, webpageId): return styled(text, .link(webpageId != nil), url: InstantPageUrlItem(url: url, webpageId: webpageId))
    case let .email(text, email): return styled(text, .bold, url: InstantPageUrlItem(url: "mailto:\(email)", webpageId: nil), secondStyle: .underline)
    case let .concat(texts):
        var string = InstantPageText()
        for text in texts {
            let substring = instantPageText(text, styleStack: styleStack, url: url, boundingWidth: boundingWidth, inlineButtonMaxWidth: inlineButtonMaxWidth, isInsideTableCell: isInsideTableCell)
            string.append(substring)
        }
        return string
    case let .subscript(text): return styled(text, .subscript)
    case let .superscript(text): return styled(text, .superscript)
    case let .marked(text): return styled(text, .marker)
    case let .phone(text, phone): return styled(text, .bold, url: InstantPageUrlItem(url: "tel:\(phone)", webpageId: nil), secondStyle: .underline)
    case let .image(id, dimensions):
        if let formula = styleStack.media[id] as? InstantPageFormulaMedia {
            let span = styleStack.span(formula.latex)
            let color = span.color ?? .black
            let size = span.font?.pointSize ?? 16
            guard let attachment = formula.attachment(fontSize: size, textColor: color) else {
                return InstantPageText(span)
            }
            return formulaText(attachment, styleStack: styleStack, url: url)
        }
        var dimensions = dimensions.size
        if let boundingWidth = boundingWidth {
            dimensions = dimensions.fittedToWidthOrSmaller(boundingWidth)
        }
        let delegate = instantPageRunDelegate(ascent: 0.0, descent: 0.0, width: dimensions.width)
        var span = InstantPageSpan(face: .init(" ", font: nil))
        span.face.metrics = delegate
        span.image = (id.id, dimensions)
        return InstantPageText(span)
    case let .anchor(text, name):
        var empty = false
        var text = text
        if case .empty = text {
            empty = true
            text = .plain("\u{200b}")
        }
        return styled(text, .anchor(name, empty))
    case .formula(latex: let latex):
        let span = styleStack.span(latex, url: url)
        let textColor = span.color ?? .black
        let fontSize = span.font?.pointSize ?? 16.0
        guard let attachment = instantPageMathAttachment(latex: latex, fontSize: fontSize, textColor: textColor, mode: .inline) else {
            return InstantPageText(span)
        }
        return formulaText(attachment, styleStack: styleStack, url: url)
    case let .textAutoUrl(text), let .textMention(text), let .textHashtag(text), let .textBotCommand(text), let .textCashtag(text):
        return styled(text, .link(false), url: InstantPageUrlItem(url: text.plainText, webpageId: nil))
    case let .textAutoEmail(text):
        return styled(text, .link(false), url: InstantPageUrlItem(url: "mailto:\(text.plainText)", webpageId: nil))
    case let .textAutoPhone(text):
        return styled(text, .link(false), url: InstantPageUrlItem(url: "tel:\(text.plainText)", webpageId: nil))
    case let .textTonAddress(text):
        var components = URLComponents(string: "https://t.me/sendgrams")!
        components.queryItems = [URLQueryItem(name: "to", value: text.plainText)]
        return styled(text, .link(false), url: InstantPageUrlItem(url: components.string!, webpageId: nil, tonAddress: text.plainText))
    case let .textMentionName(text, peerId):
        guard peerId > 0, peerId < (1 << 52) else {
            return renderChild(text, url: nil)
        }
        return styled(text, .link(false), url: InstantPageUrlItem(url: "tg://user?id=\(peerId)", webpageId: nil))
    case let .textBankCard(text):
        return styled(text, .link(false))
    case let .textSpoiler(text):
        var inner = renderChild(text, url: url)
        inner.update { $0.spoiler = true }
        return inner
    case let .textCustomEmoji(fileId, alt):
        var span = styleStack.span(" ", url: url)
        let font = span.font ?? NSFont.systemFont(ofSize: 17.0)
        let itemSize = font.ascender - font.descender + 4.0 * font.pointSize / 17.0
        let delegate = instantPageRunDelegate(ascent: font.ascender, descent: font.descender, width: itemSize)
        span.face.metrics = delegate
        span.emoji = TextInputTextCustomEmojiAttribute(fileId: fileId, file: nil, emoji: alt)
        return InstantPageText(span)
    case .textDate(text: let text, date: _, format: _):
        return renderChild(text, url: url)
    case let .textButton(button):
        let presentation: InstantPageInlineButtonPresentation = button.isLink ? .plain : .pill
        let labelString: InstantPageText
        do {
            styleStack.push(.linkMarkerColor(.clear))
            defer { styleStack.pop() }
            switch presentation {
            case .plain:
                if InstantPageButtonUIModel(button: button).isEnabled {
                    labelString = styled(button.text, .link(false))
                } else {
                    labelString = renderChild(button.text, url: url)
                }
            case .pill:
                labelString = instantPageInlineButtonLabelWithInsetEmoji(
                    styled(button.text, .fontSize(instantPageInlineButtonFontSize), secondStyle: .medium)
                )
            }
        }
        let attachment = instantPageInlineButtonAttachment(
            button: button,
            presentation: presentation,
            labelString: labelString,
            maxWidth: inlineButtonMaxWidth,
            allowBareEmoji: isInsideTableCell,
            isEnabled: styleStack.buttonsEnabled
        )
        let delegate = instantPageRunDelegate(ascent: attachment.ascent, descent: attachment.descent, width: attachment.size.width)
        var span = styleStack.span(" ", url: url)
        span.face.metrics = delegate
        span.button = attachment
        return InstantPageText(span)
    }
}

struct InstantPageScriptLineMetrics: Equatable {
    var extraAscent: CGFloat
    var extraDescent: CGFloat
    var extraLineSpacing: CGFloat

    static let none = InstantPageScriptLineMetrics(extraAscent: 0, extraDescent: 0, extraLineSpacing: 0)
}

private let instantPageArabicScriptCharacters: CharacterSet = {
    var characters = CharacterSet()
    let ranges: [ClosedRange<UInt32>] = [0x0600 ... 0x06FF, 0x0750 ... 0x077F, 0x0870 ... 0x089F, 0x08A0 ... 0x08FF, 0xFB50 ... 0xFDFF, 0xFE70 ... 0xFEFF]
    for range in ranges {
        if let lower = Unicode.Scalar(range.lowerBound), let upper = Unicode.Scalar(range.upperBound) {
            characters.insert(charactersIn: lower ... upper)
        }
    }
    return characters
}()

func instantPageArabicScriptLineMetrics(_ string: String, font: NSFont?, lineAdvance: CGFloat, ascent: CGFloat, descent: CGFloat) -> InstantPageScriptLineMetrics {
    guard let font, lineAdvance > 0.0 else {
        return .none
    }
    let text = string as NSString
    let found = text.rangeOfCharacter(from: instantPageArabicScriptCharacters)
    guard found.location != NSNotFound else {
        return .none
    }
    let scriptFont = CTFontCreateForString(font as CTFont, text as CFString, CFRange(location: found.location, length: found.length))
    let scriptAscent = CTFontGetAscent(scriptFont)
    let scriptDescent = CTFontGetDescent(scriptFont)
    let scriptLineHeight = scriptAscent + scriptDescent
    let extraLineSpacing = max(0.0, ceil(scriptLineHeight * instantPageArabicScriptLineHeightFactor) - lineAdvance)
    let halfLineSpacing = floor(extraLineSpacing / 2.0)
    return InstantPageScriptLineMetrics(
        extraAscent: max(ceil(scriptAscent - ascent), halfLineSpacing, 0.0),
        extraDescent: max(ceil(scriptDescent - descent), extraLineSpacing - halfLineSpacing, 0.0),
        extraLineSpacing: extraLineSpacing
    )
}

let instantPageArabicScriptLineHeightFactor: CGFloat = 1.2

struct InstantPageTextLineMetrics {
    let font: NSFont
    let lineSpacingFactor: CGFloat

    init?(styleStack: InstantPageTextStyleStack) {
        let span = styleStack.span("")
        guard let font = span.font else {
            return nil
        }
        self.font = font
        self.lineSpacingFactor = span.spacing.map { CGFloat(Float($0)) } ?? 1.12
    }
}

private func instantPageLineBreakBeforeHangingEmoji(_ string: InstantPageText, typesetter: CTTypesetter, start: CFIndex, count: CFIndex, maxWidth: CGFloat) -> CFIndex {
    if count <= 1 {
        return count
    }
    let text = string.string as NSString
    let end = start + count
    var trailingStart = end
    while trailingStart > start + 1 {
        let isWhitespace = Unicode.Scalar(text.character(at: trailingStart - 1)).map {
            CharacterSet.whitespacesAndNewlines.contains($0)
        } ?? false
        if !isWhitespace {
            break
        }
        trailingStart -= 1
    }
    if trailingStart == end {
        return count
    }
    let tolerance = 1.0 / max(1.0, System.backingScale)
    var line: CTLine?
    for index in trailingStart ..< end {
        guard string.span(at: index)?.emoji != nil else {
            continue
        }
        let resolvedLine = line ?? CTTypesetterCreateLineWithOffset(typesetter, CFRangeMake(start, count), 100.0)
        line = resolvedLine
        let lowerX = CTLineGetOffsetForStringIndex(resolvedLine, index, nil)
        let upperX = CTLineGetOffsetForStringIndex(resolvedLine, index + 1, nil)
        if min(lowerX, upperX) < -tolerance || max(lowerX, upperX) > maxWidth + tolerance {
            return index - start
        }
    }
    return count
}

func instantPageFirstFont(_ string: InstantPageText) -> NSFont? {
    string.spans.lazy.compactMap(\.font).first
}

func layoutTextItemWithString(_ string: InstantPageText, boundingWidth: CGFloat, alignment: NSTextAlignment = .natural, offset: CGPoint, media: [MediaId: Media] = [:], webpage: TelegramMediaWebpage? = nil, minimizeWidth: Bool = false, fitToWidth: Bool = false, maxNumberOfLines: Int = 0, computeRevealCharacterRects: Bool = false, trueLineBox: Bool = false, lineMetrics: InstantPageTextLineMetrics? = nil) -> (InstantPageTextItem?, [CGFloat], CGSize) {
    if string.length == 0 {
        return (nil, [], CGSize())
    }
    
    var lines: [InstantPageTextLine] = []
    var hasImages = false
    let metricFont = lineMetrics?.font ?? instantPageFirstFont(string)
    guard metricFont != nil || string.spans.first?.image != nil else {
        return (nil, [], CGSize())
    }
    
    var lineSpacingFactor = lineMetrics?.lineSpacingFactor ?? 1.12
    if lineMetrics == nil, let lineSpacingFactorAttribute = string.spans.first?.spacing {
        lineSpacingFactor = CGFloat(Float(lineSpacingFactorAttribute))
    }
    
    let label = string.label
    let typesetter = label.typesetter
    let fontAscent = metricFont?.ascender ?? 0.0
    let fontDescent = metricFont?.descender ?? 0.0
    
    let fontLineHeight = floor(fontAscent + fontDescent)
    let fontLineSpacing = floor(fontLineHeight * lineSpacingFactor)
    let standardLineAdvance = fontLineHeight + fontLineSpacing

    let fontDescentBelowBaseline = trueLineBox ? max(0.0, -fontDescent) : 0.0
    let scriptMetrics = trueLineBox ? instantPageArabicScriptLineMetrics(string.string, font: metricFont, lineAdvance: fontLineHeight + fontLineSpacing, ascent: fontAscent, descent: fontDescentBelowBaseline) : .none
    let lineBoxTopInset = trueLineBox ? max(0.0, fontAscent - fontLineHeight) + scriptMetrics.extraAscent : 0.0
    let baselineToNextTopSlack = trueLineBox ? max(0.0, fontLineSpacing - 4.0) : 0.0

    var lastIndex: CFIndex = 0
    var currentLineOrigin = CGPoint(x: 0.0, y: lineBoxTopInset)
    
    var hasAnchors = false
    var maxLineWidth: CGFloat = 0.0
    var maxImageHeight: CGFloat = 0.0
    var extraDescent: CGFloat = 0.0
    let text = string.string as NSString
    var indexOffset: CFIndex?
    while true {
        var workingLineOrigin = currentLineOrigin
        
        let currentMaxWidth = boundingWidth - workingLineOrigin.x
        var lineCharacterCount: CFIndex
        var hadIndexOffset = false
        if minimizeWidth {
            var end = lastIndex
            while end < text.length {
                let unit = text.character(at: end)
                end += 1
                if unit == 32 || unit == 10 || unit == 9 { break }
            }
            lineCharacterCount = end - lastIndex
        } else {
            let suggestedLineBreak = instantPageLineBreakBeforeHangingEmoji(
                string,
                typesetter: typesetter,
                start: lastIndex,
                count: CTTypesetterSuggestLineBreak(typesetter, lastIndex, Double(currentMaxWidth)),
                maxWidth: currentMaxWidth
            )
            if let offset = indexOffset {
                lineCharacterCount = suggestedLineBreak + offset
                if lineCharacterCount <= 0 {
                    lineCharacterCount = suggestedLineBreak
                }
                indexOffset = nil
                hadIndexOffset = true
            } else {
                lineCharacterCount = suggestedLineBreak
            }
        }
        if lineCharacterCount > 0 {
            var line = CTTypesetterCreateLineWithOffset(typesetter, CFRangeMake(lastIndex, lineCharacterCount), 100.0)
            var lineWidth = CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
            let lineRange = NSMakeRange(lastIndex, lineCharacterCount)
            
            var stop = false
            if maxNumberOfLines > 0 && lines.count == maxNumberOfLines - 1 && lastIndex + lineCharacterCount < string.length {
                if let span = string.span(at: lastIndex + lineCharacterCount - 1) {
                    let truncateToken = LoomCoreTextBackend.Label(spans: [span.face.replacingText("…")], color: nil).line
                    let tokenWidth = CGFloat(CTLineGetTypographicBounds(truncateToken, nil, nil, nil) + 3.0)
                    if let truncatedLine = CTLineCreateTruncatedLine(line, Double(lineWidth - tokenWidth), .end, truncateToken) {
                        lineWidth += tokenWidth
                        line = truncatedLine
                    }
                }
                stop = true
            }
            
            let hadExtraDescent = extraDescent > 0.0
            extraDescent = 0.0
            var lineAscent = fontLineHeight
            var lineDescent = fontDescentBelowBaseline
            var lineImageItems: [InstantPageTextImageItem] = []
            var lineFormulaItems: [InstantPageTextFormulaItem] = []
            var lineButtonItems: [InstantPageTextButtonItem] = []
            var pendingEmojiItems: [PendingInstantPageTextEmojiItem] = []
            let glyphRuns = CTLineGetGlyphRuns(line) as? [CTRun] ?? []
            let isRTL = glyphRuns.first.map { CTRunGetStatus($0).contains(.rightToLeft) } ?? false
            var appliedLineOffset: CGFloat = 0.0
            func positionAttachment(_ frame: CGRect) -> CGRect {
                maxImageHeight = max(maxImageHeight, frame.height)
                guard !trueLineBox else { return frame }
                let minSpacing = fontLineSpacing - 4.0
                let delta = workingLineOrigin.y - minSpacing - frame.minY - appliedLineOffset
                var frame = frame
                if !fontAscent.isZero && delta > 0.0 {
                    workingLineOrigin.y += delta
                    appliedLineOffset += delta
                    frame.origin = frame.origin.offsetBy(dx: 0, dy: delta)
                }
                if !fontLineHeight.isZero {
                    extraDescent = max(extraDescent, frame.maxY - (workingLineOrigin.y + fontLineHeight + minSpacing))
                }
                return frame
            }

            for run in glyphRuns {
                let cfRunRange = CTRunGetStringRange(run)
                let runRange = NSMakeRange(cfRunRange.location == kCFNotFound ? NSNotFound : cfRunRange.location, cfRunRange.length)
                string.forEachSpan(in: runRange) { span, range in
                    func inlineFrame(size: CGSize, ascent: CGFloat) -> CGRect {
                        let xOffset = CTLineGetOffsetForStringIndex(line, range.location, nil)
                        let baselineOffset = CGFloat(span.face.baseline ?? 0)
                        let origin = CGPoint(x: workingLineOrigin.x + xOffset, y: workingLineOrigin.y + fontLineHeight + baselineOffset - ascent)
                        return positionAttachment(CGRect(origin: origin, size: size))
                    }

                    if let (id, dimensions) = span.image {
                        var imageFrame = CGRect(origin: CGPoint(), size: dimensions)

                        let xOffset = CTLineGetOffsetForStringIndex(line, CTRunGetStringRange(run).location, nil)
                        let yOffset = fontLineHeight.isZero ? 0.0 : floorToScreenPixels(System.backingScale, (fontLineHeight - imageFrame.size.height) / 2.0)
                        imageFrame.origin = imageFrame.origin.offsetBy(dx: workingLineOrigin.x + xOffset, dy: workingLineOrigin.y + yOffset)

                        imageFrame = positionAttachment(imageFrame)
                        lineImageItems.append(InstantPageTextImageItem(frame: imageFrame, range: range, id: MediaId(namespace: Namespaces.Media.CloudFile, id: id)))
                    } else if let attachment = span.formula {
                        if trueLineBox {
                            let formulaAscent = attachment.rendered.size.height - attachment.rendered.descent
                            lineAscent = max(lineAscent, formulaAscent)
                            lineDescent = max(lineDescent, attachment.rendered.descent)
                        }
                        let formulaFrame = inlineFrame(size: attachment.rendered.size, ascent: attachment.rendered.ascent)
                        lineFormulaItems.append(InstantPageTextFormulaItem(frame: formulaFrame, range: range, attachment: attachment))
                    } else if let attachment = span.button {
                        if trueLineBox {
                            lineAscent = max(lineAscent, attachment.ascent - lineBoxTopInset)
                            lineDescent = max(lineDescent, attachment.descent - baselineToNextTopSlack)
                        }
                        let buttonFrame = inlineFrame(size: attachment.size, ascent: attachment.ascent)
                        lineButtonItems.append(InstantPageTextButtonItem(frame: buttonFrame, range: range, attachment: attachment))
                    } else if let emoji = span.emoji {
                        let lowerX = CTLineGetOffsetForStringIndex(line, range.location, nil)
                        let upperX = CTLineGetOffsetForStringIndex(line, range.location + range.length, nil)
                        let runFont = span.font ?? metricFont ?? NSFont.systemFont(ofSize: 17.0)
                        let itemSize = runFont.ascender - runFont.descender + 4.0 * runFont.pointSize / 17.0
                        pendingEmojiItems.append(PendingInstantPageTextEmojiItem(
                            xOffset: min(lowerX, upperX),
                            range: range,
                            emoji: emoji,
                            size: itemSize,
                            textColor: span.color
                        ))
                    }
                }
            }

            let lineBaselineOffset = trueLineBox ? max(0.0, lineAscent - fontLineHeight) : 0.0
            let baselineY = workingLineOrigin.y + fontLineHeight + lineBaselineOffset
            let lineEmojiItems = pendingEmojiItems.map { item in
                InstantPageTextEmojiItem(
                    frame: CGRect(
                        x: workingLineOrigin.x + item.xOffset,
                        y: floorToScreenPixels(System.backingScale, baselineY - fontLineHeight / 2.0 - item.size / 2.0),
                        width: item.size,
                        height: item.size
                    ),
                    range: item.range,
                    emoji: item.emoji,
                    textColor: item.textColor
                )
            }
            if trueLineBox {
                if !lineBaselineOffset.isZero {
                    for index in lineImageItems.indices {
                        lineImageItems[index].frame = lineImageItems[index].frame.offsetBy(dx: 0.0, dy: lineBaselineOffset)
                    }
                    for index in lineFormulaItems.indices {
                        lineFormulaItems[index].frame = lineFormulaItems[index].frame.offsetBy(dx: 0.0, dy: lineBaselineOffset)
                    }
                    for index in lineButtonItems.indices {
                        lineButtonItems[index].frame = lineButtonItems[index].frame.offsetBy(dx: 0.0, dy: lineBaselineOffset)
                    }
                }

                extraDescent = max(0.0, lineDescent - baselineToNextTopSlack)
                let baselineY = workingLineOrigin.y + lineAscent
                for imageItem in lineImageItems {
                    extraDescent = max(extraDescent, imageItem.frame.maxY - (baselineY + baselineToNextTopSlack))
                }
            }

            let hasVariableHeightAttachment = !lineImageItems.isEmpty
                || !lineFormulaItems.isEmpty
                || !lineButtonItems.isEmpty
            if !trueLineBox && hasVariableHeightAttachment,
               text.substring(with: lineRange).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                extraDescent += max(6.0, fontLineSpacing / 2.0)
            }

            if !minimizeWidth && lineCharacterCount > 1 {
                let overflowTolerance = 1.0 / max(1.0, System.backingScale)
                let availableMinX = workingLineOrigin.x - overflowTolerance
                let availableMaxX = workingLineOrigin.x + currentMaxWidth + overflowTolerance
                let overflowingButtonItem = lineButtonItems
                    .filter {
                        $0.range.lowerBound > lastIndex
                            && ($0.frame.minX < availableMinX || $0.frame.maxX > availableMaxX)
                    }
                    .min(by: { $0.range.lowerBound < $1.range.lowerBound })
                if let overflowingButtonItem {
                    indexOffset = -(lastIndex + lineCharacterCount - overflowingButtonItem.range.lowerBound)
                    continue
                }
            }
            
            if !minimizeWidth && !hadIndexOffset && lineCharacterCount > 1 && lineWidth > currentMaxWidth + 5.0 {
                if let imageItem = lineImageItems.last {
                    indexOffset = -(lastIndex + lineCharacterCount - imageItem.range.lowerBound)
                    continue
                } else if let formulaItem = lineFormulaItems.last, formulaItem.range.lowerBound > lastIndex {
                    indexOffset = -(lastIndex + lineCharacterCount - formulaItem.range.lowerBound)
                    continue
                }
            }
            
            var strikethroughItems: [InstantPageTextStrikethroughItem] = []
            var markedItems: [InstantPageTextMarkedItem] = []
            var anchorItems: [InstantPageTextAnchorItem] = []
            var spoilerItems: [InstantPageTextSpoilerItem] = []
            let emojiItems = lineEmojiItems

            var spoilerFrameHeight = fontLineHeight
            if trueLineBox {
                var typographicDescent: CGFloat = 0.0
                var typographicLeading: CGFloat = 0.0
                _ = CTLineGetTypographicBounds(line, nil, &typographicDescent, &typographicLeading)
                spoilerFrameHeight += ceil(typographicDescent - typographicLeading) + 2.0
            }

            string.spoilers(in: lineRange) { range in
                let lowerX = CTLineGetOffsetForStringIndex(line, range.location, nil)
                let upperX = CTLineGetOffsetForStringIndex(line, range.location + range.length, nil)
                let leading = floor(min(lowerX, upperX))
                let trailing = ceil(max(lowerX, upperX))
                let frame = CGRect(x: workingLineOrigin.x + leading, y: workingLineOrigin.y + lineBaselineOffset,
                                   width: trailing - leading, height: spoilerFrameHeight)
                spoilerItems.append(InstantPageTextSpoilerItem(frame: frame, range: range))
            }
            func decorationFrame(for range: NSRange, height: CGFloat, delta: CGFloat = 0.0) -> CGRect {
                let lower = floor(CTLineGetOffsetForStringIndex(line, range.location, nil))
                let upper = ceil(CTLineGetOffsetForStringIndex(line, range.location + range.length, nil))
                let x = lower < upper ? lower : upper
                return CGRect(x: workingLineOrigin.x + x, y: workingLineOrigin.y + lineBaselineOffset + delta,
                              width: abs(upper - lower), height: height)
            }
            string.forEachSpan(in: lineRange) { span, range in
                if span.strike {
                    let color = span.color ?? .black
                    strikethroughItems.append(.init(frame: decorationFrame(for: range, height: fontLineHeight), color: color))
                }
                if let color = span.marker {
                    let frame: CGRect
                    if let offset = span.face.baseline {
                        let height = floorToScreenPixels(System.backingScale, fontLineHeight * 0.85)
                        frame = decorationFrame(for: range, height: height, delta: CGFloat(offset) * 0.6)
                    } else {
                        frame = decorationFrame(for: range, height: fontLineHeight)
                    }
                    markedItems.append(.init(frame: frame, color: color))
                }
                if let anchor = span.anchor { anchorItems.append(anchor) }
            }
            
            if !anchorItems.isEmpty {
                hasAnchors = true
            }
            
            if hadExtraDescent && extraDescent > 0 {
                workingLineOrigin.y += fontLineSpacing
            }

            var lineCharacterRects: [CGRect]? = nil
            if computeRevealCharacterRects {
                var rects = [CGRect](repeating: CGRect.zero, count: lineCharacterCount)
                for run in glyphRuns {
                    let glyphCount = CTRunGetGlyphCount(run)
                    if glyphCount == 0 {
                        continue
                    }
                    var glyphs = [CGGlyph](repeating: 0, count: glyphCount)
                    CTRunGetGlyphs(run, CFRangeMake(0, glyphCount), &glyphs)
                    var positions = [CGPoint](repeating: .zero, count: glyphCount)
                    CTRunGetPositions(run, CFRangeMake(0, glyphCount), &positions)
                    var stringIndices = [CFIndex](repeating: 0, count: glyphCount)
                    CTRunGetStringIndices(run, CFRangeMake(0, glyphCount), &stringIndices)
                    let attributes = CTRunGetAttributes(run) as NSDictionary
                    guard let runFont = attributes[kCTFontAttributeName as String] else {
                        continue
                    }
                    let ctFont = runFont as! CTFont
                    var boundingRects = [CGRect](repeating: .zero, count: glyphCount)
                    CTFontGetBoundingRectsForGlyphs(ctFont, .default, &glyphs, &boundingRects, glyphCount)
                    for i in 0 ..< glyphCount {
                        let charIndex = stringIndices[i] - lineRange.location
                        if charIndex >= 0 && charIndex < lineCharacterCount {
                            let pos = positions[i]
                            let bbox = boundingRects[i]
                            rects[charIndex] = CGRect(
                                x: pos.x + bbox.origin.x,
                                y: pos.y + bbox.origin.y,
                                width: bbox.width,
                                height: bbox.height
                            )
                        }
                    }
                }
                func recordAttachment(frame: CGRect, range: NSRange) {
                    let index = range.location - lineRange.location
                    if rects.indices.contains(index) {
                        rects[index] = CGRect(x: frame.minX - workingLineOrigin.x, y: 0, width: frame.width, height: frame.height)
                    }
                }
                for emoji in emojiItems {
                    recordAttachment(frame: emoji.frame, range: emoji.range)
                }
                for image in lineImageItems {
                    recordAttachment(frame: image.frame, range: image.range)
                }
                lineCharacterRects = rects
            }

            let height = trueLineBox ? lineAscent : (!fontLineHeight.isZero ? fontLineHeight : maxImageHeight)
            let textLine = InstantPageTextLine(line: line, range: lineRange, frame: CGRect(x: workingLineOrigin.x, y: workingLineOrigin.y, width: lineWidth, height: height), strikethroughItems: strikethroughItems, markedItems: markedItems, imageItems: lineImageItems, formulaItems: lineFormulaItems, buttonItems: lineButtonItems, anchorItems: anchorItems, spoilerItems: spoilerItems, emojiItems: emojiItems, isRTL: isRTL, characterRects: lineCharacterRects)
            
            lines.append(textLine)
            hasImages = hasImages || !lineImageItems.isEmpty
            
            if lineWidth > maxLineWidth {
                maxLineWidth = lineWidth
            }
            
            workingLineOrigin.x = 0.0
            workingLineOrigin.y += (trueLineBox ? lineAscent + fontLineSpacing + scriptMetrics.extraLineSpacing : standardLineAdvance) + extraDescent
            currentLineOrigin = workingLineOrigin
            
            lastIndex += lineCharacterCount
            
            if stop {
                break
            }
        } else {
            break
        }
    }
    
    var height: CGFloat = 0.0
    if !lines.isEmpty && !(string.string == "\u{200b}" && hasAnchors) {
        height = lines.last!.frame.maxY + extraDescent + fontDescentBelowBaseline + scriptMetrics.extraDescent
    }
    
    let requiresScroll = hasImages && maxLineWidth > boundingWidth + 10.0
    let textWidth = requiresScroll || (fitToWidth && alignment == .natural) ? maxLineWidth : boundingWidth
    let size = CGSize(width: textWidth, height: height)
    var inlineImageHeights: [CGFloat] = []
    if webpage != nil && hasImages {
        for line in lines {
            for image in line.imageItems where media[image.id] is TelegramMediaFile {
                inlineImageHeights.append(image.frame.height)
            }
        }
    }

    guard !requiresScroll else { return (nil, inlineImageHeights, size) }
    let textItem = InstantPageTextItem(frame: CGRect(origin: offset, size: size), text: string, label: label, alignment: alignment, lines: lines)
    return (textItem, inlineImageHeights, size)
}

func instantPageRunDelegate(ascent: CGFloat, descent: CGFloat, width: CGFloat) -> CTRunDelegate? {
    struct Extent {
        let ascent: CGFloat
        let descent: CGFloat
        let width: CGFloat
    }
    let extent = UnsafeMutablePointer<Extent>.allocate(capacity: 1)
    extent.initialize(to: Extent(ascent: ascent, descent: descent, width: width))
    var callbacks = CTRunDelegateCallbacks(version: kCTRunDelegateVersion1, dealloc: { pointer in
        pointer.assumingMemoryBound(to: Extent.self).deallocate()
    }, getAscent: { pointer -> CGFloat in
        return pointer.assumingMemoryBound(to: Extent.self).pointee.ascent
    }, getDescent: { pointer -> CGFloat in
        return pointer.assumingMemoryBound(to: Extent.self).pointee.descent
    }, getWidth: { pointer -> CGFloat in
        return pointer.assumingMemoryBound(to: Extent.self).pointee.width
    })
    return CTRunDelegateCreate(&callbacks, extent)
}

private func formulaText(_ attachment: InstantPageMathAttachment, styleStack: InstantPageTextStyleStack, url: InstantPageUrlItem?) -> InstantPageText {
    let delegate = instantPageRunDelegate(ascent: attachment.rendered.ascent, descent: attachment.rendered.descent, width: attachment.rendered.size.width)
    var span = styleStack.span(" ", url: url)
    span.face.metrics = delegate
    span.formula = attachment
    return InstantPageText(span)
}

private extension CGSize {
    func fittedToWidthOrSmaller(_ width: CGFloat) -> CGSize {
        let scale = min(1.0, width / max(1.0, self.width))
        return CGSize(width: floor(self.width * scale), height: floor(self.height * scale))
    }
}
