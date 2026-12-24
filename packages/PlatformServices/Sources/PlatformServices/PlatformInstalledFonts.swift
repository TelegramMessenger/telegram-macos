import Foundation

public final class PlatformInstalledFonts {
    private struct Face {
        let file: PlatformFontFile
        let isBold: Bool
        let isItalic: Bool
        let isPlain: Bool
    }

    private static let plainStyles: Set<String> = ["Regular", "Book", "Roman", "Normal", "Bold", "Italic", "Oblique", "Bold Italic", "Bold Oblique"]
    private let directories: [String]
    private let families: [String]
    private let monospacedFamilies: [String]
    private let lock = NSLock()
    private var found: (names: [String: [Face]], all: [Face])?
    private var coverage: [PlatformFontFile: Set<UInt32>] = [:]
    private var everyScalar: Set<UInt32>?

    public init(directories: [String], families: [String], monospacedFamilies: [String]) {
        (self.directories, self.families, self.monospacedFamilies) = (directories, families, monospacedFamilies)
    }

    public func file(for font: PlatformPDFFont) -> PlatformFontFile? {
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

    public func file(containing scalar: Unicode.Scalar, for font: PlatformPDFFont) -> PlatformFontFile? {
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
        let faces = Self.faces(file.path, files: Platform.current.regularFiles)
        let covered = faces.indices.contains(file.face) ? Set(OpenTypeFont.coverage(of: faces[file.face]).keys) : []
        coverage[file] = covered
        return covered
    }

    private func installedFaces() -> (names: [String: [Face]], all: [Face]) {
        let installed = found ?? scan()
        found = installed
        return installed
    }

    private func scan() -> (names: [String: [Face]], all: [Face]) {
        var found: [String: [Face]] = [:], all: [Face] = []
        for directory in directories {
            let names = (try? FileManager.default.subpathsOfDirectory(atPath: directory)) ?? []
            for name in names.sorted() where ["ttf", "ttc"].contains((name as NSString).pathExtension.lowercased()) {
                let path = directory + "/" + name
                for (index, face) in Self.faces(path, files: Platform.current.regularFiles).enumerated() where face.has("glyf") {
                    let names = face.names, style = names.style.first ?? "Regular"
                    let entry = Face(file: PlatformFontFile(path: path, face: index), isBold: style.contains("Bold"),
                                     isItalic: style.contains("Italic") || style.contains("Oblique"), isPlain: Self.plainStyles.contains(style))
                    for key in Set(names.family + names.postScript) { found[key, default: []].append(entry) }
                    all.append(entry)
                }
            }
        }
        return (found, all)
    }

    static func faces(_ path: String, files: PlatformRegularFiles) -> [OpenTypeFace] {
        let path = URL(fileURLWithPath: path).followingLinks.path
        return OpenTypeFace.faces { offset, count in
            guard offset >= 0, count > 0, count <= 1 << 24 else { return nil }
            let start = UInt64(offset)
            let read = files.readFile(path, range: { length in min(start, length) ..< min(start + UInt64(count), length) })
            return read?.bytes.count == count ? read?.bytes : nil
        }
    }
}
