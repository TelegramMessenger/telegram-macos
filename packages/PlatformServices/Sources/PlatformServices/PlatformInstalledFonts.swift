import Foundation

open class PlatformInstalledFonts: PlatformFonts {
    private struct Face {
        let file: PlatformFontFile
        let isBold: Bool
        let isItalic: Bool
        let isPlain: Bool
    }

    private static let plainStyles: Set<String> = ["Regular", "Book", "Roman", "Normal", "Bold", "Italic", "Oblique", "Bold Italic", "Bold Oblique"]
    private let installed: InstalledFonts
    private let families: [String]
    private let monospacedFamilies: [String]
    private let lock = NSLock()
    private var found: (names: [String: [Face]], all: [Face])?
    private var coverage: [PlatformFontFile: Set<UInt32>] = [:]
    private var everyScalar: Set<UInt32>?

    public init(_ installed: InstalledFonts, families: [String], monospacedFamilies: [String]) {
        (self.installed, self.families, self.monospacedFamilies) = (installed, families, monospacedFamilies)
    }

    public final func typeface(named name: String?, size: CGFloat) -> PlatformTypeface { installed.typeface(named: name, size: size) }

    public final func fontFile(for font: PlatformPDFFont) -> PlatformFontFile? { file(for: font) }

    public final func fontFile(containing scalar: Unicode.Scalar, for font: PlatformPDFFont) -> PlatformFontFile? { file(containing: scalar, for: font) }

    public final func file(for font: PlatformPDFFont) -> PlatformFontFile? {
        let installed = lock.withLock { installedFaces().names }
        let names = [font.name].compactMap { $0 } + (font.isMonospaced ? monospacedFamilies : families)
        for name in names {
            guard let faces = installed[name] else { continue }
            let styled = faces.filter { $0.isBold == font.isBold && $0.isItalic == font.isItalic }
            let regular = faces.filter { !$0.isBold && !$0.isItalic }
            let face = styled.first { $0.isPlain } ?? styled.first ?? regular.first { $0.isPlain } ?? faces.first
            if let face { return face.file }
        }
        return nil
    }

    public final func file(containing scalar: Unicode.Scalar, for font: PlatformPDFFont) -> PlatformFontFile? {
        lock.withLock {
            if let everyScalar, !everyScalar.contains(scalar.value) { return nil }
            let installed = installedFaces()
            let preferred = (font.isMonospaced ? monospacedFamilies : families).flatMap { installed.names[$0] ?? [] }
            let candidates = preferred + installed.all
            let styled = candidates.filter { $0.isBold == font.isBold && $0.isItalic == font.isItalic }
            let found = (styled + candidates).first { covered(by: $0.file).contains(scalar.value) }?.file
            if found == nil, everyScalar == nil { everyScalar = coverage.values.reduce(into: []) { $0.formUnion($1) } }
            return found
        }
    }

    private func covered(by file: PlatformFontFile) -> Set<UInt32> {
        if let covered = coverage[file] { return covered }
        let faces = InstalledFonts.faces(file.path)
        let covered = faces.indices.contains(file.face) ? Set(OpenTypeFont.coverage(of: faces[file.face]).keys) : []
        coverage[file] = covered
        return covered
    }

    private func installedFaces() -> (names: [String: [Face]], all: [Face]) {
        if let found { return found }
        var names: [String: [Face]] = [:], all: [Face] = []
        for face in installed.installedFaces() where face.hasOutlines && ["ttf", "ttc"].contains((face.file.path as NSString).pathExtension.lowercased()) {
            let style = face.names.style.first ?? "Regular"
            let entry = Face(file: face.file, isBold: style.contains("Bold"), isItalic: style.contains("Italic") || style.contains("Oblique"),
                             isPlain: Self.plainStyles.contains(style))
            for key in Set(face.names.family + face.names.postScript) { names[key, default: []].append(entry) }
            all.append(entry)
        }
        found = (names, all)
        return (names, all)
    }
}
