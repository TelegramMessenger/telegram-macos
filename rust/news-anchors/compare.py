#!/usr/bin/env python3
"""Runs the Swift of the app beside the crate on the same made-up cases and compares the answers bit for bit.

compare.py [CASES] [--record N] [--time]
"""
import random
import struct
import subprocess
import sys
import tempfile
from pathlib import Path

CRATE = Path(__file__).resolve().parent
NEWS = CRATE.parent.parent / "packages/NewsUI/Sources/NewsRules"

STUB = r'''
import Foundation
open class NewsRow {
    public let stableId: AnyHashable
    public var index = -1
    public var height: CGFloat
    public init(stableId: AnyHashable, height: CGFloat) { (self.stableId, self.height) = (stableId, height) }
}
'''

DRIVER = r'''
var words: [Substring] = []
var at = 0
func word() -> String { defer { at += 1 }; return String(words[at]) }
func int() -> Int { Int(word())! }
func float() -> Double { Double(bitPattern: UInt64(word(), radix: 16)!) }
func optional() -> CGFloat? { int() == 1 ? CGFloat(float()) : nil }
func bits(_ value: CGFloat) -> String { value.isNaN ? "nan" : String(Double(value).bitPattern, radix: 16) }
func frame() -> NewsListFrame {
    let height = float(), top = float(), bottom = float()
    return NewsListFrame(height: CGFloat(height), topInset: CGFloat(top), bottomInset: CGFloat(bottom))
}
func scroll() -> NewsFeedScroll {
    switch word() {
    case "keep": return .keep
    case "save": return .saveVisible
    case "top": return .top
    default: return .bottom(AnyHashable(int()))
    }
}
func name(_ scroll: NewsFeedScroll) -> String {
    switch scroll {
    case .keep: return "keep"
    case .saveVisible: return "save"
    case .top: return "top"
    case let .bottom(id): return "bottom\(id.base)"
    }
}
var keys: [Int: Int] = [:]
func rows() -> NewsListRows {
    keys = [:]
    var items: [NewsRow] = []
    for index in 0 ..< int() {
        let id = int(), height = float()
        items.append(NewsRow(stableId: AnyHashable(id), height: CGFloat(height)))
        if int() == 1 { keys[index] = int() }
    }
    var list = NewsListRows()
    let placed = int()
    // Rows that are not placed yet: the first ones are placed, then the others arrive.
    list.apply(NewsFeedUpdate(deleted: [], inserted: items.prefix(placed).enumerated().map { ($0.offset, $0.element) }, updated: [], scroll: .keep))
    _ = list.place()
    list.apply(NewsFeedUpdate(deleted: [], inserted: items.enumerated().dropFirst(placed).map { ($0.offset, $0.element) }, updated: [], scroll: .keep))
    return list
}
func key(_ row: NewsRow) -> Int? { keys[row.index] }
func pair(_ value: (key: Int, offset: CGFloat)?) -> String { value.map { "\($0.key),\(bits($0.offset))" } ?? "-" }
func answer() -> String {
    var out: [String] = []
    switch word() {
    case "A":
        let list = rows()
        let changes = (0 ..< int()).map { _ -> NewsFeedUpdate in
            let deleted = (0 ..< int()).map { _ in int() }
            let updated = (0 ..< int()).map { _ -> (Int, NewsRow) in
                let index = int(), id = int(), height = float()
                return (index, NewsRow(stableId: AnyHashable(id), height: CGFloat(height)))
            }
            return NewsFeedUpdate(deleted: deleted, inserted: [], updated: updated, scroll: .keep)
        }
        let line = optional()
        let offset = CGFloat(float()), inset = CGFloat(float())
        out.append(pair(list.anchor(through: changes, line: line, documentOffset: offset, topInset: inset, key: key)))
        let wanted = int(), other = CGFloat(float()), shown = CGFloat(float()), keeps = int() == 1
        out.append(list.modeAnchor(stableId: AnyHashable(wanted), line: other, shown: shown, keepsTop: keeps, documentOffset: offset).map { a in
            let dy = a.moved(by: shown)
            return "\(a.stableId.base),\(a.screenTop.map(bits) ?? "-"),\(bits(a.line)),\(bits(a.fraction)),\(bits(dy.line)),\(bits(dy.top(height: other)))"
        } ?? "-")
    case "M":
        let before = rows()
        let offset = CGFloat(float())
        let change = NewsModeSwitch(before, documentOffset: offset)
        let after = rows()
        var anchor: NewsFeedModeAnchor?
        if int() == 1 {
            let id = int(), top = optional(), line = CGFloat(float()), fraction = CGFloat(float())
            anchor = NewsFeedModeAnchor(stableId: AnyHashable(id), screenTop: top, line: line, fraction: fraction)
        }
        let landing = change.landing(after, anchor: anchor, in: frame(), key: key)
        out.append(pair(landing.position))
        out.append(bits(landing.top))
        out.append("\(bits(landing.build.lowerBound)),\(bits(landing.build.upperBound))")
    case "R":
        let first = int()
        let offset = CGFloat(float())
        let offsets = (0 ..< int()).map { _ in CGFloat(float()) }
        let heights = (0 ..< int()).map { _ in CGFloat(float()) }
        let row = NewsListHold.readingRow(from: first, shownAt: offset, offsets: offsets, heights: heights, in: frame())
        out.append(row.map { "\($0.index),\(bits($0.offset))" } ?? "-")
        let wanted = CGFloat(float()), placed = optional(), rowTop = optional()
        let gone = int() == 1
        let scrolled = CGFloat(float()), most = CGFloat(float())
        out.append(String(NewsListHold.ends(wanted: wanted, placed: placed, rowTop: rowTop, isGone: gone, scrollOffset: scrolled, maxOffset: most)))
        out.append(String(NewsListHold.holds(scroll(), scrollOffset: scrolled)))
    case "P":
        var parked = NewsParkedUpdates()
        for _ in 0 ..< int() {
            if word() == "add" {
                let kind = scroll()
                let list = rows()
                let offset = CGFloat(float()), inset = CGFloat(float())
                parked.add(kind, rows: list, documentOffset: offset, topInset: inset)
                out.append(String(parked.count))
            } else {
                let taken = parked.take()
                let anchor = taken.anchor.map { "\($0.stableId.base),\(bits($0.offset))" } ?? "-"
                out.append("\(taken.count),\(name(taken.scroll)),\(anchor)")
            }
        }
    default:
        var waiting = NewsWaitingUpdates()
        for _ in 0 ..< int() {
            switch word() {
            case "add":
                let kind = scroll()
                waiting.add(NewsFeedUpdate(deleted: [], inserted: [], updated: [], scroll: kind), at: float())
            case "holds":
                let kind = scroll()
                let moves = int() == 1, touches = int() == 1
                out.append(String(waiting.holds(NewsFeedUpdate(deleted: [], inserted: [], updated: [], scroll: kind), moves: moves, touches: touches)))
            case "touched":
                let time = optional().map(Double.init)
                out.append(String(waiting.isTouched(scrolledAt: time, at: float())))
            default:
                out.append(waiting.take().map { name($0.scroll) }.joined(separator: "+"))
            }
            out.append(String(waiting.count))
        }
    }
    return out.joined(separator: " ")
}
while let line = readLine() {
    words = line.split(separator: " ")
    at = 0
    print(answer())
}
'''


FINITE = [False]


def raw(value):
    return format(struct.unpack("<Q", struct.pack("<d", value))[0], "x")


def number(r, low=-100.0, high=1500.0):
    special = [0.0, -0.0, 0.5, 1.0, -1.0, float("inf"), float("nan"), 1e-300]
    if r.random() < 0.04 and not FINITE[0]:
        return raw(r.choice(special))
    return raw(r.choice([r.uniform(low, high), r.randrange(int(low), int(high)) * 0.5, r.uniform(-1, 2)]))


def optional(r, *bounds):
    return f"1 {number(r, *bounds)}" if r.random() < 0.6 else "0"


def height(r):
    return raw(r.choice([80.0, 120.0, 45.5, 0.0, r.uniform(0, 500), r.uniform(0, 500)]))


def rows(r):
    count = r.randrange(0, 12)
    words = [str(count)]
    for _ in range(count):
        words.append(f"{r.randrange(20)} {height(r)} " + (f"1 {r.randrange(100)}" if r.random() < 0.85 else "0"))
    words.append(str(count if r.random() < 0.85 else r.randrange(count + 1)))
    return " ".join(words)


def scroll(r):
    kind = r.choice(["keep", "keep", "save", "top", "bottom"])
    return f"bottom {r.randrange(20)}" if kind == "bottom" else kind


def screen(r):
    return f"{raw(r.choice([900.0, 600.5, r.uniform(1, 1200)]))} {number(r, 0, 120)} {number(r, 0, 120)}"


def case(r):
    kind = r.choice("AAMMRPW")
    # A change of mode gets a view of positive height and finite places.
    FINITE[0] = kind == "M"
    if kind == "A":
        changes = []
        for _ in range(r.randrange(3)):
            deleted = [str(r.randrange(12)) for _ in range(r.randrange(3))]
            updated = [f"{r.randrange(12)} {r.randrange(20)} {height(r)}" for _ in range(r.randrange(4))]
            changes.append(" ".join([str(len(deleted)), *deleted, str(len(updated)), *updated]))
        words = [kind, rows(r), str(len(changes)), *changes, optional(r, -50, 600), number(r, -20, 1500), number(r, 0, 120),
                 str(r.randrange(20)), number(r, -50, 600), number(r, -50, 200), str(r.randrange(2))]
    elif kind == "M":
        anchor = f"1 {r.randrange(20)} {optional(r, -200, 800)} {number(r, 0, 800)} {number(r, 0, 1)}" if r.random() < 0.7 else "0"
        words = [kind, rows(r), number(r, -100, 1500), rows(r), anchor, screen(r)]
    elif kind == "R":
        count = r.randrange(10)
        offsets, y = [], 0.0
        for _ in range(count):
            offsets.append(raw(y))
            y += r.uniform(0, 300)
        heights = [height(r) for _ in range(count if r.random() < 0.95 else count + 1)]
        words = [kind, str(r.randrange(12)), number(r, -300, 600), str(count), *offsets, str(len(heights)), *heights, screen(r)]
        wanted = r.uniform(-100, 600)
        near = lambda: f"1 {raw(wanted + r.choice([0, 0.4, 0.5, 0.9, 1.0, -0.6, 30]))}" if r.random() < 0.7 else "0"
        most = r.choice([0.0, r.uniform(0, 900)])
        words += [raw(wanted), near(), near(), str(r.randrange(8) == 0 and 1 or 0), raw(r.choice([most - 0.5, most - 0.6, 0.5, r.uniform(-5, 900)])), raw(most), scroll(r)]
    elif kind == "P":
        operations = []
        for _ in range(r.randrange(1, 6)):
            operations.append(f"add {scroll(r)} {rows(r)} {number(r, -20, 900)} {number(r, 0, 100)}" if r.random() < 0.75 else "take")
        words = [kind, str(len(operations)), *operations]
    else:
        operations, now = [], 100.0
        for _ in range(r.randrange(1, 12)):
            now += r.choice([0.0, 1.0, 2.999, 3.0, 4.0])
            operation = r.choice(["add", "add", "holds", "touched", "take"])
            if operation == "add":
                operation += f" {scroll(r)} {raw(now)}"
            elif operation == "holds":
                operation += f" {scroll(r)} {r.randrange(2)} {r.randrange(2)}"
            elif operation == "touched":
                operation += f" {optional(r, 90, 130)} {raw(now)}"
            operations.append(operation)
        words = [kind, str(len(operations)), *operations]
    return " ".join(words)


def swift_program(folder):
    partition = (NEWS / "NewsFeedDiff.swift").read_text()
    start = partition.index("package func newsPartitionIndex")
    partition = partition[start:partition.index("\n}\n", start) + 3]
    sources = []
    for name in ["NewsListRows", "NewsListAnchors", "NewsFeedUpdate"]:
        sources.append(NEWS / f"{name}.swift")
    extra = Path(folder) / "Partition.swift"
    extra.write_text(STUB + partition)
    main = Path(folder) / "main.swift"
    main.write_text("import Foundation\n" + DRIVER)
    program = Path(folder) / "swift-anchors"
    subprocess.run(["swiftc", "-O", "-package-name", "p", *map(str, sources), str(extra), str(main), "-o", str(program)], check=True)
    return program


def answers(program, cases):
    result = subprocess.run([str(program)], input="\n".join(cases) + "\n", capture_output=True, text=True, check=True)
    if not result.stdout.endswith("\n"):
        raise SystemExit(f"{program}: missing final newline in comparison replies")
    return result.stdout.split("\n")[:-1]


def main():
    arguments = sys.argv[1:]
    record = 0
    if "--record" in arguments:
        place = arguments.index("--record")
        record = int(arguments[place + 1])
        del arguments[place : place + 2]
    count = int(arguments[0]) if arguments else 60000
    if count <= 0 or record < 0:
        raise SystemExit("case count must be positive and record count non-negative")
    subprocess.run(["cargo", "build", "-q", "--release", "-p", "telegram-news-anchors", "--example", "compare"], cwd=CRATE.parent, check=True)
    metadata = subprocess.run(["cargo", "metadata", "--no-deps", "--format-version", "1"], cwd=CRATE.parent, capture_output=True, text=True, check=True)
    import json
    rust = Path(json.loads(metadata.stdout)["target_directory"]) / "release/examples/compare"
    r = random.Random(4493)
    cases = [case(r) for _ in range(count)]
    with tempfile.TemporaryDirectory() as folder:
        theirs = answers(swift_program(folder), cases)
    ours = answers(rust, cases)
    if len(theirs) != count or len(ours) != count:
        print(f"answers missing: Swift {len(theirs)}, Rust {len(ours)}, cases {count}")
        return 1
    different = [i for i in range(count) if theirs[i] != ours[i]]
    for i in different[:3]:
        print(f"case {cases[i]}\n swift {theirs[i]}\n rust  {ours[i]}")
    print(f"compared {count} cases, {len(different)} differences")
    if record and not different:
        lines = [f"{c} => {a}" for c, a in zip(cases, ours) if a][:record]
        (CRATE / "tests/swift.txt").write_text("\n".join(lines) + "\n")
    return 1 if different else 0


if __name__ == "__main__":
    raise SystemExit(main())
