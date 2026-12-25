import Foundation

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

public struct DocumentTextRun: Codable {
    public let location: Int
    public let length: Int
    public var fontName: String?
    public var fontSize: Double?
    public var bold: Bool
    public var italic: Bool
    public var monospaced: Bool
    public var underline: Int?
    public var strikethrough: Int?
    public var foreground: [Double]?
    public var background: [Double]?
    public var link: String?
    public var alignment: Int?
    public var attachment: DocumentTextAttachment?

    public init(location: Int, length: Int, fontName: String? = nil, fontSize: Double? = nil, bold: Bool = false, italic: Bool = false, monospaced: Bool = false, underline: Int? = nil, strikethrough: Int? = nil, foreground: [Double]? = nil, background: [Double]? = nil, link: String? = nil, alignment: Int? = nil, attachment: DocumentTextAttachment? = nil) {
        self.location = location
        self.length = length
        self.fontName = fontName
        self.fontSize = fontSize
        self.bold = bold
        self.italic = italic
        self.monospaced = monospaced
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
        guard runs.count <= DocumentLimits.maximumRuns else { return false }
        var utf16Count = 0
        var hasSurrogate = false
        for b in text.utf8 {
            if b < 0x80 {
                utf16Count += 1
            } else if b >= 0xf0 {
                utf16Count += 2
                hasSurrogate = true
            } else if b >= 0xc0 {
                utf16Count += 1
            }
        }
        guard utf16Count <= DocumentLimits.maximumTextUnits else { return false }
        let needsUnits = hasSurrogate || runs.contains { $0.attachment != nil }
        let units = needsUnits ? Array(text.utf16) : []
        func boundary(_ index: Int) -> Bool {
            !hasSurrogate || index == 0 || index == units.count || !(0xdc00 ... 0xdfff).contains(units[index]) || !(0xd800 ... 0xdbff).contains(units[index - 1])
        }
        func color(_ value: [Double]?) -> Bool {
            guard let value else { return true }
            return value.count == 4 &&
                value[0].isFinite && value[0] >= 0 && value[0] <= 1 &&
                value[1].isFinite && value[1] >= 0 && value[1] <= 1 &&
                value[2].isFinite && value[2] >= 0 && value[2] <= 1 &&
                value[3].isFinite && value[3] >= 0 && value[3] <= 1
        }
        var end = 0
        var attachmentBytes = 0
        var attachmentCount = 0
        for run in runs {
            guard run.location >= end, run.location <= utf16Count, run.length > 0, run.length <= utf16Count - run.location, boundary(run.location), boundary(run.location + run.length), (run.fontName?.utf8.count ?? 0) <= 256, (run.link?.utf8.count ?? 0) <= 8192, color(run.foreground), color(run.background) else { return false }
            if let size = run.fontSize, !size.isFinite || size < 1 || size > 512 { return false }
            if let alignment = run.alignment, alignment < 0 || alignment > 4 { return false }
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
}
