import AppKit
import DocumentRecords

final class DocumentOpaqueAttachment: NSTextAttachment {
    private var wrapper: FileWrapper?
    let preview: DocumentImagePreview?

    init(_ value: DocumentTextAttachment) {
        preview = value.preview
        wrapper = FileWrapper(regularFileWithContents: value.data)
        wrapper?.filename = value.filename
        wrapper?.preferredFilename = value.filename
        super.init(data: nil, ofType: nil)
    }

    required init?(coder: NSCoder) { return nil }

    override var fileWrapper: FileWrapper? {
        get { wrapper }
        set { wrapper = newValue }
    }

    override var attachmentCell: NSTextAttachmentCellProtocol? {
        get { nil }
        set { }
    }
}

extension DocumentAttributedText {
    public func mapSpans<T>(_ transform: (DocumentTextSpan) -> T) -> [T]? {
        guard isValid else { return nil }
        let source = text as NSString
        var result: [T] = []
        result.reserveCapacity(runs.count)
        var start = 0
        for run in runs {
            if start < run.location {
                result.append(transform(DocumentTextSpan(source, NSRange(start..<run.location))))
            }
            let range = NSRange(location: run.location, length: run.length)
            result.append(transform(DocumentTextSpan(source, range, run)))
            start = NSMaxRange(range)
        }
        if start < source.length {
            result.append(transform(DocumentTextSpan(source, NSRange(start..<source.length))))
        }
        return result
    }
}

public struct DocumentTextSpan {
    public let text: String
    public let font: NSFont?
    public let foreground: CGColor?
    public let background: CGColor?
    public let underline: Int?
    public let strikethrough: Int?
    public let link: String?
    public let alignment: NSTextAlignment?
    public let attachment: NSTextAttachment?

    fileprivate init(_ source: NSString, _ range: NSRange, _ run: DocumentTextRun? = nil) {
        func color(_ value: [Double]) -> CGColor {
            NSColor(deviceRed: value[0], green: value[1], blue: value[2], alpha: value[3]).cgColor
        }
        text = source.substring(with: range)
        font = run?.resolvedFont
        foreground = run?.foreground.map(color)
        background = run?.background.map(color)
        underline = run?.underline
        strikethrough = run?.strikethrough
        link = run?.link
        alignment = run?.alignment.flatMap(NSTextAlignment.init(rawValue:))
        attachment = run?.attachment.map(DocumentOpaqueAttachment.init)
    }
}

extension DocumentTextRun {
    fileprivate var resolvedFont: NSFont? {
        guard fontName != nil || fontSize != nil || bold || italic else { return nil }
        let size = CGFloat(fontSize ?? 12)
        var font = fontName.flatMap { NSFont(name: $0, size: size) } ?? NSFont.systemFont(ofSize: size)
        if bold { font = NSFontManager.shared.convert(font, toHaveTrait: .boldFontMask) }
        if italic { font = NSFontManager.shared.convert(font, toHaveTrait: .italicFontMask) }
        return font
    }
}
