#!/usr/bin/env python3
import random
import struct
import subprocess
import sys
import tempfile
from pathlib import Path

CRATE = Path(__file__).resolve().parent
NEWS = CRATE.parent.parent / "packages/NewsUI/Sources/NewsRules"

DRIVER = r'''
var words: [Substring] = []
var at = 0
func word() -> String { defer { at += 1 }; return String(words[at]) }
func int() -> Int { Int(word())! }
func float() -> Double { Double(bitPattern: UInt64(word(), radix: 16)!) }
func bits(_ value: CGFloat) -> String { value.isNaN ? "nan" : String(Double(value).bitPattern, radix: 16) }
func answer() -> String {
    var out: [String] = []
    switch word() {
    case "T":
        let version = int(), posts = int(), height = float()
        let runs = (0 ..< int()).map { _ in NewsReadingRuns.Run(first: int(), last: int(), top: CGFloat(float()), key: "") }
        var numbered: [NewsReadingRuns.Run] = []
        for (index, run) in runs.enumerated() { numbered.append(.init(first: run.first, last: run.last, top: run.top, key: String(index))) }
        let identities: [String?] = (0 ..< int()).map { _ in let id = word(); return id == "-" ? nil : id }
        guard let table = NewsReadingRuns(version: version, runs: numbered, identities: identities, postCount: posts, rowHeight: CGFloat(height)) else { return "nil" }
        for _ in 0 ..< int() {
            let identity = word(), fraction = float()
            out.append(table.run(identity: identity)?.key ?? "-")
            let placement = table.placement(NewsReading(identity: identity, fraction: fraction, page: nil, jumps: false, snaps: false))
            out.append(placement.map { "\(bits($0.top)),\($0.ordinal),\(bits($0.follow))" } ?? "-")
        }
    case "V":
        let v = (0 ..< 7).map { _ in CGFloat(float()) }
        guard let viewport = NewsReadingViewport(offset: v[0], height: v[1], topInset: v[2], bottomInset: v[3], contentHeight: v[4]) else { return "nil" }
        let placement = NewsReadingRuns.Placement(top: v[5], ordinal: 0, follow: v[6])
        out.append(bits(viewport.followOffset(placement)))
        out.append(viewport.edge(placement)?.rawValue ?? "-")
    case "S":
        var tabs = NewsReadingTabs()
        for _ in 0 ..< int() {
            switch word() {
            case "expect": tabs.expect()
            case "forget": tabs.forget()
            case "switch":
                let tab = int()
                let offset: CGFloat? = int() == 1 ? CGFloat(float()) : nil
                tabs.willSwitch(to: tab, offset: offset)
            case "waits": out.append(String(tabs.waits(on: int())))
            case "saved": out.append(tabs.savedOffset(on: int()).map(bits) ?? "-")
            default: tabs.placed(on: int())
            }
            out.append(String(tabs.isPending))
        }
    default:
        var relay = NewsReadingRelay()
        for _ in 0 ..< int() {
            let operation = word()
            let identity = word(), fraction = float(), jumps = int() == 1, snaps = int() == 1
            let reading = NewsReading(identity: identity, fraction: fraction, page: nil, jumps: jumps, snaps: snaps)
            switch operation {
            case "sent": relay.sent = reading
            case "snaps":
                out.append(String(relay.snaps(reading)))
                out.append(String(relay.snaps(nil)))
            default:
                let take = relay.take(reading, at: float())
                out.append("\(take.sends),\(take.follow)")
            }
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


def number(r):
    special = [0.0, -0.0, 1.0, 0.5, -1.0, 46.0, 23.0, float("inf"), float("-inf"), float("nan"), 1e308, 5e-324]
    value = r.choice(special) if r.random() < 0.15 else r.choice([r.uniform(-2, 2), r.uniform(-100, 4000), r.randrange(-50, 2000) * 0.5])
    return format(struct.unpack("<Q", struct.pack("<d", value))[0], "x")


def identity(r):
    return r.choice(["a", "b", "c", "news:1", "news:2", "x_y", "0", "A"]) + str(r.randrange(4))


def case(r):
    kind = r.choice("TTTVSR")
    if kind == "T":
        ids = [identity(r) if r.random() < 0.85 else "-" for _ in range(r.randrange(0, 30))]
        runs, first = [], r.randrange(-2, 3)
        for _ in range(r.randrange(0, 8)):
            last = first + r.randrange(-1, 6)
            runs.append(f"{first} {last} {number(r)}")
            first = last + r.randrange(0, 4) if r.random() < 0.9 else r.randrange(-3, 30)
        queries = [f"{identity(r)} {number(r)}" for _ in range(r.randrange(1, 8))]
        words = ["T", str(r.randrange(100)), str(r.randrange(-1, 40)), number(r), str(len(runs)), *runs, str(len(ids)), *ids, str(len(queries)), *queries]
    elif kind == "V":
        words = ["V"] + [number(r) for _ in range(7)]
    elif kind == "S":
        operations = []
        for _ in range(r.randrange(1, 20)):
            op, tab = r.choice(["expect", "forget", "switch", "switch", "waits", "saved", "placed", "placed"]), str(r.randrange(3))
            if op == "switch":
                op += f" {tab} " + (f"1 {number(r)}" if r.random() < 0.8 else "0")
            elif op not in ("expect", "forget"):
                op += f" {tab}"
            operations.append(op)
        words = ["S", str(len(operations)), *operations]
    else:
        operations, now = [], 0.0
        for _ in range(r.randrange(1, 16)):
            op = r.choice(["sent", "take", "take", "snaps"])
            text = f"{op} {r.choice(['a', 'b'])} {number(r)} {int(r.random() < 0.25)} {int(r.random() < 0.6)}"
            if op == "take":
                now += r.choice([0.0, 0.1, 0.25, 0.3, -0.1])
                text += " " + format(struct.unpack("<Q", struct.pack("<d", now))[0], "x")
            operations.append(text)
        words = ["R", str(len(operations)), *operations]
    return " ".join(words)


def swift_program(folder):
    partition = (NEWS / "NewsFeedDiff.swift").read_text()
    start = partition.index("package func newsPartitionIndex")
    partition = partition[start:partition.index("\n}\n", start) + 3]
    source = Path(folder) / "main.swift"
    source.write_text((NEWS / "NewsReadingRail.swift").read_text() + partition + DRIVER)
    program = Path(folder) / "swift-rail"
    subprocess.run(["swiftc", "-O", "-package-name", "p", str(source), "-o", str(program)], check=True)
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
    subprocess.run(["cargo", "build", "-q", "--release", "-p", "telegram-news-rail", "--example", "compare"], cwd=CRATE.parent, check=True)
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
