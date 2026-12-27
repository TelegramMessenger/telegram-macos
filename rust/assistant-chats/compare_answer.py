#!/usr/bin/env python3
import argparse
import os
import random
import subprocess
from pathlib import Path

parser = argparse.ArgumentParser()
parser.add_argument("out", type=Path, help="directory for build products")
parser.add_argument("--cases", type=int, default=100000)
parser.add_argument("--seed", type=int, default=1)
parser.add_argument("--record", type=Path, help="write 200 runs with the answers of Swift to this file")
args = parser.parse_args()
out = args.out.resolve()
out.mkdir(parents=True, exist_ok=True)
crate = Path(__file__).resolve().parent
sources = crate.parents[1] / "packages/AIAssistantUI/Sources/AssistantRules"

DRIVER = r'''
import Foundation

struct R: AssistantHistoryRecord {
    let id: Int32
    let outgoing: Bool
    let widget: Int?
    let agent: Int?
}
struct H: AssistantHistoryRecords {
    let records: [R]
    let nextId: Int32
}

func text(_ word: String) -> String? {
    guard word.hasPrefix("x") else { return nil }
    var bytes: [UInt8] = []
    var rest = word.utf8.dropFirst()
    while !rest.isEmpty {
        bytes.append(UInt8(String(decoding: rest.prefix(2), as: UTF8.self), radix: 16)!)
        rest = rest.dropFirst(2)
    }
    return String(decoding: bytes, as: UTF8.self)
}
func hex(_ text: String) -> String {
    let digits = Array("0123456789abcdef".utf8)
    return "x" + String(decoding: text.utf8.flatMap { [digits[Int($0 >> 4)], digits[Int($0 & 15)]] }, as: UTF8.self)
}
func records(_ word: String) -> [R] {
    word.split(separator: ",").filter { $0 != "-" }.map { part in
        let w = part.split(separator: ":").map(String.init)
        return R(id: Int32(w[0])!, outgoing: w[1] == "1", widget: w[2] == "1" ? 1 : nil, agent: Int(w[3]))
    }
}
func optional<T>(_ value: T?) -> String { value.map { "\($0)" } ?? "-" }
func speaker(_ s: AssistantSpeaker?) -> String { s.map { "\($0.agent)/\(optional($0.round))/\($0.summary ? 1 : 0)" } ?? "-" }
func word(_ edit: AssistantHistoryEdit) -> String {
    switch edit {
    case let .openBubble(id, by): return "open \(id) \(speaker(by))"
    case let .write(words, id): return "write \(hex(words)) \(id)"
    case let .closeBubble(id, words): return "close \(id) \(hex(words))"
    case let .answer(words, id, by, to): return "answer \(hex(words)) \(optional(id)) \(speaker(by)) \(optional(to))"
    case let .addCard(id, data, by): return "add \(id) \(hex(data)) \(speaker(by))"
    case let .showCard(id, data): return "show \(id) \(hex(data))"
    case let .updateCard(id, data): return "update \(id) \(hex(data))"
    case let .moveCard(id, to): return "move \(id) \(to)"
    case let .settleCard(id, state): return "settle \(id) \(state.rawValue)"
    case let .keepCard(id): return "keep \(id)"
    case let .addStopped(id, start, end, after, by): return "stopped \(id) \(start) \(end) \(optional(after)) \(speaker(by))"
    case .announce: return "announce"
    case let .link(id, turn): return "link \(id) \(hex(turn))"
    case let .remove(id): return "remove \(id)"
    case .reply, .addError, .askAgain, .expire, .failCompaction, .replaceStoppedText: return "other"
    }
}

while let line = readLine() {
    let steps = line.split(separator: ";").map { $0.split(separator: " ").map(String.init) }
    let h = steps[0]
    let by = Int(h[0]).map { AssistantSpeaker(agent: $0, round: Int(h[1]), summary: h[2] == "1") }
    var state = AssistantAnswer(started: TimeInterval(Int(h[6])!), by: by, turn: text(h[3]), card: Int32(h[4]), shown: text(h[5])!)
    var result = ""
    for w in steps.dropFirst() {
        var history: H { H(records: records(w[1]), nextId: Int32(w[2])!) }
        var edits: [AssistantHistoryEdit] = []
        switch w[0] {
        case "begin": edits = state.begin(in: history, placeholder: Int32(w[3]))
        case "join": edits = state.join(text(w[3])!)
        case "queue": state.queue()
        case "leave": result += state.leaveQueue() ? "queued " : "free "
        case "write": edits = state.write(text(w[3])!, in: history)
        case "show": edits = state.show(text(w[3])!, in: history)
        case "drop": edits = state.dropCard()
        case "finish": edits = state.finish(text(w[3])!, steps: text(w[4]), in: history)
        case "stop": edits = state.stop(steps: text(w[3]), in: history, now: TimeInterval(Int(w[4])!), continueAfter: Int32(w[5]))
        case "fail": edits = state.fail(steps: text(w[3]), in: history)
        case "suspend": edits = state.suspend(in: history)
        default: state.abandon()
        }
        result += edits.map(word).joined(separator: ",") + "[\(optional(state.asked)) \(optional(state.bubble)) \(optional(state.card)) \(state.turn.map(hex) ?? "-") \(state.isOver ? 1 : 0)]"
    }
    print(result)
}
'''

PIECES = ["a", "b", " ", "  ", "\n", "\r", "\r\n", "\t", "\u00a0", "\u200b", "\u200c", "\u200d", "\u2028", "\u0085", "\u000b", "\u000c",
          "\u001c", "\u001f", "\u180e", "\u3000", "\ufeff", "e", "\u00e9", "\u0301", "\u0323", "\u212b", "\u00c5", "A\u030a", "\u1100",
          "\u1161", "\uac00", "\U0001f468", "\U0001f1e9", "\U0001f3fd", "\u0915", "\u094d", "\u0600", "\ufe0f", "."]


def case(rng):
    pick = lambda: "".join(rng.choice(PIECES) for _ in range(rng.choice([0, 0, 1, 1, 2, 3, 6])))
    hexed = lambda s: "x" + s.encode().hex()
    maybe = lambda value: str(value) if rng.random() < 0.5 else "-"
    records = lambda: ",".join(f"{rng.randrange(6)}:{int(rng.random() < 0.3)}:{int(rng.random() < 0.5)}:{maybe(rng.randrange(3))}"
                               for _ in range(rng.choice([0, 1, 2, 4]))) or "-"
    shown = pick() if rng.random() < 0.3 else ""
    said = shown
    head = (f"{maybe(rng.randrange(3))} {maybe(rng.randrange(3))} {rng.randrange(2)} {hexed(pick()) if rng.random() < 0.3 else '-'} "
            f"{maybe(rng.randrange(6))} {hexed(shown)} {rng.randrange(1000)}")
    steps = [head]
    for _ in range(rng.randrange(1, 12)):
        op = rng.choice(["begin", "join", "queue", "leave", "write", "write", "write", "show", "show", "drop", "finish", "finish", "stop", "fail", "suspend", "abandon"])
        words = f"{op} {records()} {rng.randrange(8)}"
        if op == "begin":
            words += f" {maybe(rng.randrange(6))}"
        elif op in ("join", "show"):
            words += f" {hexed(pick())}"
        elif op == "write":
            delta = pick()
            said += delta
            words += f" {hexed(delta)}"
        elif op == "finish":
            start = rng.choice([said, said, shown, said[:rng.randrange(len(said) + 1)], ""])
            words += f" {hexed(start + pick())} {hexed(pick()) if rng.random() < 0.3 else '-'}"
        elif op in ("stop", "fail"):
            words += f" {hexed(pick()) if rng.random() < 0.3 else '-'}"
            if op == "stop":
                words += f" {rng.randrange(2000)} {maybe(rng.randrange(6))}"
        steps.append(words)
    return ";".join(steps)


swift = os.environ.get("SWIFTC", "swiftc")
names = []
for name in ["AssistantAnswer.swift", "AssistantHistoryEdit.swift", "AssistantHistoryRecords.swift"]:
    (out / name).write_text((sources / name).read_text().replace("package ", ""))
    names.append(name)
(out / "main.swift").write_text(DRIVER)
subprocess.run([swift, "-O", "-module-cache-path", str(out / "modules"), *names, "main.swift", "-o", "swift-answers"], cwd=out, check=True)
subprocess.run(["cargo", "build", "--release", "--example", "answers"], cwd=crate, check=True)
target = Path(os.environ.get("CARGO_TARGET_DIR", crate.parent / "target"))
rng = random.Random(args.seed)
cases = [case(rng) for _ in range(args.cases)]
data = "".join(line + "\n" for line in cases)
expected, answered = [subprocess.run([str(program)], input=data.encode(), capture_output=True, check=True).stdout.decode().split("\n")[:-1]
                      for program in (out / "swift-answers", target / "release/examples/answers")]
assert len(expected) == len(answered) == len(cases), (len(expected), len(answered), len(cases))
differ = [(line, a, b) for line, a, b in zip(cases, expected, answered) if a != b]
for line, a, b in differ[:3]:
    print(f"{line}\nSwift: {a}\nRust:  {b}")
assert not differ, f"{len(differ)} differences"
count = lambda word: sum(a.count(word) for a in expected)
print(f"{len(cases)} runs of calls, seed {args.seed}: no difference (answers {count('answer ')}, cards moved {count('move ')}, "
      f"stopped {count('stopped ')}, announced {count('announce')}, settled {count('settle ')})")
if args.record:
    args.record.write_text("".join(f"{line}>{a}\n" for line, a in zip(cases[:200], expected[:200])))
