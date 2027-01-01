import argparse
import os
import random
import re
import subprocess
from pathlib import Path

crate = Path(__file__).resolve().parent
revision = "a12b576316b31f77e4b8670e3c0385fdd161de5f"
source_path = "packages/LoomTelegramAPI/Sources/LoomTelegramAPI/TelegramPowerQueries.swift"
dotted_i = {
    11: ("İzmir", [0], [0, 1]),
    12: ("i", [1, 2], [0, 1, 2]),
    73: ("İzmir", [0, 1], [1, 0]),
}
windows_and_whole_hits = {
    63: ("~0301", [1, 3, 4], []),
    64: ("~0307~0323", [1, 2], [2]),
    65: ("आ", [0, 2], [2]),
    66: ("a", [0, 3, 1, 5], [3]),
}
shim = """
public enum Value {
    case string(String), int(Int), double(Double), bool(Bool), list([Value]), record([String:Value]), null
}

public struct LoomShape {
    public static func builder(_ keys: [String]) -> LoomShape { LoomShape() }
    public func make(_ values: [Value]) -> Value { .list(values) }
}

public struct TelegramReadMessageID {
    public let string: String
}
"""
reference = r"""
import Foundation
import LoomCore

func describe(_ value: Value) -> String {
    switch value {
    case let .string(s): return "\(s.utf8.count):" + s
    case let .int(n): return String(n)
    case let .bool(b): return b ? "1" : "0"
    case let .double(d): return String(d.bitPattern, radix: 16)
    case let .list(items): return "[" + items.map(describe).joined(separator: ",") + "]"
    case let .record(r): return describe(.list(r.keys.sorted().compactMap { r[$0] }))
    case .null: return "-"
    }
}

func decode(_ text: String) -> String {
    var units: [UInt16] = []
    let pieces = text.utf8.split(separator: 126, omittingEmptySubsequences: false)
    for (index, piece) in pieces.enumerated() {
        if index != 0 {
            guard let unit = UInt16(String(decoding: piece.prefix(4), as: UTF8.self), radix: 16) else { fatalError() }
            units.append(unit)
        }
        units += String(decoding: piece.dropFirst(index == 0 ? 0 : 4), as: UTF8.self).utf16
    }
    return String(decoding: units, as: UTF16.self)
}

func answer(_ line: Data.SubSequence) -> String {
    let fields = line.split(separator: 124).map { part in
        part.split(separator: 59, omittingEmptySubsequences: false).map { decode(String(decoding: $0, as: UTF8.self)) }
    }
    let h = fields[0]
    var samples: [TelegramAnalyticsSample] = []
    var documents: [TelegramSearchDocument] = []
    var tokens: [Value] = []
    for (index, f) in fields.dropFirst().enumerated() {
        let kinds = f[6].split(separator: ",").map(String.init)
        let time = Int(f[0]) ?? 0
        let link = f[7] == "1"
        samples.append(TelegramAnalyticsSample(id: f[1], peerId: f[2], authorId: f[4] == "-" ? nil : f[4],
            authorTitle: f[5], text: f[8], timestamp: time, mediaKinds: kinds, hasLink: link))
        documents.append(TelegramSearchDocument(peerId: f[2], chatTitle: f[3], messageId: f[1], text: f[8],
            timestamp: time, mediaKinds: kinds, hasLink: link, messageValue: .int(index)))
        tokens.append(.list(f[8].unicodeScalars.split { !CharacterSet.alphanumerics.contains($0) }.map { Value.string(String($0).lowercased()) }))
    }
    let stats = TelegramMessageAnalyticsEngine.computeSync(peerId: "", samples: samples, from: Int(h[3]), to: Int(h[4]),
        maxMessages: Int(h[8]) ?? 2000, topWordsLimit: Int(h[9]) ?? 20)
    let peers = h[2] == "*" ? nil : Set(h[2].split(separator: ",").map(String.init))
    let page = TelegramRankedSearchEngine.searchSync(query: h[0], documents: documents, peerIds: peers, filter: h[1],
        minDate: Int(h[3]), maxDate: Int(h[4]), count: Int(h[5]) ?? 30, offset: Int(h[6]) ?? 0, referenceTimestamp: Int(h[7]))
    guard case let .record(values) = stats, case let .list(p) = page, case let .list(hits) = p[0] else { fatalError() }
    let keys = ["scannedCount", "truncated", "fromTimestamp", "toTimestamp", "totalWords", "avgCharsPerMessage",
                "countsByDay", "countsByHour", "countsBySender", "topWords", "mediaBreakdown"]
    let rows = hits.map { hit -> Value in
        guard case let .list(row) = hit else { fatalError() }
        return .list([row[2], row[4], row[1], row[5]])
    }
    return describe(.list([.list(tokens), .list(keys.compactMap { values[$0] }), p[3], p[4], p[1], .list(rows)]))
}

var output = Data()
for line in FileHandle.standardInput.readDataToEndOfFile().split(separator: 10) {
    for byte in answer(line).utf8 {
        if byte < 32 { output.append(contentsOf: "~\(byte)~".utf8) }
        else { output.append(byte) }
    }
    output.append(10)
}
FileHandle.standardOutput.write(output)
"""


def checking_borders(source):
    for old, new, count in [
        ("func forEachWord(_ text: String, _ consume:", "func forEachWord(_ text: String, ranked: Bool = false, _ consume:", 1),
        ("forEachWord(text) { words.append", "forEachWord(text, ranked: true) { words.append", 1),
        ("forEachWord(doc.text)", "forEachWord(doc.text, ranked: true)", 2),
        ("isWord = alphanumerics.contains(scalar)", "isWord = alphanumerics.contains(scalar) && "
         "!(ranked && start == nil && (scalar.value == 0xfe0e || scalar.value == 0xfe0f))", 1),
        ("let lowerQuery = trimmed.lowercased()", "let lowerQuery = trimmed.lowercased().plainI\n        let shown = Dictionary((TelegramMessageAnalyticsEngine.tokenizeWords(trimmed) + [trimmed.lowercased()])"
         ".map { ($0.plainI, $0) }, uniquingKeysWith: { first, _ in first })", 1),
        ("TelegramMessageAnalyticsEngine.tokenizeWords(trimmed)\n", "TelegramMessageAnalyticsEngine.tokenizeWords(trimmed).map { $0.plainI }\n", 1),
        ("terms.map(Value.string)", "terms.map { Value.string(shown[$0] ?? $0) }", 1),
        (".string(terms[$0.term])", ".string(shown[terms[$0.term]] ?? terms[$0.term])", 1),
        ("doc.text.lowercased()", "doc.text.lowercased().plainI", 2),
        ("let lower = text.lowercased()", "let lower = text.lowercased().plainI", 1),
        ("title.lowercased()", "title.lowercased().plainI", 1),
        ("if token == terms[0]", "if token.plainI == terms[0]", 1),
        ("termIndices[token]", "termIndices[token.plainI]", 1),
        ("if token == lowerQuery {", "if token.plainI == lowerQuery {", 1),
    ]:
        if source.count(old) < count:
            raise SystemExit(f"The Swift reference has no {old}")
        source = source.replace(old, new)
    return (source.replace("hasPhrase || singleFrequency > 0", "hasPhrase")
            .replace("if token.plainI == lowerQuery {", 'if token.plainI.replacingOccurrences(of: "ς", with: "σ") == lowerQuery.replacingOccurrences(of: "ς", with: "σ") {')
            .replace("frequency > 0 || lowerText.range", "lowerText.range")
            .replace("title.lowercased().contains(lowerQuery)", "title.lowercased().range(of: lowerQuery) != nil")
            .replace(".range(of:", ".wholeRange(of:")) + """
extension String {
    var plainI: String { replacingOccurrences(of: "i\\u{307}", with: "i", options: .literal) }
    func wholeRange(of needle: String, options: CompareOptions = []) -> Range<Index>? {
        if let found = range(of: needle, options: options),
           found.lowerBound.samePosition(in: self) != nil, found.upperBound.samePosition(in: self) != nil {
            return found
        }
        guard let start = indices.first(where: { self[$0...].starts(with: needle) }) else { return nil }
        return start..<index(start, offsetBy: needle.count)
    }
}
"""


def build(out, root):
    suffix = ".exe" if os.name == "nt" else ""
    swift, generator, rust = (out / (name + suffix) for name in ("reference", "generate", "compare"))
    try:
        original = subprocess.check_output(["git", "show", f"{revision}:{source_path}"], cwd=root)
    except (OSError, subprocess.CalledProcessError) as error:
        raise SystemExit(f"The Swift reference needs Git history through {revision}") from error
    source = out / "Original.swift"
    source.write_bytes(original)
    (out / "main.swift").write_text(reference, encoding="utf-8")
    (out / "Shim.swift").write_text(shim, encoding="utf-8")
    flags = ["swiftc", "-O", "-module-cache-path", out / "modules"]
    subprocess.run([*flags, "-parse-as-library", "-module-name", "LoomCore", "-emit-module", "-emit-object",
                    "Shim.swift", "-o", "Shim.o"], cwd=out, check=True)
    checked = out / ("checked" + suffix)
    guarded = out / "Checked.swift"
    guarded.write_text(checking_borders(original.decode("utf-8")), encoding="utf-8")
    for engine, program in [(source, swift), (guarded, checked)]:
        subprocess.run([*flags, "-whole-module-optimization", "-I", out, engine, "Shim.o", "main.swift", "-o", program],
                       cwd=out, check=True)
    flags = ["rustc", "--edition=2024", "-O", "-C", "codegen-units=2", "-C", "overflow-checks=on"]
    chars = out / "libtelegram_characters.rlib"
    library = out / "libtelegram_message_search.rlib"
    subprocess.run([*flags, "--crate-name", "telegram_characters", "--crate-type=lib",
                    root / "rust/characters/src/lib.rs", "-o", chars], cwd=out, check=True)
    subprocess.run([*flags, crate / "build.rs", "--extern", f"telegram_characters={chars}", "-o", generator], cwd=out, check=True)
    env = dict(os.environ, OUT_DIR=str(out))
    subprocess.run([generator], cwd=crate, env=env, check=True)
    subprocess.run([*flags, "--crate-name", "telegram_message_search", "--crate-type=lib", crate / "src/lib.rs",
                    "--extern", f"telegram_characters={chars}", "-o", library], cwd=out, env=env, check=True)
    subprocess.run([*flags, crate / "tests/swift.rs", "-L", out, "--extern", f"telegram_message_search={library}",
                    "-o", rust], cwd=out, check=True)
    return swift, rust, checked



def generated(count):
    rng = random.Random(4493)
    vocabulary = ["ПЛАН", "завтра", "ёлочка", "Е\u0308лочка", "Straße", "STRAẞE", "strasse", "İzmir", "I\u0307zmir",
                  "cafe\u0301", "Café", "Ångström", "İ", "e", "باكر", "اَلْعَرَبِيَّةُ", "العربية", "👩🏽‍💻", "🏳️‍🌈",
                  "🔎", "🇩🇪", "1️⃣", "ΣΣ", "１２３", "汉字", "가", "가", "loom", "BLOOM", "MEET", "and", "x42", "42",
                  "the", "Kelvin", "👋", "q\u0323\u0307", "q\u0307\u0323", "http://a", "https://b", "", "alpha"]
    separators = [" ", " ", "-", "_", ".", ",", "~000d~000a", "~0000", "", "/"]
    filters = ["all"] * 9 + ["photos", "videos", "media", "files", "links", "music", "voice", "voiceOrVideo",
                             "gifs", "polls", "unknown"]
    kinds = ["", "photo,video", "sticker", "video", "file", "voice", "music", "link", "poll", "gif", "unknown"]
    times = [-86401, -86400, -1, 0, 3599, 3600, 86399, 86400, 951782400, 1700000000]
    for i in range(count):
        seed = rng.choice(vocabulary)
        query = rng.choice([seed, seed, seed + "!", " " + seed + " ", seed + rng.choice(separators).replace("~0000", "~0009") + rng.choice(vocabulary),
                            " ".join(rng.choices(vocabulary, k=rng.randrange(2, 8)))])
        header = [query, rng.choice(filters), rng.choice(["*", "*", "*", "p", "q,p", ""]),
                  rng.choice(["", "", "-1"]), rng.choice(["", "", "86400"]), rng.choice(["", "0", "2"]),
                  rng.choice(["", "", "-1", "1"]), rng.choice(["", "2592000"]), rng.choice(["", "1", "5"]), rng.choice(["", "0", "3"])]
        case = [";".join(header)]
        for j in range(rng.randrange(1, 7)):
            parts = rng.choices(vocabulary, k=rng.randrange(9))
            if j == 0 or rng.randrange(2):
                parts.insert(rng.randrange(len(parts) + 1), seed)
            if i % 3 == 0 and j == 0:
                parts += [f"~{rng.randrange(0xd800, 0xe000):04x}", "end"]
            body = rng.choice(separators).join(parts)
            if i % 31 == 0 and j == 0:
                body = rng.choice(["x", "İ", "👩🏽‍💻", "e\u0301", "~000d~000a"]) * rng.randrange(40, 185) + body + "z" * 100
            case.append(";".join([str(rng.choice(times)), str(rng.randrange(20)), rng.choice(["p", "q"]),
                                  rng.choice(["", seed, "Work"]), rng.choice(["-", "a", "b", "c"]), str(j),
                                  rng.choice(kinds), str(rng.randrange(2)), body]))
        yield "|".join(case)


def limits():
    for n in (4999, 5000, 5001, 9999, 10000, 10001):
        yield "hit;all;*;;;201;;;99999;51" + "|0;2;p;;a;A;;0;hit" * n
    for n in (7999, 8000, 8001):
        yield "x0;all;*;;;;;;;50|0;1;p;;a;A;;0;" + " ".join(f"x{i:04}" for i in range(n)) + " aaa aaa x0000"
    for n in (49, 50, 51, 179, 180, 181, 199, 200, 201):
        yield "key;all;*;;;9999;;;;51" + "".join(f"|{i*86400};{i};p;;{i};A;;0;key{i}" for i in range(n))
    for before, after in [(0, 136), (0, 137), (40, 97), (41, 96), (41, 97), (140, 250), (500, 0)]:
        yield "café;all;*;;;;;;;|0;1;p;;a;A;;0;" + "👩🏽‍💻" * before + "CAFE\u0301" + "🍐" * after


def answers(program, cases):
    data = ("\n".join(cases) + "\n").encode()
    lines = subprocess.check_output([program], input=data).decode().split("\n")
    if len(lines) != len(cases) + 1 or lines[-1]:
        raise SystemExit(f"{program}: output length differs")
    return lines[:-1]


def hits(answer):
    return [int(n) for n in re.findall(r"\[(\d+),[0-9a-f]+,\[\d+:", answer)]


def compare(programs, cases, stored=False):
    swift, rust, checked = (answers(program, cases) for program in programs)
    differences = 0
    for row, (case, raw, actual, expected) in enumerate(zip(cases, swift, rust, checked, strict=True), 1):
        sigma = stored and row == 20
        if sigma:
            old = "[[0,400b2b020c49ba5e,[4:σσ],"
            new = "[[0,400b9db22d0e5604,[4:σσ],"
            if case != "ΣΣ;all;*;;;;;;;|0;1;p;;a;A;;0;ΟΣ'Α Σ.Σ ΣΣ σσ ςς ΣΣΣ" or raw.count(old) != 1 or expected != raw.replace(old, new):
                raise SystemExit("Unexpected Greek sigma score change in stored case 20")
        elif stored and row in dotted_i:
            query, swift_hits, whole = dotted_i[row]
            if case.partition(";")[0] != query or hits(raw) != swift_hits or hits(expected) != whole:
                raise SystemExit(f"Unexpected hits for stored case {row} ({query})")
        elif stored and row in windows_and_whole_hits:
            query, windows, whole = windows_and_whole_hits[row]
            if case.partition(";")[0] != query or hits(expected) != whole or (os.name == "nt" and hits(raw) != windows):
                raise SystemExit(f"Unexpected hits for stored case {row} ({query})")
        elif stored and raw != expected:
            raise SystemExit(f"Unlisted Foundation difference in stored case {row}")
        if actual != expected:
            raise SystemExit(f"Case {row}: {case}\nSwift {raw}\nChecked {expected}\nRust {actual}")
        differences += not sigma and raw != expected
    return checked, differences


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("out", type=Path)
    parser.add_argument("--count", type=int, default=100000)
    parser.add_argument("--record", action="store_true")
    args = parser.parse_args()
    if args.count < 0:
        parser.error("--count must be nonnegative")
    out = args.out.resolve()
    out.mkdir(parents=True, exist_ok=True)
    programs = build(out, crate.parents[1])
    fixture = crate / "tests/swift.tsv"
    rows = fixture.read_text(encoding="utf-8").splitlines()
    cases = [line.partition("\t")[0] for line in rows]
    results, changed = compare(programs, cases, stored=True)
    new = [case + "\t" + answer for case, answer in zip(cases, results, strict=True)]
    if not args.record and new != rows:
        raise SystemExit("stored Swift answers changed")
    print(f"{len(cases)} stored answers agree ({changed} Foundation differences)")
    boundary, changed = compare(programs, list(limits()))
    if changed:
        raise SystemExit("boundary cases differ")
    print(f"{len(boundary)} boundary cases agree")
    source = generated(args.count)
    differences = 0
    for start in range(0, args.count, 2000):
        _, changed = compare(programs, [next(source) for _ in range(min(args.count - start, 2000))])
        differences += changed
    print(f"{args.count} generated cases agree ({differences} Foundation differences at character boundaries)")
    if args.record:
        fixture.write_bytes(("\n".join(new) + "\n").encode())


if __name__ == "__main__":
    main()
