import AppKit

public struct DocumentTextAttachment: Codable {
    public static let maximumBytes = DocumentLimits.maximumRichTextBytes
    public static let maximumCount = DocumentLimits.maximumRuns
    public let data: Data
    public let filename: String
    public let preview: DocumentImagePreview?

    public init(data: Data, filename: String, preview: DocumentImagePreview? = nil) {
        self.data = data
        self.filename = filename
        self.preview = preview
    }

    public var isValid: Bool {
        data.count <= Self.maximumBytes && (preview?.isValid ?? true) && (preview?.data.count ?? 0) <= Self.maximumBytes - data.count && !filename.isEmpty && filename.utf8.count <= 1024 && filename != "." && filename != ".." && !filename.contains(where: { $0 == "/" || $0 == "\\" || $0 == ":" || $0 == "\0" })
    }
}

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

public struct DocumentTextRun: Codable {
    public let location: Int
    public let length: Int
    public var fontName: String?
    public var fontSize: Double?
    public var bold: Bool
    public var italic: Bool
    public var underline: Int?
    public var strikethrough: Int?
    public var foreground: [Double]?
    public var background: [Double]?
    public var link: String?
    public var alignment: Int?
    public var attachment: DocumentTextAttachment?

    public init(location: Int, length: Int, fontName: String? = nil, fontSize: Double? = nil, bold: Bool = false, italic: Bool = false, underline: Int? = nil, strikethrough: Int? = nil, foreground: [Double]? = nil, background: [Double]? = nil, link: String? = nil, alignment: Int? = nil, attachment: DocumentTextAttachment? = nil) {
        self.location = location
        self.length = length
        self.fontName = fontName
        self.fontSize = fontSize
        self.bold = bold
        self.italic = italic
        self.underline = underline
        self.strikethrough = strikethrough
        self.foreground = foreground
        self.background = background
        self.link = link
        self.alignment = alignment
        self.attachment = attachment
    }
}

public struct DocumentAttributedText: Codable {
    public let text: String
    public let runs: [DocumentTextRun]
    public let isValid: Bool

    private enum CodingKeys: String, CodingKey { case text, runs }

    public init(text: String, runs: [DocumentTextRun]) {
        self.text = text
        self.runs = runs
        self.isValid = Self.validate(text: text, runs: runs)
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(text: try container.decode(String.self, forKey: .text), runs: try container.decode([DocumentTextRun].self, forKey: .runs))
    }

    private static func validate(text: String, runs: [DocumentTextRun]) -> Bool {
        guard text.utf16.count <= DocumentLimits.maximumTextUnits, runs.count <= DocumentLimits.maximumRuns else { return false }
        let units = Array(text.utf16)
        func boundary(_ index: Int) -> Bool {
            index == 0 || index == units.count || !(0xdc00 ... 0xdfff).contains(units[index]) || !(0xd800 ... 0xdbff).contains(units[index - 1])
        }
        func color(_ value: [Double]?) -> Bool {
            guard let value else { return true }
            return value.count == 4 && value.allSatisfy { $0.isFinite && $0 >= 0 && $0 <= 1 }
        }
        var end = 0
        var attachmentBytes = 0
        var attachmentCount = 0
        for run in runs {
            guard run.location >= end, run.location <= units.count, run.length > 0, run.length <= units.count - run.location, boundary(run.location), boundary(run.location + run.length), (run.fontName?.utf8.count ?? 0) <= 256, (run.link?.utf8.count ?? 0) <= 8192, color(run.foreground), color(run.background) else { return false }
            if let size = run.fontSize, !size.isFinite || size < 1 || size > 512 { return false }
            if let alignment = run.alignment, ![0, 1, 2, 3, 4].contains(alignment) { return false }
            if let underline = run.underline, underline < 0 || underline > 0xffff { return false }
            if let strikethrough = run.strikethrough, strikethrough < 0 || strikethrough > 0xffff { return false }
            if let attachment = run.attachment {
                guard attachment.isValid, run.length == 1, units[run.location] == 0xfffc, attachment.data.count <= DocumentTextAttachment.maximumBytes - attachmentBytes else { return false }
                attachmentBytes += attachment.data.count
                guard (attachment.preview?.data.count ?? 0) <= DocumentTextAttachment.maximumBytes - attachmentBytes else { return false }
                attachmentBytes += attachment.preview?.data.count ?? 0
                attachmentCount += 1
                guard attachmentCount <= DocumentTextAttachment.maximumCount else { return false }
            }
            end = run.location + run.length
        }
        return true
    }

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
    public let foreground: NSColor?
    public let background: NSColor?
    public let underline: Int?
    public let strikethrough: Int?
    public let link: String?
    public let alignment: NSTextAlignment?
    public let attachment: NSTextAttachment?

    fileprivate init(_ source: NSString, _ range: NSRange, _ run: DocumentTextRun? = nil) {
        func color(_ value: [Double]) -> NSColor {
            NSColor(deviceRed: value[0], green: value[1], blue: value[2], alpha: value[3])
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
