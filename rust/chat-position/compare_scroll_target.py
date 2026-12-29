import argparse
import random
import struct
import subprocess
from pathlib import Path

crate = Path(__file__).resolve().parent
source = crate.parents[1] / "packages/ChatUI/Sources/ChatUI/ChatHistoryPipeline.swift"

reference = r"""
import Foundation
enum EngineMessage { typealias Index = MessageIndex }
struct MessageId: Hashable { let peerId: Int64; let namespace: Int32; let id: Int32 }
struct MessageIndex: Comparable {
    let id: MessageId
    let timestamp: Int32
    func withUpdatedTimestamp(_ timestamp: Int32) -> MessageIndex { MessageIndex(id: id, timestamp: timestamp) }
    static func < (lhs: MessageIndex, rhs: MessageIndex) -> Bool {
        if lhs.timestamp != rhs.timestamp { return lhs.timestamp < rhs.timestamp }
        if lhs.id.namespace != rhs.id.namespace { return lhs.id.namespace < rhs.id.namespace }
        if lhs.id.id != rhs.id.id { return lhs.id.id < rhs.id.id }
        return lhs.id.peerId < rhs.id.peerId
    }
}
enum MessageHistoryAnchorIndex: Comparable {
    case message(MessageIndex), lowerBound, upperBound
    static func < (lhs: MessageHistoryAnchorIndex, rhs: MessageHistoryAnchorIndex) -> Bool {
        switch lhs {
        case let .message(left):
            switch rhs {
            case let .message(right): return left < right
            case .lowerBound: return false
            case .upperBound: return true
            }
        case .lowerBound:
            if case .lowerBound = rhs { return false } else { return true }
        case .upperBound: return false
        }
    }
    func isLess(than: MessageIndex) -> Bool {
        switch self {
        case .lowerBound: return true
        case .upperBound: return false
        case let .message(index): return index < than
        }
    }
    func isLessOrEqual(to: MessageIndex) -> Bool {
        switch self {
        case .lowerBound: return true
        case .upperBound: return false
        case let .message(index): return index <= to
        }
    }
}
struct Message {
    let id: MessageId
    let timestamp: Int32
    func withUpdatedTimestamp(_ timestamp: Int32) -> Message { Message(id: id, timestamp: timestamp) }
}
extension MessageIndex { init(_ message: Message) { self.init(id: message.id, timestamp: message.timestamp) } }
struct Node { let stableId: Int; let index: MessageIndex }
indirect enum Entry {
    case UnreadEntry(Node)
    case Other(Node)
    case MessageEntry(Message, Node, Int, Int, Int, Int, Int)
    case groupedPhotos([Entry], Node)
    var node: Node {
        switch self {
        case let .UnreadEntry(node), let .Other(node): return node
        case let .MessageEntry(_, node, _, _, _, _, _): return node
        case let .groupedPhotos(_, node): return node
        }
    }
    var stableId: Int { node.stableId }
    var index: MessageIndex { node.index }
}
struct Appearance { let entry: Entry }
"""

types = r"""
struct Messages { let messages: [Message]; let firstMessage: Message? }
struct Wrapped { let stableId: Int; let entry: Messages; let appearance: Appearance }
struct ChatHistoryView { let filteredEntries: [Wrapped] }
struct TableScrollFocus { let focus: Bool; init(focus: Bool) { self.focus = focus } }
enum TableSavingSide { case upper, aroundIndex(Int) }
enum TableScrollState {
    case top(id: Int, innerId: Int?, animated: Bool, focus: TableScrollFocus, inset: CGFloat)
    case saveVisible(TableSavingSide, Bool)
    case placed(Int, Int?)
    case given
    func swap(to id: Int, innerId: Int? = nil) -> TableScrollState { .placed(id, innerId) }
}
enum ChatHistoryViewScrollPosition {
    case keepInPlace(MessageId)
    case unread(Int)
    case positionRestoration(MessageIndex, CGFloat)
    case index(MessageHistoryAnchorIndex, TableScrollState, Int, Int)
    case scroll(TableScrollState)
}
"""

harness = r"""
var fields: IndexingIterator<[Substring]> = [Substring]().makeIterator()
func number<T: FixedWidthInteger>() -> T { T(fields.next()!)! }
func index() -> MessageIndex {
    let timestamp: Int32 = number(), namespace: Int32 = number(), id: Int32 = number()
    return MessageIndex(id: MessageId(peerId: number(), namespace: namespace, id: id), timestamp: timestamp)
}
func key() -> MessageId {
    let namespace: Int32 = number(), id: Int32 = number()
    return MessageId(peerId: number(), namespace: namespace, id: id)
}
while let line = readLine() {
    fields = line.split(separator: " ").makeIterator()
    let kind: Int = number()
    let difference = Double(bitPattern: number())
    var asked: ChatHistoryViewScrollPosition?
    switch kind {
    case 1: asked = .keepInPlace(key())
    case 2: asked = .unread(0)
    case 3:
        let at = index()
        asked = .positionRestoration(at, CGFloat(Double(bitPattern: number())))
    case 4:
        let bound: Int = number()
        let at = index()
        asked = .index(bound == 0 ? .message(at) : bound == 1 ? .lowerBound : .upperBound, .given, 0, 0)
    case 5: asked = .scroll(.given)
    default: break
    }
    var old: [Wrapped] = []
    for row in 0 ..< (number() as Int) {
        var messages: [Message] = []
        for _ in 0 ..< (number() as Int) { messages.append(Message(id: key(), timestamp: 0)) }
        let item = Entry.Other(Node(stableId: row, index: MessageIndex(id: MessageId(peerId: 0, namespace: 0, id: 0), timestamp: 0)))
        old.append(Wrapped(stableId: row, entry: Messages(messages: messages, firstMessage: messages.first), appearance: Appearance(entry: item)))
    }
    var rows: [Wrapped] = []
    for row in 0 ..< (number() as Int) {
        let rowKind: Int = number()
        let at = index()
        let hasMessage = (number() as Int) == 1
        var album: [Entry] = []
        for inner in 0 ..< (number() as Int) {
            let isMessage = (number() as Int) == 1
            let order = index()
            let node = Node(stableId: inner, index: order)
            album.append(isMessage ? .MessageEntry(Message(id: order.id, timestamp: order.timestamp), node, 0, 0, 0, 0, 0) : .Other(node))
        }
        let node = Node(stableId: row, index: at)
        var entry: Entry = rowKind == 1 ? .UnreadEntry(node) : .Other(node)
        if !album.isEmpty { entry = .groupedPhotos(album, node) }
        let first = hasMessage ? Message(id: at.id, timestamp: at.timestamp) : nil
        rows.append(Wrapped(stableId: row, entry: Messages(messages: [], firstMessage: first), appearance: Appearance(entry: entry)))
    }
    let result = resolveHistoryScrollPosition(from: ChatHistoryView(filteredEntries: old), to: ChatHistoryView(filteredEntries: rows), timeDifference: difference, scrollPosition: asked)
    var target = "none"
    switch result.scrollToItem {
    case let .saveVisible(.aroundIndex(row), _)?: target = "around \(row)"
    case let .saveVisible(.upper, animated)?: target = "upper \(animated ? 1 : 0)"
    case let .top(row, _, _, _, inset)?: target = "top \(row) \(Double(inset).bitPattern)"
    case let .placed(row, inner)?: target = "place \(row) \(inner ?? -1)"
    case .given?: target = "given"
    case nil: break
    }
    print("\(target) / \(result.unreadOpeningAnchor.map { "\($0.base)" } ?? "-1")")
}
"""


def program():
    text = source.read_text(encoding="utf-8")
    start = text.index("private func clampedHistoryScrollTimestamp")
    body = text[start:text.index("struct ChatHistoryRowBuilder")]
    return reference + types + body + harness


def bits(value):
    return struct.unpack("<Q", struct.pack("<d", value))[0]


def generated(seed, count):
    rng = random.Random(seed)
    extremes = [-2**31, -1, 0, 1, 2**31 - 1]

    def small():
        return rng.choice(extremes) if rng.random() < 0.05 else rng.randrange(0, 4)

    def order():
        return f"{small() if rng.random() < 0.3 else rng.randrange(0, 12)} {small()} {small()} {small()}"

    def key():
        return f"{rng.randrange(2)} {rng.randrange(5)} {rng.randrange(2)}"

    special = [0.0, -0.0, 0.5, -0.5, 1.0, -1.0, 3.0, 2.5e9, -2.5e9, float("inf"), float("-inf"), float("nan")]
    for _ in range(count):
        kind = rng.randrange(6)
        out = [str(kind), str(bits(rng.choice(special) if rng.random() < 0.5 else rng.uniform(-4, 4)))]
        pool = [order() for _ in range(rng.randrange(1, 6))]

        def near():
            return rng.choice(pool) if rng.random() < 0.7 else order()

        if kind == 1:
            out.append(key())
        elif kind == 3:
            out += [near(), str(bits(rng.uniform(-500, 500)))]
        elif kind == 4:
            out += [str(rng.choice([0, 0, 0, 0, 1, 2])), near()]
        old = rng.randrange(5)
        out.append(str(old))
        for _ in range(old):
            messages = [key() for _ in range(rng.randrange(3))]
            out.append(str(len(messages)))
            out += messages
        rows = [near() for _ in range(rng.randrange(9))]
        if rng.random() < 0.7:
            rows.sort(key=lambda row: [int(row.split()[i]) for i in (0, 1, 2, 3)])
        out.append(str(len(rows)))
        for row in rows:
            unread = rng.random() < 0.15
            album = rng.randrange(1, 4) if not unread and rng.random() < 0.2 else 0
            out.append(f"{int(unread)} {row} {rng.randrange(2)} {album}")
            out += [f"{int(rng.random() < 0.85)} {near()}" for _ in range(album)]
        yield " ".join(out)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("out", type=Path)
    parser.add_argument("--count", type=int, default=200000)
    parser.add_argument("--seed", type=int, default=4493)
    parser.add_argument("--record", action="store_true")
    args = parser.parse_args()
    out = args.out.resolve()
    out.mkdir(parents=True, exist_ok=True)
    (out / "main.swift").write_text(program(), encoding="utf-8")
    swift = out / "reference"
    subprocess.run(["swiftc", "-O", "-module-cache-path", out / "modules", out / "main.swift", "-o", swift], check=True, cwd=out)
    subprocess.run(["cargo", "build", "--release", "--example", "scroll_target", "--target-dir", out / "target",
                    "--config", "profile.release.overflow-checks=true"], check=True, cwd=crate)
    cases = list(generated(args.seed, args.count))
    data = "".join(case + "\n" for case in cases).encode()
    expected = subprocess.check_output([swift], input=data).decode().splitlines()
    actual = subprocess.check_output([out / "target/release/examples/scroll_target"], input=data).decode().splitlines()
    differences = [i for i, (left, right) in enumerate(zip(expected, actual, strict=True)) if left != right]
    for i in differences[:5]:
        print(cases[i], "Swift", expected[i], "Rust", actual[i])
    kinds = {}
    for answer in expected:
        kinds[answer.split()[0]] = kinds.get(answer.split()[0], 0) + 1
    print(f"{len(cases)} cases, {len(differences)} differences, answers: {kinds}")
    if args.record and not differences:
        rows = [f"{case}\t{answer}\n" for case, answer in zip(cases[:400], expected)]
        (crate / "tests/scroll_target.txt").write_text("".join(rows), encoding="utf-8")
    raise SystemExit(int(bool(differences)))


if __name__ == "__main__":
    main()
