import Foundation

public final class InstalledFonts: PlatformFonts {
    struct Face {
        let file: PlatformFontFile
        let names: (family: [String], style: [String], postScript: [String])
        let hasOutlines: Bool
    }

    private struct Place: Hashable {
        let path: String
        let face: Int
    }

    private static let emojiName = "AppleColorEmoji"
    private let directories: [String]
    private let emojiFamilies: [String]
    private let textFamilies: [String]
    private let fallbackFamilies: [String]
    private let lock = NSLock()
    private var places: [String: Place]?
    private var listed: [Face] = []
    private var fonts: [Place: OpenTypeFont?] = [:]

    public init(directories: [String], emoji: [String], text: [String], fallbacks: [String] = []) {
        (self.directories, emojiFamilies, textFamilies, fallbackFamilies) = (directories, emoji, text, fallbacks)
    }

    public func typeface(named name: String?, size: CGFloat) -> PlatformTypeface {
        let isEmoji = name == Self.emojiName
        let (text, emoji) = lock.withLock { () -> (Typeface.Source?, Typeface.Source?) in
            let places = installed(), others = places.keys.filter { $0.lowercased().contains("emoji") }.sorted()
            return (source((isEmoji ? [] : [name].compactMap { $0 }) + textFamilies), source(emojiFamilies + others))
        }
        guard let font = (isEmoji ? emoji : text ?? emoji)?.font else { return Platform.headless().fonts.typeface(named: name, size: size) }
        let fallbacks = fallbackFamilies.lazy.compactMap { [self] family in lock.withLock { source([family]) } }
        return Typeface(font: font, isEmoji: isEmoji, text: text, emoji: emoji.map { (Self.emojiName, $0.font) }, fallbacks: AnySequence(fallbacks), size: size)
    }

    func installedFaces() -> [Face] {
        lock.withLock {
            _ = installed()
            return listed
        }
    }

    private func source(_ names: [String]) -> Typeface.Source? {
        let places = installed()
        return names.lazy.compactMap { name in places[name].flatMap(self.font).map { (name, $0) } }.first
    }

    private func font(at place: Place) -> OpenTypeFont? {
        if let font = fonts[place] { return font }
        let faces = Self.faces(place.path), font = faces.indices.contains(place.face) ? OpenTypeFont(faces[place.face]) : nil
        fonts[place] = .some(font)
        return font
    }

    private func installed() -> [String: Place] {
        if let places { return places }
        var regular: [String: Place] = [:], styled: [String: Place] = [:], all: [Face] = []
        for directory in directories {
            for file in ((try? FileManager.default.subpathsOfDirectory(atPath: directory)) ?? []).sorted() where ["ttf", "otf", "ttc", "otc"].contains((file as NSString).pathExtension.lowercased()) {
                for (index, face) in Self.faces(directory + "/" + file).enumerated() {
                    let place = Place(path: directory + "/" + file, face: index), names = face.names
                    let isStyled = names.style.contains { style in ["Bold", "Italic", "Oblique"].contains { style.contains($0) } }
                    for name in names.family { if isStyled { styled[name] = styled[name] ?? place } else { regular[name] = regular[name] ?? place } }
                    for name in names.postScript { regular[name] = regular[name] ?? place }
                    all.append(Face(file: PlatformFontFile(path: place.path, face: index), names: names, hasOutlines: face.has("glyf")))
                }
            }
        }
        let found = regular.merging(styled) { place, _ in place }
        places = found
        listed = all
        return found
    }

    static func faces(_ path: String, files: PlatformRegularFiles = PlatformRegularFiles()) -> [OpenTypeFace] {
        let maximumBytes: Int64 = 1 << 28
        #if os(Windows)
        return OpenTypeFace.faces { offset, count in
            let start = UInt64(offset), bytes = files.readFile(path, followLinks: true) { $0 <= maximumBytes ? start..<start + UInt64(count) : 0..<0 }?.bytes
            return bytes?.count == count ? bytes : nil
        }
        #else
        guard let file = files.openReadOnly(path, maximumBytes: maximumBytes, followLinks: true) else { return [] }
        return OpenTypeFace.faces { offset, count in
            var bytes = [UInt8](repeating: 0, count: count)
            return files.readChunk(file, at: Int64(offset), count: count, into: &bytes) == count ? bytes : nil
        }
        #endif
    }

    private final class Typeface: PlatformTypeface {
        typealias Source = (name: String, font: OpenTypeFont)

        private let font: OpenTypeFont
        private let isEmoji: Bool
        private let text: Source?
        private let emoji: Source?
        private let fallbacks: AnySequence<Source>
        private let size: CGFloat

        init(font: OpenTypeFont, isEmoji: Bool, text: Source?, emoji: Source?, fallbacks: AnySequence<Source>, size: CGFloat) {
            (self.font, self.isEmoji, self.text, self.emoji, self.fallbacks, self.size) = (font, isEmoji, text, emoji, fallbacks, size)
        }

        var glyphCount: Int { font.glyphNames.count }

        func glyphName(_ glyph: UInt16) -> String? {
            let index = Int(glyph)
            return index < glyphCount && !font.glyphNames[index].isEmpty ? font.glyphNames[index] : nil
        }

        func runs(in text: String) -> [(font: String, glyphs: [UInt16])] {
            text.reduce(into: []) { runs, character in
                let run = shape(character)
                if let last = runs.last, last.font == run.font { runs[runs.count - 1].glyphs += run.glyphs } else if !run.glyphs.isEmpty { runs.append((run.font, run.glyphs)) }
            }
        }

        func width(of text: String) -> CGFloat { text.reduce(0) { $0 + shape($1).width } * size }

        private func shape(_ character: Character) -> (font: String, glyphs: [UInt16], width: CGFloat) {
            let scalars = character.unicodeScalars
            let isPicture = isEmoji || !scalars.contains("\u{FE0E}") && scalars.contains { $0.properties.isEmojiPresentation || ["\u{200D}", "\u{20E3}", "\u{FE0F}"].contains($0) }
            for source in [AnySequence((isPicture ? [emoji, text] : [text, emoji]).compactMap { $0 }), fallbacks].joined() {
                if let (glyphs, width) = source.font.shape(character) { return (source.name, glyphs, width) }
            }
            let missing = scalars.filter { !$0.properties.isDefaultIgnorableCodePoint }.count
            return ("LastResort", [UInt16](repeating: 1, count: missing), CGFloat(missing))
        }
    }
}
