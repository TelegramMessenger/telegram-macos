import os
import statistics
import subprocess
import sys
import tempfile
from pathlib import Path

root = Path(__file__).resolve().parent
package = root.parents[1] / "packages/AIAssistantUI"
source = package / "Sources/AssistantRules"
driver = r'''
struct Chat: AssistantHistoryRecords { let records: [Row] = []; let nextId: Int32 = 1 }
struct Row: AssistantHistoryRecord { let id: Int32, outgoing: Bool, widget: String?, agent: Int? }
let texts = ["", " ", "/run", "/\u{301}", "/\u{200d}", "é", "e\u{301}", "אב", "👩‍💻", "\r\n", "a\u{200b}", "مرحبا"]
let times = [-0.0, 0, 19.99, 20, 59.9, 60, 3725, -42, 1e11]
func answer(_ seed: Int) -> String {
    var state = seed
    func draw(_ n: Int) -> Int { state = (state * 1664525 + 1013904223) & 0xffffffff; return (state >> 8) % n }
    func flag() -> Bool { draw(2) == 1 }
    func word() -> String { texts[draw(texts.count)] }
    let store = QueueStore(), box = AssistantOutbox(history: store)
    var parts: [AssistantCallTranscript.Part] = []
    let live = AssistantLiveTranscript(.init(key: "", title: "", started: Date()))
    var out = ""
    for i in 0..<draw(9) {
        let text = word(), order = Int32(draw(5)), plan = draw(8) == 1, file = draw(8) == 1, tried = flag()
        let after = draw(8), turn = flag(), change = draw(5) == 1, native = flag()
        let offer = QueueOffer(after: String(after), turn: turn ? String(i) : nil, change: change ? QueueChange(text: text) : nil)
        store.wait(text, order: order, plan: plan, file: file ? "f" : nil, attempted: tried, native: native ? offer : nil)
        let start = times[draw(times.count)], name = word()
        parts.append((start, flag() ? name : nil, text))
        let line = live.next(text, speaker: name, start: start, end: [start, .nan, .infinity, -.infinity, .greatestFiniteMagnitude][seed % 5])
        out += String(line.id ?? 0)
        live.shown(line, id: Int32(i+1))
    }
    store.isStorageAvailable = draw(8) != 0
    let compact = draw(5) == 0, answering = flag(), checks = flag(), parent = flag()
    switch box.step(compacting: compact, answering: answering, checksTurns: checks, parent: { parent ? "9" : nil }) {
    case .wait: out += "w"
    case .change(let r, let t, _): out += "c\(r.id):\(t)"
    case .offer(let r, let a): out += "o\(r.id):\(a)"
    case .check(let d): out += "k\(d.token)"
    case .deliver: out += "d"
    }
    let shown = word(), reply = (flag() ? shown : word()) + word()
    var answer = AssistantAnswer(started: 0, shown: shown)
    for edit in answer.finish(reply, steps: nil, in: Chat()) {
        if case .answer(let text, _, _, _) = edit { out += "|" + text }
        if case .announce = edit { out += "!" }
    }
    return Data((out + "|" + AssistantCallTranscript.text(parts)).utf8).map { String($0, radix: 16) }.joined(separator: ".")
}
if CommandLine.arguments.count == 2 {
    let count = Int(CommandLine.arguments[1])!
    let parts: [AssistantCallTranscript.Part] = (0..<count).map { (Double($0 * 37 % count), "Speaker \($0 % 3)", "Can you hear me?") }
    let start = DispatchTime.now().uptimeNanoseconds
    var total = 0
    for _ in 0..<(20000/count) { total += AssistantCallTranscript.text(parts).utf8.count }
    print(Double(DispatchTime.now().uptimeNanoseconds - start) / Double(20000/count), total)
} else {
    for seed in 0..<200000 { print(answer(seed)) }
}
'''

with tempfile.TemporaryDirectory() as tmp:
    main = Path(tmp) / "main.swift"
    files = ["AssistantQueueStore", "AssistantOutbox", "AssistantHistoryRecords", "AssistantHistoryEdit",
             "AssistantAnswer", "AssistantLiveTranscript", "AssistantCallTranscript", "AIAssistantLiveWidget", "AIAssistantWidgetData"]
    tests = package / "Tests/AssistantRulesTests"
    swift = "\n".join((source / (name + ".swift")).read_text() for name in files)
    swift += "\n" + (tests / "QueueStoreFixture.swift").read_text().replace("@testable import AssistantRules", "")
    main.write_text(swift + driver)
    binary = Path(tmp) / "swift"
    subprocess.run(["swiftc", "-O", "-package-name", "AIAssistantUI", main, "-o", binary], check=True)
    subprocess.run(["cargo", "build", "--release", "--example", "compare"], cwd=root, check=True)
    target = Path(os.environ.get("CARGO_TARGET_DIR", root.parent / "target"))
    rust = target / "release/examples/compare"
    def run(program, *args):
        return subprocess.check_output([*os.environ.get("RUNNER", "").split(), program, *args], text=True).splitlines()
    if "--bench" in sys.argv:
        for size in ["20", "2000"]:
            times = [[], []]
            totals = set()
            for _ in range(9):
                for values, program in zip(times, [binary, rust]):
                    ns, total = run(program, size)[0].split()
                    totals.add(total)
                    values.append(float(ns))
            assert len(totals) == 1
            print(size, "Swift, Rust ns (min, median)", [(min(t), statistics.median(t)) for t in times])
    else:
        expected, actual = run(binary), run(rust)
        if len(expected) != 200000 or len(actual) != 200000:
            sys.exit(f"expected 200000 replies each, got Swift {len(expected)} and Rust {len(actual)}")
        errors = [i for i, pair in enumerate(zip(expected, actual)) if pair[0] != pair[1]]
        print(len(expected), "cases,", len(errors), "differences", errors[:5])
        if errors:
            i = errors[0]
            print(expected[i], actual[i])
            sys.exit(1)
        if "--record" in sys.argv:
            (root / "tests/swift.txt").write_text("".join(f"{i} {expected[i]}\n" for i in range(0, 200000, 667)))
