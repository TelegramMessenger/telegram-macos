#!/usr/bin/env python3
"""Runs TelegramReadArguments of the app and this crate on the same calls and compares the answers.

python3 compare.py [--cases 500000] [--seed 1] [--bench] [--record]
"""

import argparse
import os
import random
import re
import subprocess
import tempfile
import unicodedata
from pathlib import Path

HERE = Path(__file__).resolve().parent
SOURCES = HERE.parents[1] / "packages/LoomTelegramAPI/Sources/LoomTelegramAPI"
KINDS = re.search(r"kinds!\(([^)]*)\)", (HERE / "src/lib.rs").read_text(encoding="utf-8"))[1].split()

STUBS = r'''import Foundation
public enum Value: Equatable {
    case null, bool(Bool), int(Int), double(Double), string(String), list([Value])
    var text: String { if case let .string(text) = self { return text }; return "" }
}
public struct TelegramReadSource { var parameters: [TelegramReadParameter] }
'''

HARNESS = r'''
func plain(_ hex: Substring) -> String {
    var bytes: [UInt8] = []
    var index = hex.startIndex
    while index < hex.endIndex {
        let next = hex.index(index, offsetBy: 2)
        bytes.append(UInt8(hex[index..<next], radix: 16)!)
        index = next
    }
    return String(decoding: bytes, as: UTF8.self)
}
func node(_ tokens: inout IndexingIterator<[Substring]>) -> Value? {
    guard let token = tokens.next() else { return nil }
    let rest = token.dropFirst()
    switch token.first! {
    case "n": return .null
    case "b": return .bool(rest == "1")
    case "i": return .int(Int(rest)!)
    case "t": return .string(plain(rest))
    case "l": return .list((0..<Int(rest)!).map { _ in node(&tokens)! })
    default: return .double(0.5)
    }
}
func written(_ value: Value, _ out: inout String) {
    switch value {
    case .null: out += " n"
    case .bool(let flag): out += flag ? " b1" : " b0"
    case .int(let number): out += " i\(number)"
    case .string(let text):
        out += " t"
        for byte in text.utf8 { out += (byte < 16 ? "0" : "") + String(byte, radix: 16) }
    case .list(let values):
        out += " l\(values.count)"
        for value in values { written(value, &out) }
    case .double: out += " o"
    }
}
func read(_ text: String, _ out: inout String) {
    if let p = TelegramReadPeerID(text) { out += " P\(p.namespace),\(p.id)" }
    if let m = TelegramReadMessageID(text) { out += " M\(m.peer.namespace),\(m.peer.id),\(m.namespace),\(m.id)" }
    if let m = TelegramReadMediaID(text) { out += " E\(m.namespace),\(m.id)" }
    if let d = TelegramReadDayDate(text) { out += " D\(d.year),\(d.month),\(d.day)" }
    if let c = TelegramReadMessageCursor(text) {
        let m = c.messageId
        out += " U\(m.peer.namespace),\(m.peer.id),\(m.namespace),\(m.id),\(c.timestamp)"
    }
    if let c = TelegramReadChatCursor(text) {
        let pin = c.pinIndex.map { String($0) } ?? "-"
        out += " C\(c.peer.namespace),\(c.peer.id),\(pin),\(c.messageNamespace),\(c.messageId),\(c.timestamp)"
    }
    if let l = TelegramReadMessageLink(text) {
        var target = ""
        switch l.target {
        case .username(let name): target = "u" + name
        case .channelId(let id): target = "c\(id)"
        }
        let thread = l.threadId.map { String($0) } ?? "-"
        out += " L\(target),\(l.messageId),\(thread)"
    }
}
func readAll(_ value: Value, _ out: inout String) {
    switch value {
    case .string(let text): read(text, &out)
    case .list(let values): for value in values { readAll(value, &out) }
    default: break
    }
}
let bench = CommandLine.arguments.contains("bench")
while let line = readLine() {
    let fields = line.split(separator: "\t", omittingEmptySubsequences: false)
    let parameters = fields[0].split(separator: ",").map { field -> TelegramReadParameter in
        let parts = field.split(separator: ":")
        let flags = Int(parts[1])!
        return TelegramReadParameter("p", kinds[Int(parts[0])!], omittable: flags & 1 == 1, nullable: flags & 2 == 2)
    }
    var tokens = fields[1].split(separator: " ").makeIterator()
    var values: [Value] = []
    while let value = node(&tokens) { values.append(value) }
    let hidden = Set(fields[2].split(separator: " ").map { plain($0) })
    if bench {
        let reps = max(1, 4_000_000 / (line.utf8.count + 400))
        var times: [Double] = []
        var total = 0
        for _ in 0..<15 {
            let start = DispatchTime.now().uptimeNanoseconds
            for _ in 0..<reps { total &+= TelegramReadArguments(parameters, values) == nil ? 0 : 1 }
            times.append(Double(DispatchTime.now().uptimeNanoseconds - start) / Double(reps) / 1000)
        }
        times.sort()
        if total >= 0 { print(String(format: "%.3f", times[7])) }
        continue
    }
    var text = "no"
    if let arguments = TelegramReadArguments(parameters, values) {
        text = "yes"
        if let visible = arguments.excludingHiddenPeers(hidden, parameters: parameters) {
            for value in visible.rawValues { written(value, &text) }
        } else {
            text += " hidden"
        }
    }
    text += "|"
    for value in values { readAll(value, &text) }
    print(text)
}
'''


def swift_source():
    arguments = (SOURCES / "TelegramReadArguments.swift").read_text(encoding="utf-8")
    arguments = re.sub(r"^import .*$", "", arguments, flags=re.M)
    events = (SOURCES / "TelegramEventStreams.swift").read_text(encoding="utf-8")
    sets = re.findall(r"^    public static let (?:messageFilters|callScopes): Set<String> = \[[^\]]*\]$", events, re.M)
    names = ", ".join("." + kind[0].lower() + kind[1:] for kind in KINDS)
    return "\n".join([STUBS, arguments, "public struct TelegramEventFilter {", *sets, "}",
                      f"let kinds: [TelegramReadParameter.Kind] = [{names}]", HARNESS])


WORDS = ["", "a", "abc", "root", "archive", "all", "stickers", "media", "voice", "missed", "incoming", "date",
         "stars", "custom:5", "custom:05", "custom:", "custom:-0", "Stars", " ", "\t\n", "\u200b", "\u00a0 x", "\0",
         "é", "👋", "a b", "Aa_9", "!~", "x" * 63, "x" * 64, "x" * 65, "я" * 33, "y" * 128, "y" * 129, "z" * 1024,
         "z" * 1025, "w" * 4096, "w" * 4097, "q" * 255, "q" * 256, "v" * 100, "v" * 101]
NUMBERS = ["0", "1", "2", "3", "5", "9", "10", "11", "15", "16", "00", "01", "+1", "-1", "-0", "", "10000", "10001",
           "2147483647", "2147483648", "-2147483649", "72057594037927935", "72057594037927936",
           "9223372036854775807", "9223372036854775808", "-9223372036854775808", "99999999999999999999", "1a", "٣"]


def identifier(rng):
    number = lambda good: str(rng.choice(good)) if rng.random() < 0.85 else rng.choice(NUMBERS)
    peer = lambda: f"{number([0, 1, 2])}:{number([1, 5, 777, 72057594037927935])}"
    message = lambda: f"{peer()}:{number([0, 1, 10, 3])}:{number([1, 2, 2147483647])}"
    text = rng.choice([
        lambda: "peer:" + peer(),
        lambda: "message:" + message(),
        lambda: f"media:{number([0, 1, 9, 10, 15])}:{number([1, 5, -5, 9223372036854775807])}",
        lambda: f"m:{message()}:{number([0, 1700000000])}",
        lambda: f"c:{peer()}:{number([0, 5, -1, 10000, 10001])}:{number([0, 1, 2])}:{number([0, 7])}:{number([0, 9])}",
        lambda: f"{rng.choice(['19', '20', '+2', '-1'])}{rng.choice(['70', '00', '24', '26', '99'])}-"
                f"{rng.choice(['01', '02', '04', '12', '13', '00', '+1', '-1'])}-{rng.choice(['01', '28', '29', '30', '31', '32', '00', '+9'])}",
        lambda: rng.choice(["", "https://", "http://", "HTTPS://", "ftp://", " "]) + rng.choice(["t.me/", "T.ME/", "telegram.me/", "www.t.me/", "t.co/"])
                + rng.choice(["", "c/", "c//", "/"]) + rng.choice(["user_1", "ab", "abc", "us er", "c", "5", "a" * 65, "юзер"])
                + rng.choice(["", "/1", "/1/2", "/01", "/+1", "//7", "/1/2/3", "/0", "/2147483648"]) + rng.choice(["", "/", "?x=1", "?/9", "#", " "]),
        lambda: number([1, 1700000000, -5, 100]),
    ])()
    if rng.random() < 0.12 and text:
        at = rng.randrange(len(text))
        text = text[:at] + rng.choice([":", "x", "0", "-", " ", "\0", "\u0301", "é"]) + text[at + rng.choice([0, 1]):]
    return text


def scalar(rng):
    kind = rng.random()
    if kind < 0.55:
        return "t" + (identifier(rng) if rng.random() < 0.7 else rng.choice(WORDS)).encode().hex()
    if kind < 0.85:
        return "i" + str(rng.choice([0, 1, -1, 2, 8, 9, 49, 50, 51, 59, 60, 200, 201, 5000, 5001, 100000, 100001, -43200,
                                     -43201, 50400, 50401, 31536000, 31536001, 2147483647, 2147483648, -2147483648,
                                     -2147483649, 9223372036854775807]))
    return rng.choice(["n", "b0", "b1", "o"])


def one_value(rng):
    if rng.random() < 0.18:
        count = rng.choice([0, 1, 2, 3, 3, 10, 11]) if rng.random() < 0.995 else rng.choice([200, 201])
        first = scalar(rng)
        items = [first if rng.random() < 0.7 else scalar(rng) for _ in range(count)]
        return " ".join([f"l{count}", *items])
    return scalar(rng)


def made(count, seed):
    rng = random.Random(seed)
    for _ in range(count):
        number = rng.choice([1, 1, 1, 1, 2, 3, 0])
        values = [one_value(rng) for _ in range(number)]
        parameters = []
        for value in values:
            kinds = list(range(len(KINDS)))
            if value.startswith("l"):
                kinds = [KINDS.index(k) for k in ["PollOptions", "Strings", "Int64s", "PeerIds", "MessageIds", "NonemptyMessageIds", "String"]]
            elif value.startswith("t") and rng.random() < 0.7:
                kinds = [KINDS.index(k) for k in ["PeerId", "MessageId", "MediaId", "MessageCursor", "ChatCursor", "DayDate", "MessageLink", "Int64"]]
            parameters.append(f"{rng.choice(kinds)}:{rng.choice([0, 0, 1, 2, 3])}")
        if rng.random() < 0.1:
            parameters.append(f"{rng.randrange(len(KINDS))}:{rng.choice([0, 1])}")
        elif rng.random() < 0.05 and parameters:
            parameters.pop()
        hidden = " ".join(f"peer:{rng.choice([0, 1, 2])}:{rng.choice([1, 5, 777])}".encode().hex() for _ in range(rng.choice([0, 0, 1, 3, 9])))
        yield ",".join(parameters), " ".join(values), hidden


def every_scalar():
    write, reaction, link = KINDS.index("WriteText"), KINDS.index("ReactionKey"), KINDS.index("MessageLink")
    for code in range(0x110000):
        if 0xD800 <= code < 0xE000:
            continue
        letter = chr(code)
        for kind, text in ((write, letter), (reaction, "custom:" + letter), (link, "t.me/user/1" + letter),
                           (link, "t.me/user/1?" + letter)):
            yield f"{kind}:0", "t" + text.encode().hex(), ""


def joins(letter):
    """Whether Swift takes this code point and the letter before it as one character."""
    code = ord(letter)
    return (unicodedata.category(letter)[0] == "M" or unicodedata.category(letter) == "Cn" or code in (0x200C, 0x200D, 0x0E33, 0x0EB3, 0xFF9E, 0xFF9F)
            or 0x1F3FB <= code <= 0x1F3FF or 0xE0020 <= code <= 0xE007F)


def marks_a_separator(case):
    """A mark or a joiner right after ':', '/' or '?': Swift takes the two as one character and finds no separator or
    prefix there. The crate compares bytes."""
    for token in case[1].split(" "):
        if token.startswith("t"):
            text = bytes.fromhex(token[1:]).decode()
            if any(before in ":/?" and joins(after) for before, after in zip(text, text[1:])):
                return True
    return False


def lines_of(cases):
    return "".join("\t".join(case) + "\n" for case in cases)


def run(command, text):
    return subprocess.run(command, input=text, capture_output=True, text=True, check=True).stdout


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--cases", type=int, default=500000)
    parser.add_argument("--seed", type=int, default=1)
    parser.add_argument("--bench", action="store_true")
    parser.add_argument("--record", action="store_true")
    options = parser.parse_args()
    with tempfile.TemporaryDirectory() as folder:
        source = Path(folder) / "main.swift"
        source.write_text(swift_source(), encoding="utf-8")
        swift = str(Path(folder) / "swift-check")
        subprocess.run(["swiftc", "-O", str(source), "-o", swift], check=True)
        subprocess.run(["cargo", "build", "--release", "--offline", "-p", "telegram-script-arguments",
                        "--example", "check_diff"], cwd=HERE, check=True)
        target = Path(os.environ.get("CARGO_TARGET_DIR", HERE.parent / "target"))
        rust = str(target / "release/examples/check_diff")
        kind = lambda name: f"{KINDS.index(name)}:0"
        text = lambda value: "t" + value.encode().hex()
        if options.bench:
            rows = [("peer, count", (kind("PeerId") + "," + kind("Count"), text("peer:2:1234567890") + " i50", "")),
                    ("a message of 40 letters", (kind("WriteText"), text("See you at the station tomorrow at nine."), "")),
                    ("100 message ids", (kind("MessageIds"), "l100 " + " ".join([text("message:2:1234567890:0:4321")] * 100), "")),
                    ("a message link", (kind("MessageLink"), text("https://t.me/telegram/12345"), "")),
                    ("a date", (kind("DayDate"), text("2026-12-27"), ""))]
            cases = lines_of(case for _, case in rows)
            for (name, _), a, b in zip(rows, run([swift, "bench"], cases).split(), run([rust, "bench"], cases).split()):
                print(f"{name}: Swift {a} us, Rust {b} us")
            return
        for name, cases in (("random", made(options.cases, options.seed)), ("every scalar", every_scalar())):
            cases = list(cases)
            expected, found = run([swift], lines_of(cases)).split("\n"), run([rust], lines_of(cases)).split("\n")
            unequal = [i for i, (a, b) in enumerate(zip(expected, found)) if a != b]
            wrong = [i for i in unequal if not marks_a_separator(cases[i])]
            if wrong or len(expected) != len(found):
                first = wrong[0] if wrong else 0
                codes = sorted({ord(bytes.fromhex(cases[i][1][1:]).decode()[-1]) for i in wrong if name == "every scalar"})
                raise SystemExit(f"{name}: {len(wrong)} differ, {cases[first]!r}: Swift {expected[first][:200]} Rust {found[first][:200]}\n" + " ".join(f"{c:X}" for c in codes)[:1500])
            accepted = sum(line.startswith("yes") for line in expected)
            read = {letter: sum(line.split("|")[-1].count(" " + letter) for line in expected) for letter in "PMEDUCL"}
            print(f"{name}: fields compared from " + ", ".join(f"{read[letter]} {word}" for letter, word in
                  zip("PMEDUCL", ["chat ids", "message ids", "media ids", "dates", "message cursors", "chat cursors", "links"])))
            print(f"{name}: {len(cases)} calls, {accepted} accepted, {sum(line.startswith('yes hidden|') for line in expected)} hidden, "
                  f"0 differences beside {len(unequal)} with a mark on a separator")
            if options.record and name == "random":
                chosen = [(case, answer) for case, answer in zip(cases, expected) if len(lines_of([case])) < 400 and not marks_a_separator(case)]
                yes = [pair for pair in chosen if not pair[1].startswith("no|")][:60]
                no = [pair for pair in chosen if pair[1].startswith("no|")][:30]
                (HERE / "tests/swift.txt").write_text("".join(lines_of([c])[:-1] + "\t" + a + "\n" for c, a in yes + no), encoding="utf-8")


if __name__ == "__main__":
    main()
