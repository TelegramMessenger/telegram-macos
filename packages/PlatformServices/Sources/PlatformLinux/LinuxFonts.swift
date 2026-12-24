#if !os(Windows)
import Foundation
import PlatformServices

public final class LinuxFonts: PlatformFonts {
    private struct Place: Hashable {
        let path: String
        let face: Int
    }

    private static let emojiName = "AppleColorEmoji"
    private static let emojiFamilies = ["Noto Color Emoji", "Apple Color Emoji", "Twemoji", "JoyPixels", "OpenMojiColor"]
    private static let textFamilies = ["Noto Sans", "DejaVu Sans", "Liberation Sans", "Nimbus Sans", "Cantarell", "Adwaita Sans", "Ubuntu"]
    private static let monospacedFamilies = ["Noto Sans Mono", "DejaVu Sans Mono", "Liberation Mono", "Ubuntu Mono"]
    private let installedFiles: PlatformInstalledFonts
    private let directories: [String]
    private let lock = NSLock()
    private var places: [String: Place]?
    private var fonts: [Place: OpenTypeFont?] = [:]

    public init(environment: [String: String] = ProcessInfo.processInfo.environment, home: String = NSHomeDirectory()) {
        let user = environment["XDG_DATA_HOME"] ?? "", system = environment["XDG_DATA_DIRS"] ?? ""
        let shared = (system.isEmpty ? "/usr/local/share:/usr/share" : system).components(separatedBy: ":")
        directories = [(user.hasPrefix("/") ? user : home + "/.local/share") + "/fonts", home + "/.fonts"] + shared.filter { $0.hasPrefix("/") }.map { $0 + "/fonts" }
        installedFiles = PlatformInstalledFonts(directories: directories, families: Self.textFamilies, monospacedFamilies: Self.monospacedFamilies)
    }

    public func fontFile(for font: PlatformPDFFont) -> PlatformFontFile? { installedFiles.file(for: font) }

    public func fontFile(containing scalar: Unicode.Scalar, for font: PlatformPDFFont) -> PlatformFontFile? {
        installedFiles.file(containing: scalar, for: font)
    }

    public func typeface(named name: String?, size: CGFloat) -> PlatformTypeface {
        let isEmoji = name == Self.emojiName
        let (text, emoji) = lock.withLock { () -> (Typeface.Source?, Typeface.Source?) in
            let places = self.places ?? installed()
            self.places = places
            let others = places.keys.filter { $0.lowercased().contains("emoji") }.sorted()
            return (source((isEmoji ? [] : [name].compactMap { $0 }) + Self.textFamilies, in: places), source(Self.emojiFamilies + others, in: places))
        }
        guard let font = (isEmoji ? emoji : text ?? emoji)?.font else { return Platform.headless().fonts.typeface(named: name, size: size) }
        return Typeface(font: font, isEmoji: isEmoji, text: text, emoji: emoji.map { (Self.emojiName, $0.font) }, size: size)
    }

    private func source(_ names: [String], in places: [String: Place]) -> Typeface.Source? {
        names.lazy.compactMap { name in places[name].flatMap(self.font).map { (name, $0) } }.first
    }

    private func font(at place: Place) -> OpenTypeFont? {
        if let font = fonts[place] { return font }
        let faces = Self.faces(place.path), font = faces.indices.contains(place.face) ? OpenTypeFont(faces[place.face]) : nil
        fonts[place] = .some(font)
        return font
    }

    private func installed() -> [String: Place] {
        var regular: [String: Place] = [:], styled: [String: Place] = [:]
        for directory in directories {
            for file in ((try? FileManager.default.subpathsOfDirectory(atPath: directory)) ?? []).sorted() where ["ttf", "otf", "ttc", "otc"].contains((file as NSString).pathExtension.lowercased()) {
                for (index, face) in Self.faces(directory + "/" + file).enumerated() {
                    let place = Place(path: directory + "/" + file, face: index), names = face.names
                    let isStyled = names.style.contains { style in ["Bold", "Italic", "Oblique"].contains { style.contains($0) } }
                    for name in names.family { if isStyled { styled[name] = styled[name] ?? place } else { regular[name] = regular[name] ?? place } }
                    for name in names.postScript { regular[name] = regular[name] ?? place }
                }
            }
        }
        return regular.merging(styled) { place, _ in place }
    }

    private static func faces(_ path: String) -> [OpenTypeFace] {
        let files = Platform.current.regularFiles
        guard let file = files.openReadOnly(path, maximumBytes: 1 << 28, followLinks: true) else { return [] }
        return OpenTypeFace.faces { offset, count in
            var bytes = [UInt8](repeating: 0, count: count)
            return files.readChunk(file.fileDescriptor, at: Int64(offset), count: count, into: &bytes) == count ? bytes : nil
        }
    }

    private final class Typeface: PlatformTypeface {
        typealias Source = (name: String, font: OpenTypeFont)

        private let font: OpenTypeFont
        private let isEmoji: Bool
        private let text: Source?
        private let emoji: Source?
        private let size: CGFloat

        init(font: OpenTypeFont, isEmoji: Bool, text: Source?, emoji: Source?, size: CGFloat) {
            (self.font, self.isEmoji, self.text, self.emoji, self.size) = (font, isEmoji, text, emoji, size)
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
            for source in isPicture ? [emoji, text] : [text, emoji] {
                guard let source else { continue }
                let glyphs = source.font.glyphs(in: character)
                if !glyphs.contains(0) { return (source.name, glyphs, glyphs.reduce(0) { $0 + source.font.advance(of: $1) }) }
            }
            let missing = scalars.filter { !$0.properties.isDefaultIgnorableCodePoint }.count
            return ("LastResort", [UInt16](repeating: 1, count: missing), CGFloat(missing))
        }
    }
}
#endif
