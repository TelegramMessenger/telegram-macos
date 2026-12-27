import argparse
import json
import os
import re
import sys
import random
import struct
import subprocess
import unicodedata
from pathlib import Path

parser = argparse.ArgumentParser(description="Give the Swift reader and the Rust crate the same texts and compare the answers byte by byte.")
parser.add_argument("out", type=Path, help="directory for build products")
parser.add_argument("--count", type=int, default=100_000, help="generated texts besides the fixed ones")
parser.add_argument("--seed", type=int, default=1)
parser.add_argument("--record", action="store_true", help="write the fixed texts and Swift's answers to tests/recorded.txt")
parser.add_argument("--mac-answers", type=Path, help="folder with swift.in and swift.out of a Mac: check the crate's Apple answers against them")
args = parser.parse_args()
out = args.out.resolve()
out.mkdir(parents=True, exist_ok=True)
crate = Path(__file__).resolve().parent
root = crate.parents[1]
reference = out / "StatisticsChartColumns.swift"
source = root / "packages/TelegramCoreBackend/Sources/TelegramEngineBackend/StatisticsChartColumns.swift"
reference.write_text(source.read_text(encoding="utf-8").replace("import LoomCore\n", ""), encoding="utf-8")
driver = out / "main.swift"
driver.write_text(r"""import Foundation

indirect enum Value { case string(String), double(Double), list([Value]), record([String: Value]) }

func word(_ value: UInt32, _ output: inout Data) { withUnsafeBytes(of: value.littleEndian) { output.append(contentsOf: $0) } }
func text(_ value: String, _ output: inout Data) { word(UInt32(value.utf8.count), &output); output.append(contentsOf: value.utf8) }
func numbers(_ values: [Double], _ output: inout Data) {
    word(UInt32(values.count), &output)
    for value in values { withUnsafeBytes(of: value.bitPattern.littleEndian) { output.append(contentsOf: $0) } }
}

let input = [UInt8](try Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[1])))
var output = Data(), cursor = 0
while cursor < input.count {
    let count = input[cursor ..< cursor + 4].reversed().reduce(0) { $0 << 8 | Int($1) }
    let json = String(decoding: input[cursor + 4 ..< cursor + 4 + count], as: UTF8.self)
    cursor += 4 + count
    do {
        guard let chart = try? StatisticsChartColumns.data(json) else { output.append(0); continue }
        output.append(1)
        numbers(chart.x, &output)
        word(UInt32(chart.series.count), &output)
        for case let .record(series) in chart.series {
            guard case let .string(name) = series["name"], case let .string(color) = series["color"], case let .list(values) = series["values"] else { fatalError() }
            text(name, &output)
            text(color, &output)
            numbers(values.map { if case let .double(value) = $0 { return value } else { fatalError() } }, &output)
        }
    }
}
try output.write(to: URL(fileURLWithPath: CommandLine.arguments[2]))
""", encoding="utf-8")
swift_program = out / "swift-reference"
subprocess.run([os.environ.get("SWIFTC", "swiftc"), "-O", "-module-cache-path", out / "modules", reference, driver, "-o", swift_program], check=True, cwd=out)
env = dict(os.environ, CARGO_TARGET_DIR=str(out / "target"), RUSTFLAGS="-C overflow-checks=on")
subprocess.run(["cargo", "build", "--release", "--offline", "--manifest-path", crate / "Cargo.toml", "--example", "compare"], env=env, check=True)
rust_program = out / "target/release/examples/compare"


def chart(x="[\"x\",1700000000000,1700086400000]", y="[\"y0\",1,2]", types="{\"x\":\"x\",\"y0\":\"line\"}", names="{\"y0\":\"Joined\"}", colors="{\"y0\":\"BLUE#3497ed\"}", columns=None):
    return f"{{\"columns\":{columns or f'[{x},{y}]'},\"types\":{types},\"names\":{names},\"colors\":{colors}}}"


NUMBERS = ["0", "-0", "-0.0", "1", "23.9", "24", "24.5", "1.5", "1e2", "1E+2", "1e-400", "1e308", "1e400", "-1e400", "9007199254740993", "9007199254740993.0", "9223372036854775807",
           "9223372036854775808", "9223372036854775809.5", "-9223372036854775808", "-9223372036854775809", "-9223372036854775810.0", "18446744073709551614", "18446744073709551615",
           "18446744073709551616", "-18446744073709551615", "1e19", "1.8e19", "0.1000000000000000055511151231257827", "12345678901234567890.5", "1.00000000000000000001",
           "100000000000000000000000000000000000000000", "340282366920938463463374607431768211456", "1.7976931348623157e308", "5e-324", "-58365940508.66E+0", "-105230.36698521E+0", "-59.709954094702E+0", "-6824.62142719E+19", "-410511782397E+115", "58365940508.66E+00", "1234567890123456E5", "123456789012345E+5", "4.4075861047887137e+133", "229323678014684721e7", "1.234567890123456789e-129", "1700000000000", "-1700000000000",
           "01", "+1", ".5", "1.", "NaN", "Infinity", "true", "false", "null", "[1]", "{}"]
TEXTS = ["12", "-12.5", "+1", ".5", "1.", "1e3", " 1", "1 ", "1_0", "", "inf", "-infinity", "nan", "nan(1)", "1e400", "4e-400", "0x10", "0X1.8p1", "-0x1", "+0x.8p1", "0x1.p1", "0x", "0xp1",
         "0x1p", "0x1p+", "0x1p-2", "0x1p1023", "0x1p1024", "0x1p-1074", "0x1p-1075", "-0x3c15.6d5ff04c09p-1038", "0x3c156d5ff04c09p-1078", "0x1.fffffffffffff8p-1023", "0x1.0000000000000008p-1075", "0x3p-1076", "0x1p-1076", "0x1.fffffffffffffffp-1023", "0x1.00000000000018p-1070", "0x3c156d5ff04c09p-1073", "0x10000000000000000000001p-1160", "0x1.0000000000001p-1075", "0x1.fffffffffffff8p1023", "0x20000000000001", "0x200000000000010000000000001p0",
         "0x1p99999999999", "1\\u0000", "1\\u0000x", "0x1\\u0000", "--1", "+-1", "0x-1", "1d2", "0b1", "١"]
COLORS = ["BLUE#3497ed", "Red", "red#", "#ff0000", "ff0000", "ff0000aa", "#FF00", "#+12345", "#-00000", "#-00001", "#12345g", "PINK", "pin\\u212a", "x#pink", "pink#zz", "a#b#c0c0c0",
          "red#\\u0301xxxxx", "#\\u0301ff0000", "red\\u0301#ff0000", "#ffffff\\u0301", "#ｆｆ0000", "", "#", "######", "GOLDEN#ffcc00", "indigo", "İndigo", "#0x1234"]
IDS = ["y0", "y1", "x", "é", "e\\u0301", "", "Å", "\\u212b"]
TYPES = ["x", "line", "bar", "area", "step", "pie", "", "Line", "line\\u0301"]

fixed = [chart()]
fixed += [chart(y=f"[\"y0\",{number},2]") for number in NUMBERS] + [chart(x=f"[\"x\",{number},1]") for number in NUMBERS]
fixed += [chart(y=f"[\"y0\",\"{value}\",2]") for value in TEXTS]
fixed += [chart(columns="[[\"x\",1,2]," + ",".join(["[\"y0\",1,2]"] * 3000) + "]")]
fixed += [chart(colors=f"{{\"y0\":\"{color}\"}}") for color in COLORS]
fixed += [chart(y="[\"y0\",1]"), chart(y="[\"y0\",1,2,3]"), chart(y="[]"), chart(x="[\"x\"]", y="[\"y0\"]"), chart(columns="[]"), chart(columns="{}"), chart(columns="[1]"),
          chart(names="{}"), chart(colors="{}"), chart(types="{}"), chart(names="{\"y0\":1}"), chart(names="{\"y0\":\"a\",\"z\":1}"), chart(types="{\"x\":\"x\",\"y0\":\"line\",\"z\":null}"),
          chart(names="{\"y0\":\"a\",\"y0\":\"b\"}"), chart(types="{\"x\":\"x\",\"y0\":\"pie\",\"y0\":\"line\"}"), chart(y="[\"é\",1,2]", types="{\"x\":\"x\",\"e\\u0301\":\"line\"}", names="{\"é\":\"n\"}", colors="{\"e\\u0301\":\"red\"}"),
          chart(columns="[[\"x\",1,2]]"), chart(columns="[[\"y0\",1,2]]"), chart(columns="[[\"x\",1,2],[\"x\",3,4],[\"y0\",1,2]]"), chart(columns="[[1,1,2],[\"y0\",1,2]]"),
          chart()[:-1] + ",}", "\ufeff" + chart(), chart() + " x", " " + chart() + "\n", "[]", "{}", "1", "", chart(y="[\"y0\",1,2,]"), chart(y="[\"y0\",1,,2]"),
          chart(columns="[[\"x\",1,2],[\"y0\",1,2]],\"columns\":[[\"x\",5,6],[\"y0\",7,8]]"), "{\"a\":" + "[" * 600 + "]" * 600 + ",\"columns\":[]}"]
fixed += [chart()[:end] for end in range(len(chart()))]

rng = random.Random(args.seed)


def number():
    kind = rng.randrange(10)
    if kind == 0:
        return rng.choice(NUMBERS)
    if kind == 1:
        return f"\"{rng.choice(TEXTS)}\""
    if kind == 2:
        return str(rng.randrange(-10**30, 10**30) if rng.random() < 0.3 else rng.randrange(-10**20, 10**20))
    if kind == 3:
        whole = str(rng.randrange(10**rng.randrange(1, 25)))
        fraction = "".join(rng.choice("0000123456789") for _ in range(rng.randrange(1, 25)))
        return rng.choice(["", "-"]) + whole + "." + fraction + rng.choice(["", f"e{rng.randrange(-30, 30)}"])
    if kind == 4:
        return repr(struct.unpack("<d", rng.randbytes(8))[0]).replace("nan", "1").replace("inf", "2")
    if kind == 5:
        return f"\"{rng.choice(['', '-'])}0x{rng.randrange(1, 1 << rng.randrange(1, 90)):x}.{rng.randrange(1 << 40):x}p{rng.randrange(-1200, 1100)}\""
    if kind == 6:
        return str(1600000000000 + rng.randrange(10**11))
    if kind == 7:
        return f"{rng.randrange(1000)}e{rng.randrange(-330, 330)}"
    digits = str(rng.randrange(1, 10 ** rng.randrange(1, 30)))
    if rng.random() < 0.5:
        cut = rng.randrange(len(digits))
        digits = (digits[:cut] or "0") + "." + (digits[cut:] or "0")
    power = rng.randrange(-360, 360) if rng.random() < 0.5 else rng.randrange(-20, 20)
    mark = rng.choice(["e", "E"]) + rng.choice(["", "+", "0", "+0"] if power >= 0 else [""])
    return rng.choice(["", "-"]) + digits + mark + str(power)


def generated():
    points = rng.choice([1, 2, 2, 3, 3, 5])
    ids = rng.sample(IDS, rng.randrange(1, 4))
    columns, types, names, colors = [], [], [], []
    for place, name in enumerate(ids):
        kind = "x" if place == 0 and rng.random() < 0.9 else rng.choice(TYPES if rng.random() < 0.1 else TYPES[1:5])
        size = points if rng.random() < 0.95 else rng.randrange(0, 6)
        columns.append("[" + ",".join([f"\"{name}\"", *(number() for _ in range(size))]) + "]")
        types.append(f"\"{name}\":\"{kind}\"")
        if rng.random() < 0.96:
            names.append(f"\"{rng.choice([name, name, name, rng.choice(IDS)])}\":\"{rng.choice(['Views', 'Ünïcode', chr(92) + 'n', ''])}\"")
        if rng.random() < 0.96:
            colors.append(f"\"{name}\":\"{rng.choice(COLORS[:4] + COLORS if rng.random() < 0.3 else COLORS[:2])}\"")
    text = chart(columns="[" + ",".join(columns) + "]", types="{" + ",".join(types) + "}", names="{" + ",".join(names) + "}", colors="{" + ",".join(colors) + "}")
    if rng.random() < 0.1:
        place = rng.randrange(len(text))
        text = text[:place] + rng.choice(["", ",", "]", "}", "\"", "\\", "0", "-", "e", "[", ":", " ", "\u0000", "\u00e9"]) + text[place + rng.randrange(2):]
    return text


def framed(texts):
    return b"".join(struct.pack("<I", len(data)) + data for data in (text.encode("utf-8") for text in texts))


def answers(program, texts, name):
    (out / f"{name}.in").write_bytes(framed(texts))
    subprocess.run([program, out / f"{name}.in", out / f"{name}.out"], check=True)
    return (out / f"{name}.out").read_bytes()


def pieces(answer):
    at = 0
    def take(count):
        nonlocal at
        piece = answer[at:at + count]
        at += count
        return piece
    def size():
        return struct.unpack("<I", take(4))[0]
    def numbers():
        count = size()
        return [take(8) for _ in range(count)]
    if take(1) != b"\x01":
        return None, []
    values, names = numbers(), []
    for _ in range(size()):
        names.append((take(size()), take(size())))
        more = numbers()
        names.append(len(more))
        values += more
    return names, values


LITERAL = re.compile(r'-?(?:0[xX][0-9a-fA-F.]+(?:[pP][-+]?\d+)?|(?:\d+\.?\d*|\.\d+)(?:[eE][-+]?\d+)?)')


def is_only_rounding(text, swift, rust):
    """Linux's Foundation is off in the last bits for some forms; the crate then has the correctly rounded value."""
    (names, values), (other_names, other) = pieces(swift), pieces(rust)
    if names is None or names != other_names or len(values) != len(other):
        return False
    right = set()
    for literal in LITERAL.findall(text):
        try:
            value = float.fromhex(literal) if "x" in literal.lower() else float(literal)
        except (ValueError, OverflowError):
            continue
        stamp = value if value < 24 else value / 1000
        right |= {struct.pack("<d", value + 0.0), struct.pack("<d", stamp - 978307200.0 + 978307200.0)}
    for one, two in zip(values, other):
        if one != two:
            a, b = struct.unpack("<q", one)[0], struct.unpack("<q", two)[0]
            if two not in right:
                return False
    return True


def has_keys_written_two_ways(text):
    """Two keys that are the same letters written two ways: a Mac keeps one of them by the order of its hash table."""
    found = False
    def note(pairs):
        nonlocal found
        keys = {key for key, _ in pairs}
        found |= len({unicodedata.normalize("NFD", key) for key in keys}) < len(keys)
        return dict(pairs)
    try:
        json.loads(text.lstrip("\ufeff"), object_pairs_hook=note)
    except (ValueError, RecursionError):
        return bool(re.search(r"\u0301|\\u0301|\\u212[ab]", text))
    return found


def split(data):
    at, found = 0, []
    def take(count):
        nonlocal at
        piece = data[at:at + count]
        at += count
        return piece
    def size():
        return struct.unpack("<I", take(4))[0]
    while at < len(data):
        start = at
        if take(1) == b"\x01":
            take(8 * size())
            for _ in range(size()):
                take(size())
                take(size())
                take(8 * size())
        found.append(data[start:at])
    return found


if args.mac_answers:
    folder = args.mac_answers
    subprocess.run([rust_program, folder / "swift.in", out / "mac.out", "apple"], check=True)
    data = (folder / "swift.in").read_bytes()
    texts, at = [], 0
    while at < len(data):
        size = struct.unpack("<I", data[at:at + 4])[0]
        texts.append(data[at + 4:at + 4 + size].decode("utf-8"))
        at += 4 + size
    swift, rust = split((folder / "swift.out").read_bytes()), split((out / "mac.out").read_bytes())
    assert len(swift) == len(rust) == len(texts), (len(swift), len(rust), len(texts))
    different = [(text, one, two) for text, one, two in zip(texts, swift, rust) if one != two]
    all_count = len(different)
    different = [(text, one, two) for text, one, two in different if not has_keys_written_two_ways(text)]
    print(f"{all_count - len(different)} of the differences have keys written two ways")
    for text, one, two in different[:8]:
        print("DIFF", repr(text[:300]), one[:60].hex(), two[:60].hex())
    print(f"{len(texts)} texts against the Mac's answers, {len(different)} differences")
    raise SystemExit(bool(different))
if args.record:
    recorded = [text for text in fixed[: -len(chart())] if len(text) < 600]
    swift = split(answers(swift_program, recorded, "recorded"))
    others = []
    for system in ("other", "apple"):
        (out / "recorded.in").write_bytes(framed(recorded))
        subprocess.run([rust_program, out / "recorded.in", out / f"{system}.out", system], check=True)
        others.append(split((out / f"{system}.out").read_bytes()))
    lines = [f"{text.encode().hex()} {answer.hex()}" for text, answer, *same in zip(recorded, swift, *others) if same == [answer, answer]]
    (crate / "tests").mkdir(exist_ok=True)
    (crate / "tests/recorded.txt").write_text("\n".join(lines) + "\n")
texts = fixed + [generated() for _ in range(args.count)]
swift, rust = split(answers(swift_program, texts, "swift")), split(answers(rust_program, texts, "rust"))
assert len(swift) == len(rust) == len(texts), (len(swift), len(rust), len(texts))
different = [(text, one, two) for text, one, two in zip(texts, swift, rust) if one != two]
rounding = 0
if sys.platform != "darwin":
    kept = [(text, one, two) for text, one, two in different if not is_only_rounding(text, one, two)]
    rounding, different = len(different) - len(kept), kept
two_ways = 0
if sys.platform == "darwin":
    kept = [(text, one, two) for text, one, two in different if not has_keys_written_two_ways(text)]
    two_ways, different = len(different) - len(kept), kept
for text, one, two in different[:8]:
    print("DIFF", repr(text[:400]), one[:80].hex(), two[:80].hex())
accepted = sum(answer[0] for answer in swift)
print(f"{len(texts)} texts, {accepted} read, {len(texts) - accepted} refused, {rounding} where Linux rounds a last bit otherwise, {two_ways} with keys written two ways that a Mac picks by hash, {len(different)} differences")
raise SystemExit(bool(different))
