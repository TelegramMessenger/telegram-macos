#!/usr/bin/env python3
import argparse
import math
import os
import pathlib
import random
import struct
import subprocess
import tempfile

HERE = pathlib.Path(__file__).resolve().parent
SOURCES = HERE.parents[1] / "packages/LoomTelegramAPI/Sources/LoomTelegramAPI"

STAND_INS = r'''
import Foundation

struct UUID: Hashable {
    static var last = 0
    let number: Int
    init() { Self.last += 1; number = Self.last }
    init(_ number: Int) { self.number = number }
}
struct LoomRecord: Equatable, ExpressibleByDictionaryLiteral {
    var fields: [String: Value]
    init(fields: [String: Value]) { self.fields = fields }
    init(dictionaryLiteral elements: (String, Value)...) { fields = Dictionary(uniqueKeysWithValues: elements) }
    var keys: [String] { fields.keys.sorted() }
    var values: [Value] { keys.map { fields[$0]! } }
    subscript(key: String) -> Value? { get { fields[key] } set { fields[key] = newValue } }
}
enum Value: Equatable {
    case null, bool(Bool), int(Int), string(String), list([Value]), record(LoomRecord)
    static func record(_ fields: [String: Value]) -> Value { .record(LoomRecord(fields: fields)) }
    var asString: String? { if case let .string(text) = self { return text }; return nil }
}
struct TelegramReadPermission { let rawValue: String }
struct TelegramReadSource { let rawValue: String }
struct TelegramTokenBucket {
    var start: TimeInterval, used = 0
    init(burst: Int, now: TimeInterval) { start = now }
    mutating func consume(now: TimeInterval, burst: Int, rate: Double) -> Bool {
        if now - start >= 1 / rate { (start, used) = (now, 0) }
        guard used < burst else { return false }
        used += 1
        return true
    }
    func retryDelay(rate: Double) -> TimeInterval { 1 / rate }
}
enum TelegramValueSizer {
    static func estimateBytes(_ value: Value, limit: Int) -> Int? {
        guard case let .record(fields) = value, case let .int(size)? = fields["size"], size <= limit else { return nil }
        return size
    }
}
struct TelegramReadPeerID: Equatable {
    let namespace: Int32, id: Int64
    init(namespace: Int32, id: Int64) { self.namespace = namespace; self.id = id }
    init?(_ text: String) { return nil }
    var string: String { "peer:\(namespace):\(id)" }
}
struct TelegramReadMessageID: Equatable { let peer: TelegramReadPeerID, namespace: Int32, id: Int32 }
struct TelegramReadArguments {
    func string(_ index: Int) -> String? { nil }
    func bool(_ index: Int) -> Bool? { nil }
    func integer(_ index: Int) -> Int? { nil }
    func peerId(_ index: Int) -> TelegramReadPeerID? { nil }
    func messageId(_ index: Int) -> TelegramReadMessageID? { nil }
}
struct TelegramReadVisibility: Equatable {
    static let suspended = Value.bool(true)
    let hiddenPeerIds: Set<String>, isPrivate: Bool
    func hidesPeer(_ id: String) -> Bool { id.hasPrefix("peer:3:") || hiddenPeerIds.contains(id) }
    func filterEventPayload(_ payload: Value, kind: TelegramEventKind) -> Value? {
        guard !isPrivate, case let .record(fields) = payload, fields["hidden"] == nil else { return nil }
        return payload
    }
}
var held: (UUID, UInt64, TimeInterval) -> Void = { _, _, _ in }
func holds(_ text: String, _ query: String) -> Bool {
    let text = Array(text.utf8), query = Array(query.utf8)
    return text.count >= query.count && (0 ... text.count - query.count).contains { text[$0 ..< $0 + query.count].elementsEqual(query) }
}
'''

HARNESS = r'''
func unhex(_ word: Substring) -> String? {
    guard word != "-" else { return nil }
    let digits = Array(word.utf8)
    return String(decoding: stride(from: 0, to: digits.count, by: 2).map { UInt8(String(decoding: digits[$0 ..< $0 + 2], as: UTF8.self), radix: 16)! }, as: UTF8.self)
}
func real(_ word: Substring) -> Double { Double(bitPattern: UInt64(word, radix: 16)!) }
func flag(_ word: Substring) -> Bool? { word == "-" ? nil : word == "1" }
func numbers(_ word: Substring) -> [Int]? { word == "-" ? nil : word.split(separator: ":").map { Int($0)! } }
func peer(_ word: Substring) -> TelegramReadPeerID? { numbers(word).map { TelegramReadPeerID(namespace: Int32($0[0]), id: Int64($0[1])) } }
func message(_ word: Substring) -> TelegramReadMessageID? {
    numbers(word).map { TelegramReadMessageID(peer: TelegramReadPeerID(namespace: Int32($0[0]), id: Int64($0[1])), namespace: Int32($0[2]), id: Int32($0[3])) }
}
func payload(_ word: Substring) -> Value {
    let parts = word.split(separator: "/", omittingEmptySubsequences: false)
    let ids = parts[3].split(separator: "+").map { unhex($0).map(Value.string) ?? .int(1) }
    var fields: LoomRecord = ["tag": .string(String(parts[1])), "size": .int(Int(parts[4])!)]
    fields[String(parts[2])] = .list(ids)
    if parts[0] == "1" { fields["hidden"] = .bool(true) }
    return .record(fields)
}
func show(_ value: Value) -> String {
    guard case let .record(fields) = value, case let .int(sequence)? = fields["seq"], case let .int(count)? = fields["coalescedCount"],
          let key = fields.keys.first(where: { $0.hasSuffix("Ids") }), case let .list(ids)? = fields[key] else { return "?" }
    return "\(fields["tag"]!.asString!)/\(key)/\(ids.map { $0.asString ?? "#" }.joined(separator: "+"))#\(sequence)x\(count)"
}
func answer(_ line: String) -> String {
    let words = line.split(separator: " ", omittingEmptySubsequences: false)
    if words[0] == "K" {
        guard let kind = TelegramEventKind(sourceName: unhex(words[1])!) else { return "-" }
        return "\(kind.sourceName) \(kind.permission.rawValue)"
    }
    UUID.last = 0
    var out = "", time = 0.0, hidden = Set<String>(), isPrivate = words[0] == "1", cancels: [Int: () -> Void] = [:]
    var sources: [Int: (TelegramEvent) -> Void] = [:], reaction: Substring?
    let bus = TelegramEventBus(visibility: TelegramReadVisibility(hiddenPeerIds: [], isPrivate: isPrivate), now: { time })
    func see() { bus.updateVisibility(TelegramReadVisibility(hiddenPeerIds: hidden, isPrivate: isPrivate)) }
    func react(_ word: Substring) {
        if word.first == "u" { cancels.removeValue(forKey: Int(word.dropFirst())!)?() }
        if word.first == "v" { isPrivate = word == "v1"; see() }
    }
    held = { out += " w\($0.number):\($1):\(String($2.bitPattern, radix: 16))" }
    for word in words.dropFirst() {
        let part = word.split(separator: ",", omittingEmptySubsequences: false)
        switch part[0] {
        case "S":
            time = real(part[18])
            let filter = TelegramEventFilter(filter: unhex(part[3])!, peerId: peer(part[4]), messageId: message(part[5]), incomingOnly: flag(part[6]),
                hasMedia: flag(part[7]), query: unhex(part[8]), minLength: numbers(part[9])?[0], folder: unhex(part[10]), scope: unhex(part[11]))
            let limits = TelegramEventLimits(maxActiveStreams: Int(part[12])!, maxEventsPerMinute: Int(part[13])!, burst: Int(part[14])!,
                eventsPerSecond: real(part[15]), coalesceWindow: real(part[16]), maxPayloadBytes: Int(part[17])!)
            let next = UUID.last + 1
            var isOpen = false, first: Value?
            let cancel = bus.subscribe(pluginId: unhex(part[1])!, kind: TelegramEventKind.allCases[Int(part[2])!], filter: filter, limits: limits,
                upstream: { sources[next] = $0; return {} }) { value in
                guard isOpen else { first = value; return }
                if value == TelegramReadVisibility.suspended { out += " s\(next)"; return }
                out += " e\(next):\(show(value))"
                if let word = reaction { reaction = nil; react(word) }
            }
            if let cancel, first != .null {
                cancels[next] = cancel
                isOpen = true
                out += " o\(next)\(first == nil ? "" : "s")"
            } else { out += cancel == nil ? " full" : " hidden" }
        case "P":
            time = real(part[14])
            let event = TelegramEvent(kind: TelegramEventKind.allCases[Int(part[1])!], timestamp: 0, peerId: peer(part[2]), messageId: message(part[3]),
                payload: payload(part[12]), metadata: TelegramEventMetadata(isIncoming: part[4] == "1", isMention: part[5] == "1", isReply: part[6] == "1",
                    hasMedia: part[7] == "1", chatKind: unhex(part[8]), text: unhex(part[9]), folder: unhex(part[10]), callScope: unhex(part[11])))
            reaction = part[15]
            if let only = numbers(part[13]) { bus.publish(event, subscriptionId: UUID(only[0])) } else { bus.publish(event) }
            reaction = nil
        case "U": react("u" + part[1])
        case "R": bus.removeQuota(for: unhex(part[1])!)
        case "V": isPrivate = part[1] == "1"; hidden = Set(part[2].split(separator: "+").compactMap { peer($0)?.string }); see()
        default: time = real(part[3]); bus.flushCoalesced(id: UUID(Int(part[1])!), generation: numbers(part[2]).map { UInt64($0[0]) })
        }
        out += ";"
    }
    let s = bus.stats
    return out + " [\(s.publishedCount), \(s.deliveredCount), \(s.coalescedCount), \(s.droppedHiddenCount), \(s.droppedRateLimitCount), \(s.droppedBudgetCount), \(s.droppedMemoryCapCount), \(s.activeStreams)]"
}
@main struct Main {
    static func speed(_ streams: Int) {
        var time = 0.0, sum = 0
        let bus = TelegramEventBus(now: { time })
        let limits = TelegramEventLimits(maxActiveStreams: streams, maxEventsPerMinute: 1_000_000, burst: 1_000_000, eventsPerSecond: 1e6, coalesceWindow: 0.1, maxPayloadBytes: 65536)
        for index in 0 ..< streams {
            _ = bus.subscribe(pluginId: "plugin\(index)", kind: .newMessage, filter: TelegramEventFilter(filter: "incoming", minLength: 3), limits: limits) { _ in sum += 1 }
        }
        let event = TelegramEvent(kind: .newMessage, timestamp: 0, peerId: TelegramReadPeerID(namespace: 0, id: 7),
            payload: .record(["size": .int(400)]), metadata: TelegramEventMetadata(text: "A message for the plugins"))
        let times = (0 ..< 15).map { round -> Double in
            let start = DispatchTime.now().uptimeNanoseconds
            for step in 0 ..< 2000 { time = Double(round) * 1000 + Double(step) * 0.5; bus.publish(event) }
            return Double(DispatchTime.now().uptimeNanoseconds - start) / 1000 / 2000
        }
        print("\(streams) streams \(String(format: "%.3f", times.sorted()[7]))", sum == 0 ? "nothing" : "")
    }
    static func main() {
        if CommandLine.arguments.count > 1 { [1, 12, 120].forEach(speed); return }
        while let line = readLine() { print(answer(line)) }
    }
}
'''

SPACES = ["", " ", "\t", "\n", "\r\n", "\u00a0", "\u0085", "\u2028", "\u200b", "\u180e", "\ufeff", "\u001c", "\u3000", "\u2060"]
TEXTS = ["", "a", "ab", "news", "News of the day", "\u00e9", "e\u0301", "\U0001f468\u200d\U0001f469\u200d\U0001f467", "\U0001f1fa\U0001f1e6\U0001f1fa", "a\r\nb", "\u0939\u093f\u0928",
         "\u1112\u1161\u11ab", "\u0645\u0631\u062d\u0628\u0627", "\U0001f44d\U0001f3fd ok", "\u200d", "\u0301a", " a "]
NAMES = ["all", "incoming", "outgoing", "mentions", "replies", "media", "text", "private", "groups", "channels", "bots", "All", "", "none"]
PLUGINS = ["one", "two", "caf\u00e9", "cafe\u0301"]
FOLDERS = ["main", "work", "\u00e9", "e\u0301"]


def text(value):
    return "-" if value is None else value.encode().hex()


def real(value):
    return struct.pack(">d", float(value)).hex()


def sourced(name):
    return "telegram.events.on" + name


class Script:
    def __init__(self, seed):
        self.r = random.Random(seed)
        self.time = self.r.choice([0.0, 100.0, 1e6 + 0.3])
        self.streams = 0
        self.kinds = self.r.sample(range(9), self.r.choice([1, 1, 2, 3])) + [self.r.choice([0, 2, 6, 7])]

    def maybe(self, chance, make):
        return make() if self.r.random() < chance else "-"

    def peer(self):
        return f"{self.r.choice([0, 0, 0, 0, 1, 2, 3])}:{self.r.randrange(1, 4)}"

    def message(self):
        return f"{self.peer()}:{self.r.choice([0, 0, 0, 1, 2])}:{self.r.randrange(1, 3)}"

    def now(self):
        self.time += self.r.choice([0, 0, 0, 0.01, 0.05, 0.25, 0.3, 1, 7, 20, 59.99, 60, 61, -1])
        return real(self.r.choice([math.nan, math.inf, -math.inf]) if self.r.random() < 0.002 else self.time)

    def payload(self, kind):
        r = self.r
        field = "messageIds" if r.random() < 0.1 else {2: "messageIds", 6: "peerIds"}.get(kind, "peerIds")
        many = r.random() < 0.02
        ids = "+".join("-" if r.random() < 0.05 else text(r.choice(FOLDERS) if r.random() < 0.1 else f"id{r.randrange(260 if many else 6)}")
                       for _ in range(r.randrange(90, 150) if many else r.randrange(5)))
        size = r.choice([0, 32, 150, 151, 250, 400, 1000, 1001, 65536, 65537, r.randrange(500)])
        return f"{int(r.random() < 0.03)}/t{r.randrange(99)}/{field}/{ids}/{size}"

    def subscribe(self):
        r = self.r
        filtered = r.random() < 0.6
        some = lambda chance, make: self.maybe(chance if filtered else 0, make)
        self.streams += 1
        query = lambda: text(r.choice(SPACES) + r.choice(["", "a", "new", "\u0301", "a b", "\r\n"]) + r.choice(SPACES))
        limits = [r.choice([1, 2, 3, 6]), r.choice([1, 2, 3, 5, 50]), r.choice([1, 1, 2, 3, 8]), real(r.choice([4, 20, 0.5, 1e-3, 1e9])),
                  real(r.choice([0, 0.1, 0.25, 5, math.inf])), r.choice([1, 150, 250, 400, 1000, 65536])]
        return ["S", text(r.choice(PLUGINS)), r.choice(self.kinds), text(r.choice(NAMES) if filtered else "all"), some(0.2, self.peer), some(0.1, self.message),
                some(0.3, lambda: r.randrange(2)), some(0.2, lambda: r.randrange(2)), some(0.3, query), some(0.3, lambda: r.randrange(-1, 6)),
                some(0.4, lambda: text(r.choice(FOLDERS))), some(0.4, lambda: text(r.choice(["all", "incoming", "missed", "group"]))), *limits, self.now()]

    def publish(self):
        r = self.r
        kind = r.choice(self.kinds)
        shared = r.random() < 0.6
        reaction = r.choice([f"u{r.randrange(1, self.streams + 2)}", "v1", "v0"]) if r.random() < 0.08 else "-"
        return ["P", kind, self.maybe(0.7, self.peer), self.maybe(0.4, self.message), *(r.randrange(2) for _ in range(4)),
                self.maybe(0.8, lambda: text(r.choice(["user", "group", "channel", "bot", "other"]))), self.maybe(0.8, lambda: text(r.choice(TEXTS))),
                self.maybe(0.5, lambda: text(r.choice(FOLDERS))), self.maybe(0.8, lambda: text(r.choice(["incoming", "missed", "group"]))),
                self.payload(kind), "-" if shared else r.randrange(1, self.streams + 2), self.now(), reaction]

    def line(self):
        r = self.r
        steps = [self.subscribe() for _ in range(r.randrange(1, 5))]
        for _ in range(r.choice([3, 8, 15, 25])):
            k = r.random()
            if k < 0.72: steps.append(self.publish())
            elif k < 0.86: steps.append(["F", r.randrange(1, self.streams + 2), self.maybe(0.5, lambda: r.randrange(1, 4)), self.now()])
            elif k < 0.90: steps.append(self.subscribe())
            elif k < 0.94: steps.append(["U", r.randrange(1, self.streams + 2)])
            elif k < 0.96: steps.append(["R", text(r.choice(PLUGINS))])
            else: steps.append(["V", int(r.random() < 0.3), "+".join(self.peer() for _ in range(r.randrange(3)))])
        return " ".join([str(int(r.random() < 0.05))] + [",".join(map(str, step)) for step in steps])


def name(seed):
    r = random.Random(seed)
    names = ["NewMessage", "Edit", "Delete", "Reaction", "ReadState", "Typing", "ChatListChange", "Call", "StoryPosted", "newMessage", "", "Edit\u0301", "Edits"]
    return "K " + text(r.choice([sourced(r.choice(names)), r.choice(names)]))


def cases(count, seed):
    for index in range(count):
        yield name(seed + index) if index % 40 == 1 else Script(seed + index).line()


def build(folder):
    streams = (SOURCES / "TelegramEventStreams.swift").read_text()
    changes = [("Self.coalesceQueue.asyncAfter(deadline: .now() + delay, execute: work)", "held(sub.id, generation, delay)"),
               ("private func flushCoalesced", "func flushCoalesced"), ("private func publish", "func publish"),
               ("text.localizedCaseInsensitiveContains(query)", "holds(text, query)"),
               ("targets = subscriptions.values.filter", "targets = subscriptions.sorted { $0.key.number < $1.key.number }.map(\\.value).filter"),
               ("let subs = Array(subscriptions.values)", "let subs = subscriptions.sorted { $0.key.number < $1.key.number }.map(\\.value)")]
    for old, new in changes:
        if streams.count(old) != 1:
            raise SystemExit(f"expected exactly one Swift source substitution: {old}")
        streams = streams.replace(old, new)
    program = STAND_INS + streams.replace("import LoomCore", "").replace("public ", "") + HARNESS
    (folder / "events.swift").write_text(program)
    subprocess.run(["swiftc", "-O", "-parse-as-library", "events.swift", "-o", "events"], cwd=folder, check=True)
    environment = {**os.environ, "CARGO_TARGET_DIR": str(folder)}
    subprocess.run(["cargo", "build", "--quiet", "--release", "--locked", "--example", "compare"], cwd=HERE, env=environment, check=True)
    return folder / "events", folder / "release/examples/compare"


def run(program, lines):
    return subprocess.run([program], input="\n".join(lines) + "\n", capture_output=True, text=True, check=True).stdout.splitlines()


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--cases", type=int, default=200000)
    parser.add_argument("--seed", type=int, default=1)
    parser.add_argument("--record", action="store_true")
    parser.add_argument("--speed", action="store_true")
    options = parser.parse_args()
    if not options.speed and options.cases <= 0:
        parser.error("--cases must be positive")
    with tempfile.TemporaryDirectory() as folder:
        swift, rust = build(pathlib.Path(folder))
        if options.speed:
            for program in (swift, rust):
                print(program.name, subprocess.run([program, "speed"], capture_output=True, text=True, check=True).stdout, sep="\n")
            return
        lines = list(cases(options.cases, options.seed))
        left, right = run(swift, lines), run(rust, lines)
    if len(left) != len(lines) or len(right) != len(lines):
        raise SystemExit(f"expected {len(lines)} replies, got Swift {len(left)} and Rust {len(right)}")
    different = [index for index in range(len(lines)) if left[index] != right[index]]
    for index in different[:3]:
        print(lines[index], "Swift " + left[index], "Rust  " + right[index], sep="\n")
    print(f"{len(lines)} cases, {len(different)} different, {sum(line.count(' e') for line in left)} events delivered")
    if options.record:
        short = [index for index in range(len(lines)) if len(lines[index]) + len(left[index]) < 1200][:300]
        (HERE / "tests/swift.txt").write_text("".join(f"{lines[index]}\n{left[index]}\n" for index in short))
    raise SystemExit(bool(different))


if __name__ == "__main__":
    main()
