import Foundation
import TelegramRust

open class InstalledFonts: PlatformFonts {
    let id: UInt64

    public init(directories: [String], emoji: [String], text: [String], fallbacks: [String] = [], printed: [String], monospaced: [String]) {
        var input: [UInt8] = []
        for names in [directories, emoji, text, fallbacks, printed, monospaced] {
            input.append(littleEndian: UInt32(names.count))
            for name in names { input.append(counted: name.utf8) }
        }
        id = telegram_installed_fonts_open(0, input, input.count).id
    }

    deinit { _ = loom_bridge_free(id) }

    public final func typeface(named name: String?, size: CGFloat) -> PlatformTypeface { InstalledTypeface(fonts: self, name: name, size: size) }
}

private final class InstalledTypeface: PlatformTypeface {
    private let fonts: InstalledFonts, name: String?, size: CGFloat
    private var missing: PlatformTypeface { Platform.headless().fonts.typeface(named: name, size: size) }
    private lazy var glyphNames: [String] = {
        let input = request()
        guard var names = telegram_installed_fonts_glyph_names(fonts.id, input, input.count).bytes.map(TelegramRustReader.init) else { return [] }
        var found: [String] = []
        while let name = names.string() { found.append(name) }
        return found
    }()

    init(fonts: InstalledFonts, name: String?, size: CGFloat) { (self.fonts, self.name, self.size) = (fonts, name, size) }

    var glyphCount: Int { glyphNames.count }

    func glyphName(_ glyph: UInt16) -> String? {
        let index = Int(glyph)
        return index < glyphCount && !glyphNames[index].isEmpty ? glyphNames[index] : nil
    }

    func runs(in text: String) -> [(font: String, glyphs: [UInt16])] {
        guard var shaped = shaped(text), shaped.f64() != nil else { return missing.runs(in: text) }
        var runs: [(font: String, glyphs: [UInt16])] = []
        while let font = shaped.string(), let count = shaped.items(of: 2) {
            runs.append((font, (0 ..< count).compactMap { _ in shaped.word(UInt16.self) }))
        }
        return runs
    }

    func width(of text: String) -> CGFloat {
        guard var shaped = shaped(text), let width = shaped.f64() else { return missing.width(of: text) }
        return CGFloat(width) * size
    }

    private func request(_ text: String = "") -> [UInt8] {
        var input: [UInt8] = []
        input.append(littleEndian: UInt32(name == nil ? 0 : 1))
        if let name { input.append(counted: name.utf8) }
        return input + text.utf8
    }

    private func shaped(_ text: String) -> TelegramRustReader? {
        let input = request(text)
        return telegram_installed_fonts_text(fonts.id, input, input.count).bytes.map(TelegramRustReader.init)
    }
}
