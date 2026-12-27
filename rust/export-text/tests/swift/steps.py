import pathlib
import random
import subprocess
import sys
import tempfile

ROOT = pathlib.Path(__file__).resolve().parents[4]
SOURCES = ROOT / "packages/ChatExportUI/Sources/ChatExport"
STUB = """
struct MessageIndex: Comparable {
    let timestamp: Int32, namespace: Int32, id: Int32, peer: Int64
    static func <(lhs: MessageIndex, rhs: MessageIndex) -> Bool {
        if lhs.timestamp != rhs.timestamp { return lhs.timestamp < rhs.timestamp }
        if lhs.namespace != rhs.namespace { return lhs.namespace < rhs.namespace }
        if lhs.id != rhs.id { return lhs.id < rhs.id }
        return lhs.peer < rhs.peer
    }
}
"""
DRIVER = r"""
import Foundation
func number(_ word: Substring) -> Int64? { word == "-" ? nil : Int64(word)! }
func message(_ word: Substring) -> MessageIndex {
    let p = word.split(separator: ":").map { Int64($0)! }
    return MessageIndex(timestamp: Int32(p[0]), namespace: Int32(p[1]), id: Int32(p[2]), peer: p[3])
}
func shown(_ m: MessageIndex?) -> String { m.map { "\($0.timestamp):\($0.namespace):\($0.id):\($0.peer)" } ?? "-" }
func name(_ effect: ExportEffect) -> String {
    switch effect {
    case let .finish(success): return "Finish { success: \(success) }"
    case .showPassword: return "ShowPassword"
    case .hideBanner: return "HideBanner"
    case .reveal: return "Reveal"
    case .reportCompleted: return "ReportCompleted"
    case .reportFailure: return "ReportFailure"
    }
}
func state(_ words: ArraySlice<Substring>) -> String {
    var state = ExportState(kind: words.first! == "1" ? .account : .chat(title: "t"), downloadsMedia: false)
    var out = ""
    let url = URL(fileURLWithPath: "/x")
    for word in words.dropFirst() {
        let effects: [ExportEffect]
        switch word {
        case "x": effects = state.cancel()
        case "p": effects = state.apply(.progress(ExportProgress()))
        case "e": effects = state.apply(.encrypting(0.5))
        case "f": effects = state.apply(.failed(ExportFailure(.history)))
        default:
            let flags = Array(word.utf8)
            let failed = flags[1] == 49 ? [ExportFailedChat(peerId: 1, reason: ExportFailure(.history))] : []
            effects = state.apply(.completed(url, failedChats: failed, encrypted: flags[2] == 49))
        }
        out += effects.map(name).joined(separator: ",") + "/" + (state.isFinished ? "1" : "0") + ";"
    }
    return out
}
func step(_ w: [Substring]) -> String {
    let selection = ChatExportSelection(from: number(w[0]).map(Int32.init(truncatingIfNeeded:)), until: number(w[1]).map(Int32.init(truncatingIfNeeded:)),
        lowerBound: w[2] == "-" ? nil : message(w[2]), limit: number(w[3]).map { Int($0) })
    let answer = selection.step(message(w[4]), exportable: w[5] == "1", exported: Int(w[6])!)
    return "\(answer)".capitalized + " \(selection.coversWholeChat)"
}
func newest(_ w: [Substring]) -> String {
    var pages = w.dropFirst(3).makeIterator()
    var edges: [String] = []
    let found = ChatExportSelection.newest(Int(w[0])!, from: number(w[1]).map { Int32($0) }, until: number(w[2]).map { Int32($0) }) { edge in
        edges.append(shown(edge))
        guard let page = pages.next() else { return nil }
        let candidates = page.dropFirst().split(separator: ",").map { c -> ChatExportCandidate in
            let p = c.split(separator: "+")
            return ChatExportCandidate(index: message(p[0]), exportable: p[1] == "1")
        }
        return ChatExportEarlierPage(candidates: candidates, hasMoreEarlier: page.first == "1")
    }
    let answer = found.map { "\(shown($0.lowerBound)) \($0.limit.map { "Some(\($0))" } ?? "None")" } ?? "nil"
    return answer + " " + edges.joined(separator: ",")
}
while let line = readLine() {
    let words = line.split(separator: " ", omittingEmptySubsequences: false)
    switch words[0] {
    case "S": print(state(words.dropFirst()))
    case "T": print(step(Array(words.dropFirst())))
    default: print(newest(Array(words.dropFirst())))
    }
}
"""


def message(rng):
    return f"{rng.choice([-2147483648, -1, 0, 2147483647]) if rng.random() < 0.05 else rng.randrange(8)}:{rng.randrange(2)}:{rng.randrange(5)}:{rng.choice([-1, 0, 7])}"


def maybe(rng, value):
    return value if rng.random() < 0.6 else "-"


def case(rng):
    kind = rng.choice("STN")
    if kind == "S":
        ops = [rng.choice(["p", "e", "f", "x", "c00", "c01", "c10", "c11"]) for _ in range(rng.randrange(1, 7))]
        return " ".join(["S", rng.choice("01"), *ops])
    if kind == "T":
        fields = [maybe(rng, str(rng.randrange(-1, 9))), maybe(rng, str(rng.randrange(-1, 9))), maybe(rng, message(rng)),
                  maybe(rng, str(rng.randrange(-1, 6))), message(rng), rng.choice("01"), str(rng.randrange(6))]
        return " ".join(["T", *fields])
    pages = []
    for _ in range(rng.randrange(5)):
        items = ",".join(f"{message(rng)}+{int(rng.random() < 0.7)}" for _ in range(rng.choice([0, 1, 2, 5, 30])))
        pages.append(rng.choice("01") + items)
    head = ["N", str(rng.randrange(-1, 12)), maybe(rng, str(rng.randrange(-1, 9))), maybe(rng, str(rng.randrange(-1, 9)))]
    return " ".join(head + pages)


def main():
    count = int(sys.argv[1]) if len(sys.argv) > 1 else 200000
    seed = int(sys.argv[2]) if len(sys.argv) > 2 else 1
    rng = random.Random(seed)
    cases = "".join(case(rng) + "\n" for _ in range(count))
    with tempfile.TemporaryDirectory() as folder:
        folder = pathlib.Path(folder)
        selection = (SOURCES / "ChatExportSelection.swift").read_text().replace("import Postbox\n", STUB)
        (folder / "selection.swift").write_text(selection)
        (folder / "main.swift").write_text(DRIVER)
        subprocess.run(["swiftc", "-O", "-package-name", "compare", "-o", folder / "swift", SOURCES / "ExportState.swift",
                        folder / "selection.swift", folder / "main.swift"], check=True)
        subprocess.run(["cargo", "build", "--offline", "--release", "-p", "telegram-export-text", "--example", "export_steps"],
                       cwd=ROOT / "rust", check=True)
        target = pathlib.Path(__import__("os").environ.get("CARGO_TARGET_DIR", ROOT / "rust/target"))
        swift = subprocess.run([folder / "swift"], input=cases, capture_output=True, text=True, check=True).stdout.splitlines()
        rust = subprocess.run([target / "release/examples/export_steps"], input=cases, capture_output=True, text=True,
                              check=True).stdout.splitlines()
    different = [(line, a, b) for line, a, b in zip(cases.splitlines(), swift, rust) if a != b]
    for line, a, b in different[:5]:
        print(f"case {line}\n  swift {a}\n  rust  {b}")
    print(f"seed {seed}: {count} cases, {len(swift)} and {len(rust)} answers, {len(different)} differences")
    if len(sys.argv) > 3:
        lines = cases.splitlines()[:600]
        pathlib.Path(sys.argv[3]).write_text("".join(f"{line}\t{answer}\n" for line, answer in zip(lines, swift)))
    return int(bool(different) or len(swift) != count or len(rust) != count)


if __name__ == "__main__":
    raise SystemExit(main())
