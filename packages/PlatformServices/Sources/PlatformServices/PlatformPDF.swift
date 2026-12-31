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
    private static let maximumRounds = 32, tables = ["head", "maxp", "hhea", "hmtx", "cmap", "GSUB", "GPOS", "OS/2", "post", "name", "loca", "cvt ", "fpgm", "prep"]

    private let fonts: PlatformFonts
    private let files: PlatformRegularFiles
    private var input: [UInt8] = []
    private var named: [PlatformPDFFont] = []
    private var numbers: [PlatformPDFFont: Int] = [:]
    private var places: [PlatformFontFile: UInt32] = [:], faces: [OpenTypeFace] = []

    public static func needsShaping(_ text: String) -> Bool {
        let text = Array(text.utf8)
        return telegram_pdf_write(1, text, text.count).bytes != nil
    }

    static func document(of text: NSAttributedString, layout: PlatformPDFLayout, fonts: PlatformFonts, files: PlatformRegularFiles) -> Data? {
        guard layout.isValid, text.length <= 4_000_000 else { return nil }
        var pdf = Self(fonts: fonts, files: files), end = 0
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
        for _ in 0 ..< maximumRounds {
            guard let output = telegram_pdf_write(0, pdf.input, pdf.input.count).bytes else { return nil }
            guard output.first == 0 else { return Data(output) }
            for at in stride(from: 1, to: output.count, by: 12) {
                let (index, question, count) = (Int(OpenTypeCodec.readU32(output, at)), OpenTypeCodec.readU32(output, at + 4), OpenTypeCodec.readU32(output, at + 8))
                guard count == 0 ? pdf.answer(question, for: index) : pdf.outline(of: index, at: question, count: count) else { return nil }
            }
        }
        return nil
    }

    private init(fonts: PlatformFonts, files: PlatformRegularFiles) { (self.fonts, self.files) = (fonts, files) }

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

    private mutating func answer(_ question: UInt32, for index: Int) -> Bool {
        guard named.indices.contains(index) else { return false }
        let file = file(for: question, named[index])
        guard let file, places[file] == nil else {
            add([UInt32(index), question, file.flatMap { places[$0] } ?? .max, 0])
            return true
        }
        let found = InstalledFonts.faces(file.path, files: files)
        let tables = found.indices.contains(file.face) ? found[file.face].pack(Self.tables, large: "glyf") : []
        let isUsable = telegram_pdf_write(2, tables, tables.count).bytes != nil
        places[file] = isUsable ? UInt32(faces.count) : .max
        add([UInt32(index), question, places[file] ?? .max, isUsable ? UInt32(tables.count) : 0])
        if isUsable {
            faces.append(found[file.face])
            input += tables
        }
        return true
    }

    private mutating func outline(of place: Int, at start: UInt32, count: UInt32) -> Bool {
        guard faces.indices.contains(place), let part = faces[place].part("glyf", at: Int(start), count: Int(count)) else { return false }
        add([UInt32(place), start, UInt32.max - 1, count])
        input += part
        return true
    }

    private func file(for question: UInt32, _ font: PlatformPDFFont) -> PlatformFontFile? {
        switch question {
        case .max: return fonts.fontFile(for: font)
        case .max - 1: return fonts.fontFile(for: PlatformPDFFont(size: 1, isMonospaced: font.isMonospaced))
        default: return Unicode.Scalar(question).flatMap { fonts.fontFile(containing: $0, for: font) }
        }
    }
}
