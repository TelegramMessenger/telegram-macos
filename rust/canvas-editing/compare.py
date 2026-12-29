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
EDITING = CRATE.parent.parent / "packages/ImageCanvasUI/Sources/PhotoEditing"

DRIVER = r'''
struct Item: CanvasElement {
    var id: Int64; var typedText: String?; var color: CanvasColor?; var sizeValue: CGFloat?
    mutating func setColor(_ c: CanvasColor) { color = c }
    mutating func setSizeValue(_ s: CGFloat) { sizeValue = s }
}
var words: [Substring] = []
var at = 0
func word() -> String { defer { at += 1 }; return String(words[at]) }
func int() -> Int { Int(word())! }
func int64() -> Int64 { Int64(word())! }
func float() -> Double { Double(bitPattern: UInt64(word(), radix: 16)!) }
func bits(_ value: CGFloat) -> String { value.isNaN ? "nan" : String(Double(value).bitPattern, radix: 16) }
func color() -> CanvasColor {
    let r = float(), g = float(), b = float(), a = float()
    return CanvasColor(red: CGFloat(r), green: CGFloat(g), blue: CGFloat(b), alpha: CGFloat(a))
}
func shown(_ c: CanvasColor) -> String { [c.red, c.green, c.blue, c.alpha].map(bits).joined(separator: ",") }
func item() -> Item {
    let id = int64()
    let raw = word()
    let text: String? = raw == "-" ? nil : raw == "=" ? "" : raw
    let c: CanvasColor? = int() == 1 ? color() : nil
    let size: CGFloat? = int() == 1 ? CGFloat(float()) : nil
    return Item(id: id, typedText: text, color: c, sizeValue: size)
}
func shown(_ i: Item) -> String {
    "[\(i.id) \(i.typedText.map { $0.isEmpty ? "=" : $0 } ?? "-") \(i.color.map(shown) ?? "-") \(i.sizeValue.map(bits) ?? "-")]"
}
func tool() -> CanvasTool { CanvasTool(rawValue: int())! }
func answer() -> String {
    var saved: [String: Any] = [:]
    for index in 0 ..< 6 {
        if int() == 1 { saved["\(index)"] = (0 ..< 5).map { _ in float() } as [Double] }
    }
    let settings = CanvasToolSettings(savedStates: saved, savedTool: int())
    let touches = (0 ..< int()).map { _ in int64() }
    let items = (0 ..< int()).map { _ in item() }
    var editing = CanvasEditing<Int64, Item>(settings: settings, touches: touches, entities: items)
    var out: [String] = []
    let states = editing.settings.savedStates
    for index in 0 ..< 6 { out.append(states["\(index)"]!.map { bits(CGFloat($0)) }.joined(separator: ",")) }
    for _ in 0 ..< int() {
        var result = ""
        switch word() {
        case "undo": result = String(editing.restore(.undo))
        case "redo": result = String(editing.restore(.redo))
        case "step": editing.beginStep()
        case "draw":
            let stroke = int64()
            editing.update(undoable: true) { $0.touches.append(stroke) }
        case "select": editing.selectedEntityId = int() == 1 ? int64() : nil
        case "endcontinuous": editing.endContinuousChange()
        case "tool": editing.startDrawing(with: int() == 1 ? tool() : nil)
        case "size":
            let size = float()
            result = editing.setSize(CGFloat(size), final: int() == 1) == .element ? "element" : "tool"
        case "color":
            let c = color()
            result = editing.setColor(c, final: int() == 1) == .element ? "element" : "tool"
        case "add": editing.add(item())
        case "delete": editing.delete(int64())
        case "deleteselected": result = String(editing.deleteSelected())
        case "clear": result = String(editing.clear())
        case "front": editing.moveToFront(int64())
        case "change":
            let size = float()
            result = String(editing.changeSelected { $0.sizeValue = CGFloat(size) })
        case "type":
            let raw = word()
            result = String(editing.changeSelectedText { $0.typedText = raw == "=" ? "" : raw })
        case "starttext": editing.startText(item())
        case "edittext": result = String(editing.editText(int64()))
        default: result = String(editing.finishText(commit: int() == 1))
        }
        func last(_ s: CanvasEditing<Int64, Item>.Snapshot?) -> String { s.map { "\($0.touches)\($0.entities.map { shown($0) }.joined())" } ?? "-" }
        var fields: [String] = [result, "\(editing.touches)", editing.entities.map { shown($0) }.joined(), editing.selectedEntity.map { shown($0) } ?? "-"]
        fields.append(editing.selectedEntityId.map(String.init) ?? "-")
        fields.append(editing.editingEntityId.map(String.init) ?? "-")
        fields.append(String(editing.tool.rawValue))
        fields.append(bits(editing.toolState.size))
        fields.append(shown(editing.drawingColor))
        fields.append(shown(editing.currentColor))
        fields.append(editing.currentColor.hexString)
        fields.append(editing.currentSizeValue.map(bits) ?? "-")
        fields.append(String(editing.undo.count))
        fields.append(String(editing.redo.count))
        fields.append(String(editing.canClear))
        fields.append(last(editing.undo.last))
        fields.append(last(editing.redo.last))
        out.append(fields.joined(separator: " "))
    }
    return out.joined(separator: ";")
}
while let line = readLine() {
    words = line.split(separator: " ")
    at = 0
    print(answer())
}
'''


def raw(value):
    return format(struct.unpack("<Q", struct.pack("<d", value))[0], "x")


def number(r):
    special = [0.0, -0.0, 1.0, -1.0, 2.0, float("inf"), float("-inf"), float("nan")]
    if r.random() < 0.15:
        return raw(r.choice(special))
    return raw(r.choice([r.random(), r.uniform(-0.5, 1.5), r.randrange(256) / 255.0]))


def color(r):
    return " ".join(number(r) for _ in range(4))


def item(r):
    text = r.choice(["-", "-", "=", "a", "b"])
    shade = f"1 {color(r)}" if r.random() < 0.7 else "0"
    size = f"1 {number(r)}" if r.random() < 0.7 else "0"
    return f"{r.randrange(6)} {text} {shade} {size}"


def operation(r):
    kind = r.choice(["undo", "undo", "redo", "step", "draw", "draw", "select", "select", "endcontinuous", "tool", "size", "size", "color", "color",
                     "add", "add", "delete", "deleteselected", "clear", "front", "change", "type", "type", "starttext", "edittext", "edittext", "finish", "finish"])
    if kind in ("draw",):
        return f"{kind} {r.randrange(100)}"
    if kind == "select":
        return f"{kind} 1 {r.randrange(6)}" if r.random() < 0.8 else f"{kind} 0"
    if kind == "tool":
        return f"{kind} 1 {r.randrange(6)}" if r.random() < 0.8 else f"{kind} 0"
    if kind == "size":
        return f"{kind} {number(r)} {r.randrange(2)}"
    if kind == "color":
        return f"{kind} {color(r)} {r.randrange(2)}"
    if kind in ("add", "starttext"):
        return f"{kind} {item(r)}"
    if kind in ("delete", "front", "edittext"):
        return f"{kind} {r.randrange(6)}"
    if kind == "change":
        return f"{kind} {number(r)}"
    if kind == "type":
        return f"{kind} {r.choice(['=', 'a', 'b', 'c'])}"
    if kind == "finish":
        return f"{kind} {r.randrange(2)}"
    return kind


# More steps than the history keeps, then every one of them undone: always recorded.
LONG = " ".join(["0"] * 6 + ["0", "0", "0", "204"] + ["step"] * 102 + ["undo"] * 102)


def case(r):
    words = []
    for _ in range(6):
        words.append("1 " + " ".join(number(r) for _ in range(5)) if r.random() < 0.3 else "0")
    words.append(str(r.randrange(-2, 8)))
    touches = [str(r.randrange(100)) for _ in range(r.randrange(3))]
    words += [str(len(touches)), *touches]
    items = [item(r) for _ in range(r.randrange(4))]
    words += [str(len(items)), *items]
    # Some cases are long enough to reach the limit of the history.
    count = r.randrange(150, 260) if r.random() < 0.005 else r.randrange(1, 30)
    operations = [operation(r) for _ in range(count)]
    words += [str(count), *operations]
    return " ".join(words)


def swift_program(folder):
    main = Path(folder) / "main.swift"
    main.write_text("import Foundation\n" + DRIVER)
    program = Path(folder) / "swift-editing"
    subprocess.run(["swiftc", "-O", "-package-name", "p", str(EDITING / "CanvasTools.swift"), str(EDITING / "CanvasEditing.swift"), str(main), "-o", str(program)], check=True)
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
    count = int(arguments[0]) if arguments else 20000
    if count <= 0 or record < 0:
        raise SystemExit("case count must be positive and record count non-negative")
    subprocess.run(["cargo", "build", "-q", "--release", "-p", "telegram-canvas-editing", "--example", "compare"], cwd=CRATE.parent, check=True)
    metadata = subprocess.run(["cargo", "metadata", "--no-deps", "--format-version", "1"], cwd=CRATE.parent, capture_output=True, text=True, check=True)
    import json
    rust = Path(json.loads(metadata.stdout)["target_directory"]) / "release/examples/compare"
    r = random.Random(4493)
    cases = [LONG] + [case(r) for _ in range(count - 1)]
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
        lines = [f"{c} => {a}" for c, a in zip(cases, ours) if a and (c == LONG or len(c) + len(a) < 5000)][:record]
        (CRATE / "tests/swift.txt").write_text("\n".join(lines) + "\n")
    return 1 if different else 0


if __name__ == "__main__":
    raise SystemExit(main())
