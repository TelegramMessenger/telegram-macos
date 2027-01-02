import Foundation
import PlatformServices
import Svg

public func isSVGMarkup(_ data: Data) -> Bool {
    let start = data.starts(with: [0xEF, 0xBB, 0xBF]) ? data.dropFirst(3) : data
    return start.first { !($0 == 32 || (9 ... 13).contains($0)) } == UInt8(ascii: "<")
}

struct PortableFont: SvgFont {
    let isItalic: Bool
    private let outlines: OpenTypeOutlines
    var ascent: Float { outlines.ascent }
    var descent: Float { outlines.descent }
    var xHeight: Float { outlines.xHeight }

    init?(_ file: Data, isItalic: Bool) {
        guard let outlines = OpenTypeOutlines([UInt8](file)) else { return nil }
        (self.outlines, self.isItalic) = (outlines, isItalic)
    }

    func glyph(for scalar: Unicode.Scalar) -> Int? { outlines.glyph(for: scalar) }
    func advance(of glyph: Int) -> Float { outlines.advance(of: glyph) }
    func kerning(_ first: Int, _ second: Int) -> Float { outlines.kerning(first, second) }
    func outline(of glyph: Int) -> [[SIMD2<Float>]] { outlines.outline(of: glyph) }
}

public enum PortableFonts {
    private typealias Files = (folder: String, names: [String])

    #if os(Windows)
    private static let roots = [(ProcessInfo.processInfo.environment["SystemRoot"] ?? "C:\\Windows") + "\\Fonts"]
    private static let families: [SvgFontStyle.Family: [Files]] = [
        .sans: [("", ["arial.ttf", "arialbd.ttf", "ariali.ttf", "arialbi.ttf"])], .serif: [("", ["times.ttf", "timesbd.ttf", "timesi.ttf", "timesbi.ttf"])], .mono: [("", ["cour.ttf", "courbd.ttf", "couri.ttf", "courbi.ttf"])],
    ]
    private static let others: [Files] = ["segoeui.ttf", "seguisym.ttf", "msyh.ttc", "malgun.ttf", "msgothic.ttc"].map { ("", [$0]) }
    #else
    private static let roots = ["/usr/share/fonts", "/usr/local/share/fonts"].flatMap { [$0, $0 + "/truetype", $0 + "/TTF", $0 + "/opentype"] }
    private static let families: [SvgFontStyle.Family: [Files]] = [
        .sans: [files("liberation", "LiberationSans"), files("dejavu", "DejaVuSans", ["", "-Bold", "-Oblique", "-BoldOblique"]), files("noto", "NotoSans")],
        .serif: [files("liberation", "LiberationSerif"), files("dejavu", "DejaVuSerif", ["", "-Bold", "-Italic", "-BoldItalic"]), files("noto", "NotoSerif")],
        .mono: [files("liberation", "LiberationMono"), files("dejavu", "DejaVuSansMono", ["", "-Bold", "-Oblique", "-BoldOblique"]), files("noto", "NotoSansMono", ["-Regular", "-Bold"])],
    ]
    private static let others: [Files] = [("droid", ["DroidSansFallbackFull.ttf"]), ("droid", ["DroidSansFallback.ttf"]), ("wqy", ["wqy-microhei.ttc"])]

    private static func files(_ folder: String, _ name: String, _ styles: [String] = ["-Regular", "-Bold", "-Italic", "-BoldItalic"]) -> Files { (folder, styles.map { name + $0 + ".ttf" }) }
    #endif

    private static let installed: [SvgFontStyle: [Data]] = {
        let folders = roots.flatMap { root in [root] + ((try? FileManager.default.contentsOfDirectory(atPath: root)) ?? []).filter { !$0.contains(".") }.sorted().map { root + "/" + $0 } }
        func file(_ folder: String, _ name: String) -> Data? {
            folders.lazy.filter { roots.contains($0) || $0.lowercased().contains(folder) }.compactMap { try? Data(contentsOf: URL(fileURLWithPath: $0 + "/" + name), options: .alwaysMapped) }.first
        }
        let shared = others.compactMap { file($0.folder, $0.names[0]) }
        var installed: [SvgFontStyle: [Data]] = [:]
        for (family, sets) in families {
            for index in 0 ..< 4 {
                installed[SvgFontStyle(family, isBold: index % 2 == 1, isItalic: index > 1)] = sets.compactMap { set in set.names.indices.contains(index) ? file(set.folder, set.names[index]) : nil } + (index == 0 ? shared : [])
            }
        }
        return installed
    }()

    public static func prepare() { _ = installed }

    public static func fonts(for style: SvgFontStyle) -> [SvgFont] {
        choices(for: style).flatMap { choice in
            (installed[choice] ?? []).compactMap { PortableFont($0, isItalic: choice.isItalic) }
        }
    }

    public static func fontFiles(for style: SvgFontStyle) -> [Data] {
        choices(for: style).flatMap { installed[$0] ?? [] }
    }

    private static func choices(for style: SvgFontStyle) -> [SvgFontStyle] {
        let choices = [style, SvgFontStyle(style.family, isBold: style.isBold), SvgFontStyle(style.family), SvgFontStyle(.sans)]
        return choices.enumerated().filter { choices.firstIndex(of: $1) == $0 }.map(\.element)
    }
}
