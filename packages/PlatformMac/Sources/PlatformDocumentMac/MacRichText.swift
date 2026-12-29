import AppKit

public struct MacRichText {
    public enum Format {
        case rtf, rtfd, html
    }

    public struct Run {
        public let range: NSRange
        public let font: (name: String, size: Double, isBold: Bool, isItalic: Bool, isMonospaced: Bool)?
        public let underline: Int?
        public let strikethrough: Int?
        public let foreground: [Double]?
        public let background: [Double]?
        public let link: String?
        public let alignment: Int?
        public let attachment: (contents: Data?, name: String?)?
    }

    private let source: NSAttributedString

    public init(_ source: NSAttributedString) { self.source = source }

    public init?(data: Data, formats: [Format], catching: (@escaping () -> Void) -> Bool) {
        var result: NSAttributedString?
        let completed = catching {
            for format in formats where result == nil {
                result = try? NSAttributedString(data: data, options: format.options, documentAttributes: nil)
            }
        }
        guard completed, let result else { return nil }
        source = result
    }

    public var text: String { source.string }

    public var attachments: [Range<Int>] {
        var ranges: [Range<Int>] = []
        source.enumerateAttribute(.attachment, in: NSRange(location: 0, length: source.length)) { value, range, _ in
            if value != nil { ranges.append(range.location ..< range.location + range.length) }
        }
        return ranges
    }

    public func removing(_ ranges: [Range<Int>]) -> MacRichText {
        let result = NSMutableAttributedString(attributedString: source)
        for range in ranges.reversed() { result.deleteCharacters(in: NSRange(range)) }
        return MacRichText(result)
    }

    public func visitRuns(_ visit: (Run) -> Bool) {
        source.enumerateAttributes(in: NSRange(location: 0, length: source.length)) { attributes, range, stop in
            stop.pointee = ObjCBool(!visit(Run(range: range, attributes: attributes)))
        }
    }
}

private extension MacRichText.Format {
    var options: [NSAttributedString.DocumentReadingOptionKey: Any] {
        switch self {
        case .rtf: return [.documentType: NSAttributedString.DocumentType.rtf]
        case .rtfd: return [.documentType: NSAttributedString.DocumentType.rtfd]
        case .html: return [.documentType: NSAttributedString.DocumentType.html, .characterEncoding: String.Encoding.utf8.rawValue]
        }
    }
}

private extension MacRichText.Run {
    init(range: NSRange, attributes: [NSAttributedString.Key: Any]) {
        self.range = range
        font = (attributes[.font] as? NSFont).map { font in
            let traits = NSFontManager.shared.traits(of: font)
            return (font.fontName, Double(font.pointSize), traits.contains(.boldFontMask), traits.contains(.italicFontMask), font.fontDescriptor.symbolicTraits.contains(.monoSpace))
        }
        underline = (attributes[.underlineStyle] as? NSNumber)?.intValue
        strikethrough = (attributes[.strikethroughStyle] as? NSNumber)?.intValue
        foreground = Self.components(attributes[.foregroundColor])
        background = Self.components(attributes[.backgroundColor])
        link = (attributes[.link] as? URL)?.absoluteString ?? (attributes[.link] as? String)
        alignment = (attributes[.paragraphStyle] as? NSParagraphStyle).flatMap { [.left, .center, .right, .justified, .natural].firstIndex(of: $0.alignment) }
        attachment = (attributes[.attachment] as? NSTextAttachment).map { value in
            guard let file = value.fileWrapper, file.isRegularFile else { return (nil, nil) }
            return (file.regularFileContents, file.filename ?? file.preferredFilename)
        }
    }

    static func components(_ value: Any?) -> [Double]? {
        (value as? NSColor)?.usingColorSpace(.deviceRGB).map { [Double($0.redComponent), Double($0.greenComponent), Double($0.blueComponent), Double($0.alphaComponent)] }
    }
}
