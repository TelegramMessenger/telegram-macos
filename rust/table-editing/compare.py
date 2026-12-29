#!/usr/bin/env python3
"""Runs the table edits of the Swift editor beside this crate on random tables and commands and ends with an error at the first difference."""

import argparse
import os
import random
import subprocess
from pathlib import Path

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("out", type=Path, help="directory for build products")
parser.add_argument("--cases", type=int, default=100000)
parser.add_argument("--seed", type=int, default=1)
parser.add_argument("--record", type=Path, help="write 200 cases with the answers of Swift to this file")
args = parser.parse_args()
if args.cases <= 0:
    parser.error("--cases must be positive")
out = args.out.resolve()
out.mkdir(parents=True, exist_ok=True)
crate = Path(__file__).resolve().parent
sources = crate.parents[1] / "submodules/telegram-ios/submodules/TelegramUI/Components/RichTextEditor/Sources/RichTextEditorCore"

STUBS = r'''import Foundation

public struct BlockID: Codable, Hashable {
    public var value: Int
    static var made = 1_000_000
    public static func generate() -> BlockID {
        made += 1
        return BlockID(value: made)
    }
}

public struct ParagraphBlock: Codable, Equatable {
    public var id: BlockID
    public var text: String = ""
    public var list: Int? = nil
}

public struct MediaBlock: Codable, Equatable {
    public var id: BlockID
}

public enum Block: Codable, Equatable {
    case paragraph(ParagraphBlock)
    case media(MediaBlock)
}

public struct RGBAColor: Codable, Equatable {
    public var value: Int
}

public enum TextAlignment: Codable, Equatable { case left, center, right }
public enum VerticalAlignment: Codable, Equatable { case top, middle, bottom }
'''

DRIVER = r'''
import Foundation

func block(_ word: Substring) -> Block {
    let id = BlockID(value: Int(word.dropFirst())!)
    return word.hasPrefix("f") ? .paragraph(ParagraphBlock(id: id)) : .paragraph(ParagraphBlock(id: id, text: "x"))
}
func name(_ id: BlockID) -> String { id.value >= 1_000_000 ? "n" : "\(id.value)" }
func number(_ value: Double) -> String { value == value.rounded() ? "\(Int(value))" : "\(value)" }
func style(_ cell: Cell) -> Int {
    guard let background = cell.background else { return 0 }
    return background.value
}
func written(_ table: TableBlock) -> String {
    var result = table.columns.map { number($0.width) }.joined(separator: " ")
    for row in table.rows {
        result += ";\(row.id.value >= 1_000_000 ? "n" : "o") \(row.height.map(number) ?? "-")"
        for cell in row.cells {
            result += " \(name(cell.id)),\(cell.colspan),\(cell.rowspan),\(cell.isHeader ? 1 : 0),\(style(cell))"
            for case let .paragraph(p) in cell.blocks { result += ",\(p.text.isEmpty ? "f" : "e")\(name(p.id))" }
        }
    }
    return result
}

while let line = readLine() {
    let halves = line.split(separator: "|", omittingEmptySubsequences: false)
    let parts = halves[0].split(separator: ";", omittingEmptySubsequences: false)
    let columns = parts[0].split(separator: " ").map { ColumnSpec(width: Double($0)!) }
    let rows = parts.dropFirst().enumerated().map { at, text in
        let words = text.split(separator: " ")
        let cells = words.dropFirst().map { word in
            let w = word.split(separator: ",")
            return Cell(id: BlockID(value: Int(w[0])!), blocks: w.dropFirst(5).map(block), background: Int(w[4])! == 0 ? nil : RGBAColor(value: Int(w[4])!),
                        isHeader: w[3] == "1", colspan: Int(w[1])!, rowspan: Int(w[2])!)
        }
        return Row(id: BlockID(value: at), height: Double(words[0]), cells: cells)
    }
    var table = TableBlock(id: BlockID(value: 0), columns: columns, rows: rows)
    var result = ""
    for command in halves[1].split(separator: ";") {
        let w = command.split(separator: " ")
        func n(_ at: Int) -> Int { Int(w[at])! }
        switch w[0] {
        case "ir": table = table.insertingRow(at: n(1))
        case "ic": table = table.insertingColumn(at: n(1), width: Double(n(2)))
        case "rr": table = table.removingRow(at: n(1))
        case "rc": table = table.removingColumn(at: n(1))
        case "rrs": table = table.removingRows(in: n(1)...n(2))
        case "rcs": table = table.removingColumns(in: n(1)...n(2))
        case "m": table = table.mergingCells(in: TableRect(top: n(1), left: n(2), bottom: n(3), right: n(4)))
        default: table = table.splittingCell(at: (row: n(1), column: n(2)))
        }
        result += written(table) + (TableMap(table).isWellFormed ? ";whole" : ";holes") + "/"
    }
    print(result)
}
'''


def case(rng):
    rows, columns = rng.choice([0, 1, 2, 3, 3, 4, 6]), rng.choice([0, 1, 2, 3, 3, 4, 5])
    broken = rng.random() < 0.25
    taken = set()
    number = [0]

    def fresh():
        number[0] += 1
        return number[0]

    def cell(colspan, rowspan, header):
        blocks = [f"{rng.choice('eff')}{fresh()}" for _ in range(rng.choice([0, 1, 1, 1, 2]))]
        return ",".join([str(fresh()), str(colspan), str(rowspan), str(int(header)), str(rng.choice([0, 0, 7]))] + blocks)

    texts = []
    for row in range(rows):
        header = rng.random() < 0.3
        cells = []
        for column in range(columns):
            if (row, column) in taken:
                continue
            colspan, rowspan = 1, 1
            if rng.random() < 0.25:
                width = rng.randrange(1, columns - column + 1)
                while any((row, column + c) in taken for c in range(width)):
                    width -= 1
                colspan, rowspan = width, rng.randrange(1, rows - row + 1)
            taken.update((row + r, column + c) for r in range(rowspan) for c in range(colspan))
            cells.append(cell(colspan, rowspan, header or rng.random() < 0.1))
        if broken:
            if cells and rng.random() < 0.4:
                cells.pop(rng.randrange(len(cells)))
            if rng.random() < 0.4:
                cells.insert(rng.randrange(len(cells) + 1), cell(rng.choice([-1, 0, 1, 2, 9]), rng.choice([-1, 0, 1, 2, 9]), header))
        height = rng.choice(["-", "-", "40"])
        texts.append(" ".join([height] + cells))
    widths = " ".join(str(rng.randrange(1, 300)) for _ in range(columns))

    def command():
        any_ = lambda: rng.choice([-2, -1, 0, 0, 1, 1, 2, 3, 4, 7])
        kind = rng.choice(["ir", "ic", "rr", "rc", "rrs", "rcs", "m", "m", "s", "s"])
        if kind == "ir" or kind in ("rr", "rc"):
            return f"{kind} {any_()}"
        if kind == "ic":
            return f"ic {any_()} {rng.randrange(1, 300)}"
        if kind in ("rrs", "rcs"):
            first = any_()
            return f"{kind} {first} {first + rng.choice([0, 0, 1, 3, 9])}"
        if kind == "m":
            return f"m {any_()} {any_()} {any_()} {any_()}"
        return f"s {rng.randrange(0, 5)} {rng.randrange(0, 5)}"

    return ";".join([widths] + texts) + "|" + ";".join(command() for _ in range(rng.randrange(1, 7)))


swift = os.environ.get("SWIFTC", "swiftc")
(out / "stubs.swift").write_text(STUBS)
(out / "main.swift").write_text(DRIVER)
subprocess.run([swift, "-O", "-module-cache-path", str(out / "modules"), sources / "Model/TableBlock.swift", sources / "Model/TableBlock+Editing.swift",
                sources / "Selection/TableMap.swift", out / "stubs.swift", out / "main.swift", "-o", out / "swift-tables"], cwd=out, check=True)
subprocess.run(["cargo", "build", "--release", "--example", "compare"], cwd=crate, check=True)
target = Path(os.environ.get("CARGO_TARGET_DIR", crate.parent / "target"))
rng = random.Random(args.seed)
cases = [case(rng) for _ in range(args.cases)]
data = "".join(line + "\n" for line in cases)
expected, answered = [subprocess.run([str(program)], input=data, capture_output=True, text=True, check=True).stdout.splitlines()
                      for program in (out / "swift-tables", target / "release/examples/compare")]
if len(expected) != len(cases) or len(answered) != len(cases):
    raise SystemExit(f"expected {len(cases)} replies each, got Swift {len(expected)} and Rust {len(answered)}")
differ = [(line, a, b) for line, a, b in zip(cases, expected, answered) if a != b]
for line, a, b in differ[:3]:
    print(f"{line}\nSwift: {a}\nRust:  {b}")
if differ:
    raise SystemExit(f"{len(differ)} differences")
changed = sum(len(set(a.split("/"))) > 2 for a in expected)
print(f"{len(cases)} cases, seed {args.seed}: no difference ({sum(a.count('/') for a in expected)} commands, {changed} cases with two or more different tables)")
if args.record:
    args.record.write_text("".join(f"{line}>{a}\n" for line, a in zip(cases[:200], expected[:200])))
