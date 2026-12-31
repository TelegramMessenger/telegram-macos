import argparse
import random
import subprocess
from pathlib import Path

crate = Path(__file__).resolve().parent
source = crate.parents[1] / "packages/ChatCore/Sources/ChatCore/ChatHistoryViewPatch.swift"

stubs = r"""
import Foundation

enum EngineMessage { struct Id: Hashable { let peerId: Int64; let namespace: Int32; let id: Int32 } }
struct MessageFlags: OptionSet { let rawValue: Int; static let Incoming = MessageFlags(rawValue: 1) }
final class Message {
    let flags: MessageFlags
    let id: EngineMessage.Id
    let groupingKey: Int64?
    let stableId: UInt32
    init(_ flags: MessageFlags, _ id: EngineMessage.Id, _ groupingKey: Int64?, _ stableId: UInt32) {
        self.flags = flags
        self.id = id
        self.groupingKey = groupingKey
        self.stableId = stableId
    }
}
struct MessageIndex: Equatable { let id: EngineMessage.Id; let timestamp: Int32 }
struct EntryLocation: Equatable { let index: Int32; let count: Int32 }
struct MonthLocation: Equatable { let indexInMonth: Int32 }
struct Attributes { let authorIsContact: Bool }
struct EngineRawMessageHistoryEntry {
    let message: Message
    let isRead: Bool
    let location: EntryLocation?
    let monthLocation: MonthLocation?
    let attributes: Attributes
    let index: MessageIndex
}
struct EngineItemCacheEntryId: Equatable {}
struct CacheData { let data: Data }
enum AdditionalData { case cacheEntry(EngineItemCacheEntryId, CacheData?) }
final class EngineRawMessageHistoryView {
    let entries: [EngineRawMessageHistoryEntry]
    let earlierId: Int
    let laterId: Int
    let holeEarlier: Int
    let holeLater: Int
    let isLoading: Int
    let isAnchorOnlyWhileLoading: Int
    let peerStoryStats: Int
    let tag: Int
    let additionalData: [AdditionalData]
    init(_ head: [Int], _ entries: [EngineRawMessageHistoryEntry]) {
        earlierId = head[0]
        laterId = head[1]
        holeEarlier = head[2]
        holeLater = head[3]
        isLoading = head[4]
        isAnchorOnlyWhileLoading = head[5]
        peerStoryStats = head[6]
        tag = head[7]
        additionalData = head[8] < 0 ? [] : [.cacheEntry(EngineItemCacheEntryId(), CacheData(data: Data([UInt8(head[8])])))]
        self.entries = entries
    }
}
"""

parsing = r"""
var fields: IndexingIterator<[Substring]> = [Substring]().makeIterator()
func number() -> Int { Int(fields.next()!)! }
var objects: [Int: Message] = [:]
func entries() -> [EngineRawMessageHistoryEntry] {
    var result: [EngineRawMessageHistoryEntry] = []
    for _ in 0 ..< number() {
        let object = number(), incoming = number(), peer = number(), namespace = number(), id = number()
        let grouping = number(), stable = number(), read = number(), timestamp = number()
        let location = number(), count = number(), month = number(), contact = number()
        let messageId = EngineMessage.Id(peerId: Int64(peer), namespace: Int32(namespace), id: Int32(id))
        let message = objects[object] ?? Message(incoming == 1 ? .Incoming : [], messageId, grouping < 0 ? nil : Int64(grouping), UInt32(stable))
        objects[object] = message
        result.append(EngineRawMessageHistoryEntry(message: message, isRead: read == 1, location: location < 0 ? nil : EntryLocation(index: Int32(location), count: Int32(count)),
                                          monthLocation: month < 0 ? nil : MonthLocation(indexInMonth: Int32(month)), attributes: Attributes(authorIsContact: contact == 1),
                                          index: MessageIndex(id: messageId, timestamp: Int32(timestamp))))
    }
    return result
}
while let line = readLine() {
    fields = line.split(separator: " ").makeIterator()
    objects = [:]
    let patchesReads = number() == 1
    let oldObject = number(), newObject = number()
    let oldHead = (0 ..< 9).map { _ in number() }
    let newHead = (0 ..< 9).map { _ in number() }
    let old = EngineRawMessageHistoryView(oldHead, entries())
    let newEntries = entries()
    let new = oldObject == newObject ? old : EngineRawMessageHistoryView(newHead, newEntries)
    var text = "none"
    if let found = ChatHistoryViewPatch.candidates(from: old, to: new, ranksEntryId: EngineItemCacheEntryId(), patchesReads: patchesReads) {
        let reads = found.reads.sorted { ($0.key.peerId, $0.key.namespace, $0.key.id) < ($1.key.peerId, $1.key.namespace, $1.key.id) }
        text = "[\(found.indices.map(String.init).joined(separator: ","))] {\(reads.map { "\($0.key.peerId):\($0.key.namespace):\($0.key.id):\($0.value ? 1 : 0)" }.joined(separator: ","))}"
    }
    print("\(text) / \(ChatHistoryViewPatch.appended(from: old, to: new, ranksEntryId: EngineItemCacheEntryId()) ?? -1)")
}
"""


def function():
    text = source.read_text(encoding="utf-8")
    start = text.index("public struct ChatHistoryViewPatch {")
    limits = text[start:text.index("    public struct Slice {")]
    walk = text[text.index("    private static func sharesFrame("):text.index("    public static func applyAppend(")]
    rank = text[text.index("    private static func rankData("):]
    return (limits + walk + rank).replace("public ", "")


def generated(seed, count):
    rng = random.Random(seed)
    for _ in range(count):
        size = rng.choice([0, 1, 3, rng.randrange(2, 12), rng.randrange(12, 20), rng.randrange(20, 45)])
        head = [rng.randrange(3) for _ in range(8)] + [rng.randrange(-1, 2)]
        other = list(head)
        if rng.random() < 0.08:
            other[rng.randrange(9)] += 1
        table = {}

        def message(key):
            table[key] = [key, int(rng.random() < 0.6), rng.randrange(2), 0, rng.randrange(1, 60),
                          rng.choice([-1, -1, -1, 0, 1]), rng.randrange(50)]
            return key

        def entry(key):
            return [key, int(rng.random() < 0.5), rng.randrange(20),
                    rng.choice([-1, 0, 1]), 3, rng.choice([-1, -1, 2]), int(rng.random() < 0.1)]

        old = [entry(message(index + 1)) for index in range(size)]
        new = [list(row) for row in old]
        for _ in range(rng.choice([0, 1, 1, 2, 3, 18])):
            if not new:
                break
            at = rng.randrange(len(new))
            what = rng.choices(["replace", "read", "field", "swap"], [6, 6, 1, 1])[0]
            if what == "replace":
                before = table[new[at][0]]
                key = message(1000 + len(table))
                table[key][1:] = before[1:]
                if rng.random() < 0.05:
                    column = rng.randrange(1, 7)
                    table[key][column] = table[key][column] + 1 if column > 1 else 1 - table[key][column]
                new[at][0] = key
            elif what == "read":
                new[at][1] = 1 - new[at][1]
            elif what == "field":
                column = rng.randrange(2, 7)
                new[at][column] = new[at][column] + 1
            else:
                to = rng.randrange(len(new))
                new[at], new[to] = new[to], new[at]
        shape = rng.random()
        if shape < 0.3:
            new += [entry(message(2000 + index)) for index in range(rng.choice([1, 2, 5, 16, 17]))]
        elif shape < 0.34 and new:
            new.pop()

        def written(rows):
            out = [str(len(rows))]
            for key, read, timestamp, location, total, month, contact in rows:
                _, incoming, peer, namespace, number, grouping, stable = table[key]
                out += map(str, [key, incoming, peer, namespace, number, grouping, stable, read, timestamp,
                                 location, total, month, contact])
            return out

        same = rng.random() < 0.03
        line = [int(rng.random() < 0.8), 1, 1 if same else 2] + head + other
        yield " ".join(list(map(str, line)) + written(old) + written(old if same else new))


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("out", type=Path)
    parser.add_argument("--count", type=int, default=200000)
    parser.add_argument("--seed", type=int, default=4493)
    parser.add_argument("--record", action="store_true")
    args = parser.parse_args()
    if args.count <= 0:
        parser.error("--count must be positive")
    out = args.out.resolve()
    out.mkdir(parents=True, exist_ok=True)
    (out / "main.swift").write_text(stubs + function() + parsing, encoding="utf-8")
    swift = out / "reference"
    subprocess.run(["swiftc", "-O", "-module-cache-path", out / "modules", out / "main.swift", "-o", swift], check=True, cwd=out)
    subprocess.run(["cargo", "build", "--release", "--example", "view_patch", "--target-dir", out / "target",
                    "--config", "profile.release.overflow-checks=true"], check=True, cwd=crate)
    cases = list(generated(args.seed, args.count))
    data = "".join(case + "\n" for case in cases).encode()

    def answers(binary):
        output = subprocess.check_output([binary], input=data).decode()
        if not output.endswith("\n"):
            raise SystemExit(f"{binary}: missing final newline in replies")
        rows = output.replace("\r\n", "\n")[:-1].split("\n")
        if len(rows) != len(cases):
            raise SystemExit(f"{binary}: expected {len(cases)} replies, got {len(rows)}")
        if any(not row.strip() or "\r" in row for row in rows):
            raise SystemExit(f"{binary}: malformed reply")
        return rows

    expected = answers(swift)
    actual = answers(out / "target/release/examples/view_patch")
    differences = [i for i in range(len(cases)) if expected[i] != actual[i]]
    for i in differences[:3]:
        print(cases[i], "Swift", expected[i], "Rust", actual[i])
    refused = sum(answer.startswith("none") for answer in expected)
    reads = sum("{}" not in answer and not answer.startswith("none") for answer in expected)
    appended = sum(not answer.endswith("/ -1") for answer in expected)
    print(f"{len(cases)} cases, {len(differences)} differences; no patch {refused}, with reads {reads}, appended {appended}")
    if args.record and not differences:
        rows = [f"{case}\t{answer}\n" for case, answer in zip(cases[:300], expected)]
        (out / "recorded.txt").write_text("".join(rows), encoding="utf-8")
    raise SystemExit(int(bool(differences)))


if __name__ == "__main__":
    main()
