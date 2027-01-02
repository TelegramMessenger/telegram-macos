import Foundation
import TelegramRust

public struct PlatformPDFLayout {
    public let page: CGSize
    public let margin: CGFloat
    public let maximumPages: Int
    public let maximumBytes: Int

    public var isValid: Bool {
        page.width.isFinite && page.height.isFinite && margin.isFinite && margin >= 0
            && page.width > 2 * margin && page.height > 2 * margin && maximumPages > 0 && maximumBytes > 0
    }

    public init(page: CGSize, margin: CGFloat, maximumPages: Int, maximumBytes: Int) {
        (self.page, self.margin, self.maximumPages, self.maximumBytes) = (page, margin, maximumPages, maximumBytes)
    }
}

public enum PlatformPDFAlignment: UInt32 {
    case leading, center, trailing
}

public struct PlatformPDFFont: Hashable {
    public let name: String?
    public let size: CGFloat
    public let isBold: Bool
    public let isItalic: Bool
    public let isMonospaced: Bool

    public init(name: String? = nil, size: CGFloat, isBold: Bool = false, isItalic: Bool = false, isMonospaced: Bool = false) {
        (self.name, self.size) = (name, size)
        (self.isBold, self.isItalic, self.isMonospaced) = (isBold, isItalic, isMonospaced)
    }
}

public protocol PlatformPDFFontValue {
    var pdfFont: PlatformPDFFont { get }
}

public protocol PlatformPDFColorValue {
    var pdfColor: PlatformColor { get }
}

extension PlatformPDFFont: PlatformPDFFontValue {
    public var pdfFont: PlatformPDFFont { self }
}

extension PlatformColor: PlatformPDFColorValue {
    public var pdfColor: PlatformColor { self }
}

public struct PortablePDF {
    private var input: [UInt8] = []
    private var named: [PlatformPDFFont] = []
    private var numbers: [PlatformPDFFont: Int] = [:]

    public static func needsShaping(_ text: String) -> Bool {
        let text = Array(text.utf8)
        return telegram_pdf_write(0, text, text.count).bytes != nil
    }

    static func document(of text: NSAttributedString, layout: PlatformPDFLayout, fonts: PlatformFonts) -> Data? {
        guard let fonts = fonts as? InstalledFonts, layout.isValid, text.length <= 4_000_000 else { return nil }
        var pdf = Self(), end = 0
        let characters = Array(text.string.utf8)
        pdf.add([layout.page.width, layout.page.height, layout.margin])
        for count in [layout.maximumPages, layout.maximumBytes, characters.count] { pdf.input.append(littleEndian: Int64(count)) }
        pdf.input += characters
        while end < text.length {
            var range = NSRange(location: 0, length: 0)
            let attributes = text.attributes(at: end, effectiveRange: &range)
            end = NSMaxRange(range)
            pdf.add(attributes, until: end)
        }
        for font in pdf.named {
            let flags: [(Bool, UInt32)] = [(font.isBold, 1), (font.isItalic, 2), (font.isMonospaced, 4), (font.name != nil, 8)]
            pdf.add([flags.reduce(0) { $0 | ($1.0 ? $1.1 : 0) }])
            pdf.input.append(counted: (font.name ?? "").utf8)
        }
        return telegram_pdf_write(fonts.id, pdf.input, pdf.input.count).bytes.map { Data($0) }
    }

    private mutating func add(_ words: [UInt32]) {
        for word in words { input.append(littleEndian: word) }
    }

    private mutating func add(_ numbers: [CGFloat]) {
        for number in numbers { input.append(littleEndian: Double(number).bitPattern) }
    }

    private mutating func add(_ attributes: [NSAttributedString.Key: Any], until end: Int) {
        func value(_ key: String) -> Any? { attributes[NSAttributedString.Key(key)] }
        func number(_ key: String) -> CGFloat {
            let found = value(key)
            let number = (found as? CGFloat) ?? (found as? Double).map { CGFloat($0) } ?? (found as? Int).map { CGFloat($0) }
            return number ?? (found as? NSNumber).map { CGFloat($0.doubleValue) } ?? 0
        }
        func color(_ key: String) -> [CGFloat]? {
            guard let color = (value(key) as? PlatformPDFColorValue)?.pdfColor, color.alpha > 0 else { return nil }
            return (0 ..< 3).map { color.components[color.components.count < 3 ? 0 : $0] }
        }
        func isSet(_ key: String) -> Bool { number(key).isFinite && number(key) != 0 }
        let font = (value("NSFont") as? PlatformPDFFontValue)?.pdfFont ?? PlatformPDFFont(size: 12)
        let key = PlatformPDFFont(name: font.name, size: 1, isBold: font.isBold, isItalic: font.isItalic, isMonospaced: font.isMonospaced)
        let index = numbers[key] ?? named.count, background = color("NSBackgroundColor")
        if index == named.count {
            named.append(key)
            numbers[key] = index
        }
        let alignment = attributes.values.lazy.compactMap { $0 as? PlatformPDFAlignment }.first ?? .leading
        let flags: [(Bool, UInt32)] = [(font.isItalic, 1), (background != nil, 2), (isSet("NSUnderline"), 4), (isSet("NSStrikethrough"), 8)]
        add([UInt32(clamping: end), UInt32(clamping: index), flags.reduce(alignment.rawValue << 4) { $0 | ($1.0 ? $1.1 : 0) }])
        add([font.size, number("NSBaselineOffset"), number("NSKern")] + (color("NSColor") ?? [0, 0, 0]) + (background ?? [0, 0, 0]))
    }
}
