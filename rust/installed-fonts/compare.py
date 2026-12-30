from pathlib import Path
import subprocess
import sys
import tempfile

here = Path(__file__).resolve().parent
reference_revision = "fe6ffa648fc4c6c143f9b92da7659f16a729c3c7"


def reference_source(file):
    path = f"packages/PlatformServices/Sources/PlatformServices/{file}.swift"
    return subprocess.check_output(["git", "show", f"{reference_revision}:{path}"], cwd=here.parents[1], text=True)


def take(file, start, end):
    text = reference_source(file)
    i = text.index(start)
    return text[i:text.index(end, i)]


swift = "import Foundation\n"
swift += take("PlatformFonts", "public struct PlatformFontFile", "public protocol PlatformFonts")
swift += take("PlatformPDF", "public struct PlatformPDFFont:", "public protocol PlatformPDFFontValue")
swift += "public final class InstalledFonts {\n"
swift += take("InstalledFonts", "    struct Face", "    private struct Place")
swift += take("InstalledFonts", "    private static let emojiName", "    private let directories")
swift += """
    var rows: [Face] = [], flags: [Int] = [], places: [String:Int]?
    func installedFaces() -> [Face] { rows }
    func installed() -> [String:Int] {
        if let places { return places }
        var regular: [String:Int] = [:], styled: [String:Int] = [:]
        for (place, face) in rows.enumerated() {
            let names = face.names
"""
swift += take("InstalledFonts", "                    let isStyled", "                    all.append")
swift += "        }\n" + take("InstalledFonts", "        let found = regular", "        listed = all")
swift += """
        return found
    }
    func source(_ names: [String]) -> Int? {
        let places = installed()
        return names.lazy.compactMap { places[$0] }.first { flags[$0] & 64 != 0 }
    }
    func select(_ name: String?, _ textFamilies: [String], _ emojiFamilies: [String]) -> [Int] {
        let (text, emoji): (Int?,Int?) = {
            let isEmoji = name == Self.emojiName
"""
swift += take("InstalledFonts", "            let places = installed(), others", "        guard let font").rstrip()
swift += "()\n        let isEmoji = name == Self.emojiName\n"
swift += take("InstalledFonts", "        guard let font", "?.font else")
swift += """ else { return [-1,-1,-1] }
        return [font,text ?? -1,emoji ?? -1]
    }
}
"""
pdf = reference_source("PlatformInstalledFonts").replace(": PlatformFonts {", " {")
swift += pdf[:pdf.index("    public final func typeface")]
swift += pdf[pdf.index("    public final func fontFile"):pdf.index("        let faces = InstalledFonts.faces")]
swift += "        let covered: Set<UInt32> = installed.flags[file.face] & 128 != 0 ? [0x6f22] : []\n"
swift += pdf[pdf.index("        coverage[file] = covered"):]
swift += r"""
let names = ["Sans","Book","A","B","Mono","Fixed","Café","Cafe\u{301}","한","한","שמש","👩‍🚀","a\r\nb","Emoji","Noto Color Emoji","Vendor EMOJI","AppleColorEmoji","Ω","", "🧑🏽‍💻", "字体"]
let styles = ["Regular","Book","Roman","Normal","Bold","Italic","Oblique","Bold Italic","Bold Oblique","Heavy","SemiBold","ExtraBold Italic","Bold Condensed","Thin","Bold\u{301}","Regular\u{200d}",""]
let text = ["Sans","Book","A"], mono = ["Mono","Fixed"], emoji = ["Noto Color Emoji","Emoji"]
func answer(_ seed: Int, _ size: Int?) -> [Int] {
    var state = UInt64(seed)
    func roll(_ n: Int) -> Int {
        state = state &* 6364136223846793005 &+ 1442695040888963407
        return Int(state >> 32) % n
    }
    func name() -> String { names[roll(names.count)] }
    func style() -> String { styles[roll(styles.count)] }
    let installed = InstalledFonts()
    for i in 0..<(size ?? roll(12)) {
        let family = [name(),name()], s = [style(),style()], ps = [name()], f = roll(256)
        let file = PlatformFontFile(path: f & 16 != 0 ? "test.TtC" : "test.otf", face:i)
        let keys = (Array(family.prefix(1+(f&1))), Array(s.prefix((f>>1)%3)), Array(ps.prefix((f>>3)&1)))
        installed.rows.append(.init(file:file, names:keys, hasOutlines:f&32 != 0))
        installed.flags.append(f)
    }
    let query = name(), flags = roll(16), request = flags&1 != 0 ? query : nil
    let pdf = PlatformInstalledFonts(installed, families:text, monospacedFamilies:mono)
    let font = PlatformPDFFont(name:request, size:12, isBold:flags&4 != 0, isItalic:flags&8 != 0, isMonospaced:flags&2 != 0)
    var result = [installed.installed()[query] ?? -1]
    result += installed.select(request,text,emoji)
    result.append(pdf.fontFile(for:font)?.face ?? -1)
    result.append(pdf.fontFile(containing:"漢",for:font)?.face ?? -1)
    return result
}
if let arg = CommandLine.arguments.dropFirst().first, let n = Int(arg) {
    let start = DispatchTime.now().uptimeNanoseconds
    var sum = 0
    for i in 0..<(20000/n) { sum += answer(i,n).reduce(0,+) }
    print(n, sum, Double(DispatchTime.now().uptimeNanoseconds - start)/1e6/Double(20000/n))
} else {
    for seed in 0..<200000 { print(([seed]+answer(seed,nil)).map(String.init).joined(separator:" ")) }
}
"""


if __name__ == "__main__":
    with tempfile.TemporaryDirectory() as tmp:
        path = Path(tmp) / "main.swift"
        path.write_text(swift)
        subprocess.run(["swiftc", "-O", path, "-o", path.with_suffix("")], check=True)
        reference = subprocess.check_output([path.with_suffix("")]).splitlines()
    actual = subprocess.check_output(["cargo", "run", "--release", "--example", "compare"], cwd=here).splitlines()
    if len(reference) != 200000 or len(actual) != 200000:
        raise SystemExit(f"expected 200000 replies each, got Swift {len(reference)} and Rust {len(actual)}")
    diff = [(a, b) for a, b in zip(reference, actual) if a != b]
    print(f"{len(actual)} cases, {len(diff)} differences")
    if diff:
        sys.exit(str(diff[:5]))
    if "--record" in sys.argv:
        (here / "tests/swift.txt").write_bytes(b"\n".join(reference[::500]) + b"\n")
