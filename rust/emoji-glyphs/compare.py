import argparse
import random
import re
import struct
import subprocess
import unicodedata
from pathlib import Path

parser = argparse.ArgumentParser(description="Give the Swift emoji panel and the Rust crate the same cases and compare the answers byte by byte.")
parser.add_argument("out", type=Path, help="directory for build products")
parser.add_argument("--count", type=int, default=50_000, help="generated cases")
parser.add_argument("--seed", type=int, default=1)
parser.add_argument("--record", action="store_true", help="write the first cases and Swift's answers to tests/panel.txt")
args = parser.parse_args()
if args.count <= 0:
    parser.error("--count must be positive")
out = args.out.resolve()
out.mkdir(parents=True, exist_ok=True)
crate = Path(__file__).resolve().parent
root = crate.parents[1]
data = root / "packages/TelegramHelpers/Sources/TelegramHelpers/EmojiData"
reference = f"bc500427186ee09d708fb34158e560b42e4bca9b:{data.relative_to(root).as_posix()}/EmojiPanel.swift"
panel = subprocess.check_output(["git", "show", reference], cwd=root, encoding="utf-8").split("public final class EmojiPanelStore")[0]
ordering = (data / "EmojiOrdering.swift").read_text(encoding="utf-8").replace("import ContentDigest\n", "")
for name in ("verify", "remote"):
    ordering = re.sub(r"    public static func " + name + r"\(.*?\n    }\n\n", "", ordering, flags=re.S)
ordering = re.sub(r"    public static let publicKey = .*\n", "", ordering)
table = (data / "EmojiOrderingTable.swift").read_text(encoding="utf-8")
driver = out / "main.swift"
driver.write_text(panel + ordering + table + r"""
public struct EmojiFontInventory { public let sequences: [String: String] }

let input = [UInt8](try Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[1])))
var cursor = 0, all = Data()
func number() -> Int { defer { cursor += 4 }; return (0 ..< 4).reduce(0) { $0 | Int(input[cursor + $1]) << ($1 * 8) } }
func string() -> String { let count = number(); defer { cursor += count }; return String(decoding: input[cursor ..< cursor + count], as: UTF8.self) }
func list() -> [String] { return (0 ..< number()).map { _ in string() } }
func word(_ value: Int, _ output: inout Data) { withUnsafeBytes(of: UInt32(value).littleEndian) { output.append(contentsOf: $0) } }
func text(_ value: String, _ output: inout Data) { word(value.utf8.count, &output); output.append(contentsOf: value.utf8) }
func texts(_ values: [String], _ output: inout Data) { word(values.count, &output); for value in values { text(value, &output) } }

while cursor < input.count {
    _ = number()
    let categories = (0 ..< 8).map { _ in list() }
    let excluded = list()
    var sequences: [String: String] = [:]
    var order: [String] = []
    for _ in 0 ..< number() {
        let key = string(), value = string()
        sequences[key] = value
        order.append(value)
    }
    let checkedCount = number()
    let sentence = string()
    var output = Data()
    let given = EmojiOrdering(version: 1, categories: categories, excluded: excluded)
    for row in EmojiPanel.build(ordering: given, inventory: EmojiFontInventory(sequences: sequences)).categories { texts(row, &output) }
    var checked = categories
    while checked.count > checkedCount { checked.removeLast() }
    while checked.count < checkedCount { checked.append([]) }
    var code: UInt8 = 0, bad = ""
    do { try EmojiOrdering(version: 1, categories: checked, excluded: excluded).validate() }
    catch EmojiOrderingError.categoryCount { code = 1 }
    catch EmojiOrderingError.tooManyEmoji { code = 2 }
    catch EmojiOrderingError.invalidEmoji(let value) { code = 3; bad = value }
    catch EmojiOrderingError.duplicate(let value) { code = 4; bad = value }
    output.append(code)
    text(bad, &output)
    text(given.fingerprint, &output)
    texts(EmojiOrdering.split(sentence), &output)
    for value in order {
        output.append(EmojiOrdering.isEmojiSequence(value) ? 1 : 0)
        text(EmojiOrdering.key(value), &output)
    }
    word(output.count, &all)
    all.append(output)
}
FileHandle.standardOutput.write(all)
""", encoding="utf-8")

rng = random.Random(args.seed)
emoji = ["\U0001F600", "\U0001F3FB", "\U0001F3FF", "\u200d", "\ufe0f", "\u20e3", "1", "#", "*", "\U0001F1E6", "\U0001F1FA",
         "\U000E0067", "\U000E007F", "\U0001F3F4", "\U0001F3F3", "\u2764", "\U0001F9D1", "\U0001F400", "\U0001F350",
         "\U0001F6B2", "\U0001F4A1", "\U0001F3C0", "\U0001FAC6", "\u2194", "\u219a", "\u2122", "\u3297", "\U0001F91D"]
other = ["a", "K", "\u212a", "\u00e9", "e", "\u0301", "\u0307", "\u2126", "\u03a9", " ", " ", " ", "\r", "\n", "\u0600", "\u3000", "\u00a0"]


def sequence():
    pool = emoji if rng.random() < 0.9 else emoji + other
    length = rng.choice((1, 1, 1, 2, 2, 3, 4, 7)) if rng.random() < 0.99 else rng.choice((0, 15, 16, 17))
    return "".join(rng.choice(pool) for _ in range(length))


def packed(value):
    value = value.encode()
    return struct.pack("<I", len(value)) + value


def packed_list(values):
    return struct.pack("<I", len(values)) + b"".join(map(packed, values))


def case(number):
    known = [sequence() for _ in range(rng.choice((2, 6, 20, 40)))]
    categories = [[rng.choice(known) if rng.random() < 0.3 else sequence() for _ in range(rng.choice((0, 0, 1, 3, 8)))] for _ in range(8)]
    if number % 5000 == 7:
        categories[rng.randrange(8)] = [chr(0x1F300 + at % 700) + chr(0x1F300 + at // 700) for at in range(rng.choice((2000, 2001)))]
    excluded = [sequence() for _ in range(rng.choice((0, 1, 4)))] if number % 4000 != 9 else [chr(0x1F300 + at % 700) + chr(0x1F400 + at // 700) for at in range(rng.choice((1000, 1001)))]
    inventory = {}
    every = [value for values in categories for value in values][:60] + excluded[:10] + known
    for _ in range(rng.choice((0, 3, 12, 40))):
        value = rng.choice(every) if every and rng.random() < 0.5 else sequence()
        key = value.replace("\ufe0f", "") if rng.random() < 0.95 else sequence()
        inventory[unicodedata.normalize("NFD", key)] = (key, value)
    sentence = "".join(rng.choice(emoji + other) for _ in range(rng.choice((0, 3, 12, 40))))
    body = b"".join(map(packed_list, categories)) + packed_list(excluded)
    body += struct.pack("<I", len(inventory)) + b"".join(packed(key) + packed(value) for key, value in inventory.values())
    body += struct.pack("<I", rng.choice((8, 8, 8, 8, 8, 7, 9, 0))) + packed(sentence)
    return struct.pack("<I", len(body)) + body


def records(blob):
    at = 0
    while at < len(blob):
        if len(blob) - at < 4:
            raise SystemExit("incomplete frame header")
        length = struct.unpack_from("<I", blob, at)[0]
        end = at + 4 + length
        if end > len(blob):
            raise SystemExit("incomplete frame body")
        yield blob[at + 4:end]
        at = end


cases = out / "cases.bin"
cases.write_bytes(b"".join(case(number) for number in range(args.count)))
binary = out / "swift-panel"
subprocess.run(["swiftc", "-O", "-o", str(binary), str(driver)], check=True)
subprocess.run(["cargo", "build", "--quiet", "--release", "--example", "compare_panel", "--manifest-path", str(crate / "Cargo.toml"), "--target-dir", str(out / "target")], check=True)
swift = list(records(subprocess.run([str(binary), str(cases)], check=True, capture_output=True).stdout))
rust = list(records(subprocess.run([str(out / "target/release/examples/compare_panel"), str(cases)], check=True, capture_output=True).stdout))
if len(swift) != args.count or len(rust) != args.count:
    raise SystemExit(f"expected {args.count} replies, got Swift {len(swift)} and Rust {len(rust)}")
different = [number for number, pair in enumerate(zip(swift, rust)) if pair[0] != pair[1]]
print(f"{args.count} cases, {len(different)} differences" + (f", first {different[:5]}" if different else ""))
if args.record and not different:
    lines = [f"{given.hex()}\t{answer.hex()}" for given, answer in zip(records(cases.read_bytes()), swift) if len(given) < 600]
    (crate / "tests/panel.txt").write_text("\n".join(lines[:60]) + "\n")
raise SystemExit(1 if different else 0)
