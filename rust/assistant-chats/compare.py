#!/usr/bin/env python3
"""Runs AssistantChatList.swift of the app beside this crate on random chat lists and ends with an error at the first difference."""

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
out = args.out.resolve()
out.mkdir(parents=True, exist_ok=True)
crate = Path(__file__).resolve().parent
source = crate.parents[1] / "packages/AIAssistantUI/Sources/AssistantRules/AssistantChatList.swift"

DRIVER = r'''
struct C: AssistantListedChat {
    let id: Int32
    let project: String?
    let created: Int32
    let updated: Int32
    let unread: Int
    let group: Int?
    let isMain: Bool
    let isDisposable: Bool
    let isTemporary: Bool
    let key: String
    let blank: Bool
    let empty: Bool
    let viewers: Int
    let editor: Bool
    let panel: Bool
    let belongs: Bool
    func chatKey(account: Int64) -> String { key }
    static func isTemporary(chatKey: String) -> Bool { chatKey.hasPrefix("t") }
}

func place(_ value: Int) -> AssistantPlace? {
    switch value {
    case -3: return nil
    case -2: return .window
    case -1: return .panel
    default: return .editor(Int32(value))
    }
}

func words(_ edits: [AssistantChatEdit]) -> String {
    edits.map { edit in
        switch edit {
        case let .remove(id): return "r\(id)"
        case let .startOver(id): return "s\(id)"
        case let .create(project): return "c\(project ?? "-1")"
        }
    }.joined(separator: ",")
}

while let line = readLine() {
    let parts = line.split(separator: ";").map { $0.split(separator: " ").map(String.init) }
    let head = parts[0]
    let chats = parts.dropFirst().map { w in
        func n(_ at: Int) -> Int { Int(w[at])! }
        return C(id: Int32(n(0)), project: n(1) < 0 ? nil : w[1], created: Int32(n(2)), updated: Int32(n(3)), unread: n(4), group: nil, isMain: n(5) != 0,
                 isDisposable: n(6) != 0, isTemporary: n(7) != 0, key: w[14], blank: n(8) != 0, empty: n(9) != 0, viewers: n(10), editor: n(11) != 0, panel: n(12) != 0, belongs: n(13) != 0)
    }
    func first(_ id: Int32) -> C? { chats.first { $0.id == id } }
    let places: (Int32) -> Set<AssistantPlace> = { id in
        guard let c = first(id) else { return [] }
        return AssistantPlace.places(of: id, viewers: c.viewers, isInEditor: c.editor, isInPanel: c.panel, belongsToPanel: c.belongs)
    }
    let list = AssistantChatList(chats, current: Int32(head[0])!, places: places, isBlank: { first($0)!.blank }, isEmpty: { first($0)!.empty })
    let at = place(Int(head[1])!)
    let fresh = list.fresh(project: Int(head[4])! < 0 ? nil : head[4], in: at, shared: head[3] == "1")
    let gone = Int32(head[7])!
    let emptied = list.emptied(byRemoving: gone)
    let asked = first(gone).map { C(id: gone, project: nil, created: Int32(head[8])!, updated: 0, unread: 0, group: nil, isMain: false, isDisposable: false,
                                    isTemporary: false, key: $0.key, blank: false, empty: false, viewers: 0, editor: false, panel: false, belongs: false) }
    let same = asked.flatMap { list.same(as: $0) }?.id ?? -1
    let receiver = list.receiver(of: head[6], account: 0, isProgress: head[5] == "1") ?? -1
    let flags = [emptied.contains(.window), emptied.contains(.panel), emptied.contains(.editor(gone))].map { $0 ? "1" : "0" }.joined()
    print("\(words(fresh))|\(words(list.spare()))|\(words(list.leftTemporary(in: at, replacesCurrent: head[2] == "1")))|\(flags)|\(same)|\(receiver)")
}
'''


def case(rng):
    count = rng.choice([0, 1, 2, 3, 4, 6, 9, 15, 40])
    ids = max(1, count + rng.choice([-2, 0, 0, 0, 3]))
    projects = rng.choice([1, 2, 5, 30])
    often = lambda: int(rng.random() < 0.75)
    seldom = lambda: int(rng.random() < 0.2)
    shared = {}
    chats = []
    for _ in range(count):
        chat = rng.randrange(ids)
        if chat not in shared:
            shared[chat] = (often(), often(), rng.choice([0, 0, 0, 1, 2, 3, -1]), seldom(), seldom(), seldom())
        blank, empty, viewers, editor, panel, belongs = shared[chat]
        key = f"{rng.choice('kt')}{rng.randrange(ids)}"
        chats.append(f"{chat} {rng.randrange(-1, projects)} {rng.randrange(3)} {rng.randrange(6)} {rng.choice([0, 0, 0, 1])} {seldom()} "
                     f"{often()} {seldom()} {blank} {empty} {viewers} {editor} {panel} {belongs} {key}")
    pick = lambda: rng.randrange(ids + 1)
    head = (f"{pick()} {rng.choice([-3, -2, -1, pick()])} {seldom()} {often()} {rng.randrange(-1, projects)} {rng.randrange(2)} "
            f"{rng.choice('kt')}{pick()} {pick()} {rng.randrange(3)}")
    return ";".join([head, *chats])


swift = os.environ.get("SWIFTC", "swiftc")
(out / "AssistantChatList.swift").write_text(source.read_text().replace("package ", ""))
(out / "main.swift").write_text(DRIVER)
subprocess.run([swift, "-O", "-module-cache-path", str(out / "modules"), "AssistantChatList.swift", "main.swift", "-o", "swift-chats"], cwd=out, check=True)
subprocess.run(["cargo", "build", "--release", "--example", "compare"], cwd=crate, check=True)
target = Path(os.environ.get("CARGO_TARGET_DIR", crate.parent / "target"))
rng = random.Random(args.seed)
cases = [case(rng) for _ in range(args.cases)]
data = "".join(line + "\n" for line in cases)
expected, answered = [subprocess.run([str(program)], input=data, capture_output=True, text=True, check=True).stdout.splitlines()
                      for program in (out / "swift-chats", target / "release/examples/compare")]
assert len(expected) == len(answered) == len(cases), (len(expected), len(answered), len(cases))
for line, a, b in zip(cases, expected, answered):
    assert a == b, f"{line}\nSwift: {a}\nRust:  {b}"
kinds = [sum(1 for a in expected if test(a.split("|"))) for test in
         (lambda w: w[0].startswith("r"), lambda w: "s" in w[0], lambda w: w[1], lambda w: w[2], lambda w: w[4] != "-1", lambda w: w[5] == "-1")]
print(f"{len(cases)} cases, seed {args.seed}: no difference (fresh removes {kinds[0]}, starts over {kinds[1]}, spare {kinds[2]}, "
      f"left temporary {kinds[3]}, same found {kinds[4]}, no receiver {kinds[5]})")
if args.record:
    args.record.write_text("".join(f"{line}>{a}\n" for line, a in zip(cases[:200], expected[:200])))
