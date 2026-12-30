import os
import statistics
import subprocess
import sys
import tempfile
from pathlib import Path

root = Path(__file__).resolve().parent
packages = root.parents[1] / "packages"
core = packages / "InstantPageRendering/Sources/InstantPageCore"

stubs = r'''
import Foundation
public struct InstantViewAppearance { var fontSerif: Bool }
public struct PlatformColor {
    let rgb: UInt32, alphaComponent: CGFloat, operation: String
    public init(rgb: UInt32, alpha: CGFloat = 1, operation: String = "") {
        self.rgb = rgb; alphaComponent = alpha; self.operation = operation
    }
    static let clear = PlatformColor(rgb: 0, alpha: 0)
    func withAlphaComponent(_ a: CGFloat) -> Self { Self(rgb: rgb, alpha: a) }
    func darker(amount: CGFloat) -> Self { Self(rgb: rgb, alpha: alphaComponent, operation: "d" + bits(amount)) }
    func blended(withFraction f: CGFloat, of other: Self) -> Self {
        Self(rgb: rgb, alpha: alphaComponent, operation: "b" + bits(f) + ":" + other.value)
    }
    var value: String { "\(rgb):\(bits(alphaComponent))\(operation)" }
}
struct LoomFont {
    let pointSize, ascender, descender: CGFloat
    static func normal(_ font: Self) -> Self { font }
}
func ink(_ id: UInt32) -> PlatformColor { PlatformColor(rgb: id, alpha: CGFloat(id) / 17) }
public struct TelegramPresentationTheme {
    let isDark: Bool, fontSize: LoomFont
    var colors: Self { self }
    var chat: Self { self }
    func bubble(_ incoming: Bool, _ bubbled: Bool) -> Self { self }
    let text = ink(1), grayText = ink(2), link = ink(3), bubbleBackground_incoming = ink(4)
    let blendedOutgoingColors = ink(5), grayBackground = ink(6), border = ink(7), accent = ink(8)
    let activity = ink(9), activityBackground = ink(10), activityForeground = ink(11), underSelectedColor = ink(12), redUI = ink(13)
}
'''

driver = r'''
func bits(_ v: CGFloat) -> String { v.isNaN ? "nan" : String(Double(v).bitPattern, radix: 16) }
func describe(_ a: InstantPageTextAttributes) -> String {
    "\(a.font.style) \(bits(a.font.size)) \(bits(a.font.lineSpacingFactor)) \(a.font.weight) \(a.underline) \(a.color.value)"
}
let categories: [InstantPageTextCategoryType] = [.kicker,.header,.subheader,.paragraph,.caption,.credit,.table,.article]
func answer(_ seed: Int) -> String {
    var state = seed
    func draw(_ n: Int) -> Int { state = (state * 1664525 + 1013904223) & 0xffffffff; return (state >> 8) % n }
    func flag() -> Bool { draw(2) == 1 }
    func metric() -> CGFloat {
        let v: [CGFloat] = [-0.0,0,1,-1,.nan,.infinity,-.infinity,.greatestFiniteMagnitude,.leastNonzeroMagnitude]
        let i = draw(32)
        return i < v.count ? v[i] : CGFloat(draw(5000) - 1000) / 97
    }
    let t: InstantPageTheme
    if flag() {
        let font = LoomFont(pointSize: metric(), ascender: metric(), descender: metric())
        let theme = TelegramPresentationTheme(isDark: flag(), fontSize: font)
        t = ChatInstantPageTheme.buildInstantPageTheme(for: theme, isIncoming: flag(), isBubbled: flag(), quoteAccentColor: flag() ? ink(14) : nil)
    } else {
        t = instantPageThemeForType(InstantPageThemeType(rawValue: Int32(draw(4)))!, settings: .init(fontSerif: flag()))
    }
    let p = flag() ? t.withUpdatedFontStyles(sizeMultiplier: metric(), forceSerif: flag()) : t
    let a = p.textCategories.attributes(type: categories[draw(8)], link: flag())
    let h = p.headingTextAttributes(level: Int32(draw(14) - 3), link: flag())
    let colors: [PlatformColor?] = [p.pageBackgroundColor,p.codeBlockBackgroundColor,p.linkColor,p.textHighlightColor,p.linkHighlightColor,
        p.markerColor,p.panelBackgroundColor,p.panelHighlightedBackgroundColor,p.panelPrimaryColor,p.panelSecondaryColor,p.panelAccentColor,
        p.tableBorderColor,p.tableHeaderColor,p.controlColor,p.imageTintColor,p.overlayPanelColor,p.separatorColor,p.quoteAccentColor,
        p.buttonDangerColor,p.buttonSuccessColor,p.checklistBorderColor,p.checkboxFill,p.checkboxForeground]
    return "\(p.type.rawValue) \(p.serif) \(describe(a)) \(describe(h)) " + (colors[draw(colors.count)]?.value ?? "-")
}
@inline(never) func article(_ count: Int, _ scale: CGFloat) -> CGFloat {
    let t = instantPageThemeForType(.sepia, settings: .init(fontSerif: true)).withUpdatedFontStyles(sizeMultiplier: scale, forceSerif: false)
    var total: CGFloat = 0
    for i in 0..<count { total += t.headingTextAttributes(level: Int32(i % 6 + 1), link: false).font.size }
    return total
}
if CommandLine.arguments.count > 1 {
    let n = Int(CommandLine.arguments[1])!, runs = 240000 / n
    var sum: CGFloat = 0
    let start = DispatchTime.now().uptimeNanoseconds
    for i in 0..<runs { sum += article(n, CGFloat(i % 7 + 4) / 6) }
    print(Double(DispatchTime.now().uptimeNanoseconds - start) / Double(runs), Int(sum))
} else { for i in 0..<200000 { print(answer(i)) } }
'''

def source(path):
    return "\n".join(line for line in path.read_text().splitlines() if not line.startswith("import "))

with tempfile.TemporaryDirectory() as tmp:
    main = Path(tmp) / "main.swift"
    appearance = source(packages / "InAppSettings/Sources/InAppSettings/InstantViewAppearance.swift").split("public struct InstantViewAppearance")[0]
    font = source(core / "InstantPageTextStyle.swift").split("public enum InstantPageTextStyle")[0]
    main.write_text("\n".join([stubs, appearance, font, source(core / "Article/InstantPageTheme.swift"),
                              source(packages / "ChatCore/Sources/ChatCore/ChatInstantPageTheme.swift"), driver]))
    swift = Path(tmp) / "swift"
    subprocess.run(["swiftc", "-O", main, "-o", swift], check=True)
    subprocess.run(["cargo", "build", "--release", "--example", "compare"], cwd=root, check=True)
    rust = Path(os.environ.get("CARGO_TARGET_DIR", root.parent / "target")) / "release/examples/compare"
    if "--bench" in sys.argv:
        for n in ["6", "1200"]:
            times, sums = [[], []], set()
            for _ in range(9):
                for binary, samples in zip([swift, rust], times):
                    ns, total = subprocess.check_output([binary, n]).split()
                    samples.append(float(ns))
                    sums.add(total)
            assert len(sums) == 1
            print(n, "Swift, Rust ns (min, median)", [(min(t), statistics.median(t)) for t in times])
    else:
        expected, actual = [subprocess.check_output([exe]).splitlines() for exe in [swift, rust]]
        if len(expected) != 200000 or len(actual) != 200000:
            sys.exit(f"expected 200000 replies each, got Swift {len(expected)} and Rust {len(actual)}")
        errors = [i for i, (a, b) in enumerate(zip(expected, actual)) if a != b]
        print(len(expected), "cases,", len(errors), "differences")
        for i in errors[:3]:
            print(i, expected[i], actual[i])
        if errors:
            sys.exit(1)
        if "--record" in sys.argv:
            (root / "tests/swift.txt").write_bytes(b"".join(str(i).encode() + b" " + expected[i] + b"\n" for i in range(0, 200000, 500)))
