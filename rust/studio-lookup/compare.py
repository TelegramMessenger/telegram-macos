import json
import os
from pathlib import Path
import shlex
import subprocess
import sys
import tempfile

root = Path(__file__).resolve().parent
revision = "c0a39f1f72a5c2862e5b8dc2a0fa7d7b20ec2cc7"
source_path = "packages/AssistantStudio/Sources/AssistantStudio/StudioLookup.swift"
source = subprocess.check_output(["git", "show", f"{revision}:{source_path}"], cwd=root, encoding="utf-8")


def section(start, end):
    return source[source.index(start):source.index(end, source.index(start))]


def answers(tool, count):
    output = subprocess.check_output([*run, tool, str(count)])
    lines = output.splitlines()
    if not output.endswith(b"\n") or len(lines) != count or b"" in lines:
        raise SystemExit(f"{tool}: expected {count} complete answers, got {len(lines)} lines")
    return lines


setup = r'''
import Foundation
typealias LoomRecord = [String: Value]
enum Value: Equatable { case null, bool, int, double, string(String), spans, list([Value]), record(LoomRecord) }
typealias TelegramReadSource = Int
enum TelegramAPICatalog {
    static func sampleResult(_ id: Int) -> Value? { .record(["peer": .string("peer:42")]) }
}
enum StudioCapabilities { static let topics = ["api"] }
struct Term { let text: String, phrase: Bool }
enum LoomDocText {
    static func queryTerms(_ q: String) -> [Term] { terms }
    static func words(_ text: String) -> [String] { text.split(separator:" ").map(String.init) }
    static func excerpt(_ text: String, matching: Int) -> String { "RTL שלום" }
}
struct LoomDocIndex {
    struct Section { let id: String, title = "doc", text = "e\u{301}👩‍💻" }
    struct Hit { let section: Section, parts: [Double], score: Double, matched = 0 }
    func rank(_ q: String, limit: Int) -> [Hit] { hits }
}
enum StudioDocs {
    static let index = LoomDocIndex(), readLine = "read"
    static func size(_ value: Any) -> Int { used }
}
var terms = [Term](), hits = [LoomDocIndex.Hit](), used = 0
let bench = CommandLine.arguments.count == 1
let names = (0..<(bench ? 431 : 31)).map(String.init)
'''

driver = r'''
    static let imagesLine = "image"
    static func buildEntries() -> [Entry] {
        (0..<(bench ? 400 : 24)).map { i in
            let slot = i%24
            let bucket: Bucket = slot < 3 ? .unavailable : slot < 11 ? .data : slot < 12 ? .image : slot < 17 ? .point : slot < 19 ? .starter : .other
            let covers = [["chat"], ["chat post"], ["","post"]][i % 3]
            var e = Entry(bucket, id: names[i], kind: "read", strong: "", source: i%4 == 0 ? i : nil, covers: covers) { ["name":"demo"] }
            if i%2 == 0 { e.needs.insert("peerId") }
            if i%3 == 0 { e.needs.insert("messageId") }
            e.provides = e.needs
            return e
        }
    }
}
func prepare(_ n: Int, _ count: Int) {
    terms = [Term(text:"chat",phrase:n%2==0),Term(text:"post",phrase:n%3==0),Term(text:"recent",phrase:false)]
    used = 5770+n%33
    hits = (0..<count).map { i in
        let parts = [Double((i+n)%19),Double((i*5+n)%23),Double((i*n)%29)]
        let id = names[(i*7+n)%names.count]
        let score = Double((n*17+i*31+i*i)%103)
        return LoomDocIndex.Hit(section:.init(id:id),parts:parts,score:score)
    }
}
if let arg = CommandLine.arguments.dropFirst().first {
    for n in 0..<Int(arg)! {
        prepare(n,n%32)
        let query = n == 1 ? String(repeating:"👩‍💻", count:65536) : "שלום e\u{301}\r\n"
        let r = StudioLookup.reply(query)
        let matches = r["matches"] as! [[String:Any]], docs = r["docs"] as? [[String:Any]] ?? []
        let ids = matches.compactMap{$0["id"] as? String}.joined(separator:",")
        let pages = docs.compactMap{$0["id"] as? String}.joined(separator:",")
        let none = matches.first?["kind"] as? String == "none" ? (matches.first?["summary"] as? String)?.utf8.count ?? -1 : 0
        let fields = (r["records"] as? [String:String])?["Peer"] ?? ""
        print("\(n) => \(ids)|\(pages)|\(docs.first?["text"] != nil)|\(r["images"] != nil)|\(fields)|\(none)")
    }
} else {
    for count in [20,400] {
        prepare(16,count)
        var times = [UInt64](), sink = 0
        let runs = 20000/count
        for _ in 0..<11 {
            let start = DispatchTime.now().uptimeNanoseconds
            for _ in 0..<runs { sink += StudioLookup.reply("query").count }
            times.append((DispatchTime.now().uptimeNanoseconds-start)/UInt64(runs))
        }
        precondition(sink > 0)
        print("\(count) hits \(times.sorted()[5]) ns")
    }
}
'''

program = (setup + section("enum StudioLookup", "        var section:") + "}\n"
           + section("    static let entries:", "    static func neededIds")
           + section("    static func covered", "    static var imagesLine") + driver
           + 'struct RecordNames { static let known = [("Peer", Set(["peer"]))]\n'
           + source[source.index("    var order:"):])
run = shlex.split(os.environ.get("RUNNER", ""))
with tempfile.TemporaryDirectory() as tmp:
    path = Path(tmp)
    (path / "main.swift").write_text(program)
    swift = path / "reference"
    subprocess.run(["swiftc", "-O", str(path / "main.swift"), "-o", swift], check=True)
    subprocess.run(["cargo", "build", "-j3", "--locked", "--release", "--example", "compare"], cwd=root, check=True)
    target = json.loads(subprocess.check_output(["cargo", "metadata", "--no-deps", "--format-version=1"], cwd=root))["target_directory"]
    rust = Path(target) / "release/examples/compare"
    if "--bench" in sys.argv:
        for tool in [swift, rust]:
            subprocess.run([*run, tool], check=True)
    else:
        count = 200000
        expected, actual = answers(swift, count), answers(rust, count)
        errors = [(s, r) for s, r in zip(expected, actual) if s != r]
        print(len(expected), "cases,", len(errors), "differences")
        for pair in errors[:2]:
            print(pair)
        if errors:
            sys.exit(1)
        if "--record" in sys.argv:
            (root / "tests/swift.txt").write_bytes(b"\n".join(expected[:400]) + b"\n")
