import Foundation

public protocol PlatformTypeface: AnyObject {
    var glyphCount: Int { get }
    func glyphName(_ glyph: UInt16) -> String?
    func runs(in text: String) -> [(font: String, glyphs: [UInt16])]
    func width(of text: String) -> CGFloat
}

public extension PlatformTypeface {
    func glyphCount(in text: String) -> Int { runs(in: text).reduce(0) { $0 + $1.glyphs.count } }
    func renders(_ text: String) -> Bool {
        let runs = runs(in: text)
        return !runs.isEmpty && !runs.contains { $0.font.contains("LastResort") }
    }
}

public protocol PlatformFonts {
    func typeface(named name: String?, size: CGFloat) -> PlatformTypeface
    func nativeFont(named name: String?, size: CGFloat, bold: Bool, italic: Bool) -> AnyObject?
}

public extension PlatformFonts {
    func nativeFont(named name: String?, size: CGFloat, bold: Bool, italic: Bool) -> AnyObject? { nil }
}

public extension PlatformServicing {
    var fonts: PlatformFonts { HeadlessFonts() }
}

struct HeadlessFonts: PlatformFonts {
    private final class Typeface: PlatformTypeface {
        let name: String, size: CGFloat
        init(name: String, size: CGFloat) { (self.name, self.size) = (name, size) }
        var glyphCount: Int { 0 }
        func glyphName(_ glyph: UInt16) -> String? { nil }
        func runs(in text: String) -> [(font: String, glyphs: [UInt16])] { text.isEmpty ? [] : [(name, text.map { _ in 1 })] }
        func width(of text: String) -> CGFloat { size * CGFloat(text.count) }
    }

    func typeface(named name: String?, size: CGFloat) -> PlatformTypeface { Typeface(name: name ?? "System", size: size) }
}
