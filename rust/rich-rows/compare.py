#!/usr/bin/env python3
"""Compare rich rows with the last Swift-only layout. Requires abe8be161 in local Git history."""
import math, pathlib, random, re, struct, subprocess, sys, tempfile

here = pathlib.Path(__file__).resolve().parent
source = (
    "abe8be161dc45d21a405f7cf8e652b3e75714224:"
    "packages/InstantPageRendering/Sources/InstantPageRendering/InstantPageV2Layout.swift"
)
names = [
    "private let instantPageBlockButtonHeightV2", "private let instantPageBlockButtonSpacingV2",
    "private let instantPageBlockButtonsPerRowV2", "private struct InstantPageV2BlockSpacing",
    "private func instantPageV2BlockSpacing", "func instantPageV2Spacing", "private func instantPageBlockButtonSlackOffsetV2",
    "private func layoutJustifiedButtonRowV2", "private func layoutHuggingButtonRowV2",
    "private struct V2TableCellWidth",
    "private func v2TableSpanWidth", "private func v2TableSpread", "private func v2TableColumnWidths",
]

stubs = r'''
import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

enum RichText: Equatable { case empty, plain(String) }
struct InstantPageCaption { var credit: RichText }
enum InstantPageBlock {
    case unsupported, heading, paragraph, thinking, list, details, buttonRow, anchor, cover, channelBanner, relatedArticles, other
    case image(Int, InstantPageCaption, Int, Int, Int), video(Int, InstantPageCaption, Int, Int, Int)
    case slideshow(Int, InstantPageCaption), collage(Int, InstantPageCaption)
    case map(Int, Int, Int, Int, InstantPageCaption), document(Int, InstantPageCaption), audio(Int, InstantPageCaption)
}
enum InstantPageButtonRowAlignment { case justify, left, center, right }
typealias InstantPageButton = CGFloat
typealias InstantPageText = CGFloat
struct InstantPageInlineButtonAttachment { let size: CGSize }
func instantPageBlockButtonMeasureV2(button: InstantPageButton, labelString: InstantPageText, pillWidth: CGFloat,
                                     buttonsEnabled: Bool) -> (attachment: InstantPageInlineButtonAttachment, extraSideInset: CGFloat) {
    (InstantPageInlineButtonAttachment(size: CGSize(width: labelString, height: 0)), button)
}
'''

driver = r'''
func block(_ code: Int) -> InstantPageBlock? {
    let caption = InstantPageCaption(credit: code % 2 == 1 ? .plain("c") : (code % 4 == 0 ? .empty : .plain("")))
    switch code {
    case 0: return nil
    case 1: return .unsupported
    case 2: return .heading
    case 3: return .paragraph
    case 4: return .thinking
    case 5: return .list
    case 6: return .details
    case 7: return .buttonRow
    case 8: return .anchor
    case 9: return .cover
    case 10: return .channelBanner
    case 11: return .relatedArticles
    case 12, 13: return code == 12 ? .image(0, caption, 0, 0, 0) : .collage(0, caption)
    case 14, 15: return .map(0, 0, 0, 0, caption)
    case 16, 17: return code == 16 ? .audio(0, caption) : .document(0, caption)
    default: return .other
    }
}

let rounds = CommandLine.arguments.count > 1 ? Int(CommandLine.arguments[1])! : 0
var sink = 0
while let line = readLine() {
    var words = line.split(separator: " ").makeIterator()
    let kind = words.next()!
    func int() -> Int { Int(words.next()!)! }
    func float() -> CGFloat { CGFloat(Double(bitPattern: UInt64(bitPattern: Int64(int())))) }
    func bits(_ v: CGFloat) -> String { v.isNaN ? "n" : String(Int64(bitPattern: Double(v).bitPattern)) }
    typealias Buttons = (entries: [(attachment: InstantPageInlineButtonAttachment, frame: CGRect)], totalHeight: CGFloat)
    func text(_ result: Buttons) -> String {
        var out = [bits(result.totalHeight)]
        for f in result.entries.map(\.frame) { out += [bits(f.origin.x), bits(f.origin.y), bits(f.size.width), bits(f.size.height)] }
        return out.joined(separator: " ")
    }
    let run: () -> Int
    let answer: () -> String
    switch kind {
    case "t":
        let columns = int(), empty = int(), available = int(), border = int()
        let cells = (0 ..< int()).map { _ -> V2TableCellWidth in
            let row = int(), start = int(), end = int()
            return V2TableCellWidth(row: row, columns: start ..< end, minimum: int(), preferred: int())
        }
        func widths() -> [Int] {
            v2TableColumnWidths(cells, columnCount: columns, emptyMinimum: empty, availableWidth: available, border: border)
        }
        run = { widths().count }
        answer = { widths().map(String.init).joined(separator: " ") }
    case "j", "h":
        var alignment = InstantPageButtonRowAlignment.left
        if kind == "h" { alignment = [.justify, .left, .center, .right][int()] }
        let count = kind == "j" ? int() : 0
        let available = float(), inset = float(), rtl = int() != 0
        let buttons: [(button: InstantPageButton, labelString: InstantPageText)] =
            kind == "j" ? (0 ..< count).map { _ in (0, 0) } : (0 ..< int()).map { _ in (-0.0, float()) }
        let justified = kind == "j"
        func layout() -> Buttons {
            justified
                ? layoutJustifiedButtonRowV2(buttons, availableWidth: available, horizontalInset: inset, rtl: rtl, buttonsEnabled: true)
                : layoutHuggingButtonRowV2(buttons, alignment: alignment, availableWidth: available, horizontalInset: inset,
                                           rtl: rtl, buttonsEnabled: true)
        }
        run = { layout().entries.count }
        answer = { text(layout()) }
    default:
        let upper = block(int()), lower = block(int())
        run = { Int(instantPageV2Spacing(upper: upper, lower: lower)) }
        answer = { bits(instantPageV2Spacing(upper: upper, lower: lower)) }
    }
    if rounds == 0 {
        print(answer())
        continue
    }
    var times: [Double] = []
    for _ in 0 ..< 15 {
        let start = DispatchTime.now().uptimeNanoseconds
        for _ in 0 ..< rounds { sink &+= run() }
        times.append(Double(DispatchTime.now().uptimeNanoseconds - start) / 1000 / Double(rounds))
    }
    print(String(format: "%.3f", times.sorted()[7]))
}
if sink == 1 { print(sink) }
'''

def extract():
    lines = subprocess.check_output(["git", "show", source], cwd=here, encoding="utf-8").split("\n")
    parts = []
    for name in names:
        start = next(i for i, l in enumerate(lines) if l.startswith(name))
        if lines[start].startswith("private let"):
            parts.append(lines[start])
            continue
        end = next(i for i in range(start, len(lines)) if lines[i] == "}")
        parts.append("\n".join(lines[start:end + 1]))
    return "\n".join(parts)

def bits(value):
    return struct.unpack(">q", struct.pack(">d", float(value)))[0]

def table(r, columns=None, rows=None):
    columns = r.choice([0, 1, 2, 3, 5, 9]) if columns is None else columns
    cells = []
    for row in range(r.randint(0, 6) if rows is None else rows):
        at = 0
        while at < columns:
            end = at + min(r.choice([1, 1, 1, 1, 2, 3, 0]), columns - at)
            low = r.choice([0, 10, r.randint(0, 120), 84, -5])
            cells.append([row, at, end, low, r.choice([low, low + r.randint(0, 400), r.randint(0, 900)])])
            at = max(end, at + (end == at and r.random() < 0.5))
    head = [columns, r.choice([1, 20, 29]), r.choice([0, 300, 480, r.randint(-10, 3000)]), r.choice([0, 1, 1, 3])]
    return "t " + " ".join(map(str, head + [len(cells)] + [v for c in cells for v in c]))

def number(r, normal):
    return bits(r.choice([0.0, -0.0, -1.5, 1e300, 5e-324, math.inf, -math.inf, math.nan]) if r.random() < 0.05 else normal)

def cases(count):
    r = random.Random(7)
    for _ in range(count):
        kind = r.choice("tttjhhhs")
        width = lambda: number(r, r.choice([320, 303, r.uniform(0, 900), r.randint(0, 600), 20]))
        inset = lambda: number(r, r.choice([0, 12, 16.5]))
        if kind == "t":
            yield table(r)
        elif kind == "j":
            yield f"j {r.choice([0, 1, 2, 7, 8, 9, 17, 40])} {width()} {inset()} {r.randint(0, 1)}"
        elif kind == "h":
            n = r.choice([0, 1, 2, 3, 5, 8, 9, 20])
            items = [str(number(r, r.choice([r.uniform(0, 200), r.randint(0, 100), 400]))) for _ in range(n)]
            yield " ".join(["h", str(r.randrange(4)), str(width()), str(inset()), str(r.randint(0, 1)), str(n)] + items)
        else:
            yield f"s {r.randrange(19)} {r.randrange(19)}"

def build(folder):
    folder = pathlib.Path(folder)
    (folder / "main.swift").write_text(stubs + extract() + driver)
    subprocess.run(["swiftc", "-O", "main.swift", "-o", "swift-rich"], cwd=folder, check=True)
    return folder / "swift-rich"

def run(program, data, *more):
    output = subprocess.run([str(program), *more], input=data, capture_output=True, text=True, check=True).stdout
    if not output.endswith("\n"):
        raise SystemExit(f"{program}: missing final reply terminator")
    answers = output.splitlines()
    count = len(data.splitlines())
    if len(answers) != count:
        raise SystemExit(f"{program}: expected {count} replies, got {len(answers)}")
    return answers

if __name__ == "__main__":
    rust = sys.argv[1]
    total = 100000
    with tempfile.TemporaryDirectory() as folder:
        swift = build(folder)
        inputs = list(cases(total))
        data = "\n".join(inputs) + "\n"
        answers = [run(swift, data), run(rust, data)]
        differ = sum(a != b for a, b in zip(*answers))
        shown = [(i, a[:300], b[:300]) for i, a, b in zip(inputs, *answers) if a != b]
        if shown:
            print("first difference:", shown[0])
        print(f"{total} inputs, {len(answers[0])} and {len(answers[1])} answers, {differ} differences")
        r = random.Random(3)
        names_ = ["table 4 x 5", "table 8 x 100", "8 buttons, justified", "8 buttons", "40 buttons", "two paragraphs"]
        bench = [table(r, 4, 5), table(r, 8, 100), f"j 8 {bits(320)} {bits(12)} 0",
                 " ".join(["h", "2", str(bits(320)), str(bits(12)), "0", "8"] + [str(bits(40 + 9 * i)) for i in range(8)]),
                 " ".join(["h", "2", str(bits(320)), str(bits(12)), "0", "40"] + [str(bits(40 + i)) for i in range(40)]),
                 "s 3 3"]
        for name, program in (("Swift", swift), ("Rust", rust)):
            for label, value in zip(names_, run(program, "\n".join(bench) + "\n", "20000")):
                print(f"{name} | {label} | {value} us")
        if "--record" in sys.argv:
            keep = [i for i in range(total) if len(inputs[i]) + len(answers[0][i]) < 900][:250]
            (here / "tests/swift.txt").write_text("".join(f"{inputs[i]}\n{answers[0][i]}\n" for i in keep))
        sys.exit(1 if differ else 0)
