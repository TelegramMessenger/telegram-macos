import argparse
import os
import random
import struct
import subprocess
import tempfile
from pathlib import Path

parser = argparse.ArgumentParser(description="Give the Swift estimator and the Rust crate the same passcodes and compare level and bits. Requires Git history through abe8be161.")
parser.add_argument("out", type=Path, help="directory for build products")
parser.add_argument("--count", type=int, default=200_000, help="generated texts besides the fixed ones and every single letter")
parser.add_argument("--seed", type=int, default=1)
parser.add_argument("--record", action="store_true", help="write the fixed texts and Swift's answers to tests/swift.txt")
args = parser.parse_args()
out = args.out.resolve()
out.mkdir(parents=True, exist_ok=True)
crate = Path(__file__).resolve().parent
reference = "abe8be161dc45d21a405f7cf8e652b3e75714224:packages/FeatureScreensUI/Sources/FeatureScreensUI/Portable/PasscodeStrengthEstimate.swift"
driver = out / "main.swift"
driver.write_text(r"""import Foundation

let input = [UInt8](FileHandle.standardInput.readDataToEndOfFile())
var output = [UInt8](), cursor = 0
while cursor < input.count {
    let count = input[cursor ..< cursor + 4].reversed().reduce(0) { $0 << 8 | Int($1) }
    let text = String(decoding: input[cursor + 4 ..< cursor + 4 + count], as: UTF8.self)
    cursor += 4 + count
    output.append(UInt8(PasscodeStrengthEstimator.level(text)))
    withUnsafeBytes(of: PasscodeStrengthEstimator.bits(text).bitPattern.littleEndian) { output.append(contentsOf: $0) }
}
FileHandle.standardOutput.write(Data(output))
""", encoding="utf-8")
swift_program = out / "swift-reference"
with tempfile.TemporaryDirectory() as folder:
    source = Path(folder) / "PasscodeStrengthEstimate.swift"
    source.write_bytes(subprocess.check_output(["git", "show", reference], cwd=crate))
    subprocess.run([os.environ.get("SWIFTC", "swiftc"), "-O", "-module-cache-path", out / "modules", source, driver, "-o", swift_program], check=True, cwd=out)
env = dict(os.environ, CARGO_TARGET_DIR=str(out / "target"), RUSTFLAGS="-C overflow-checks=on")
subprocess.run(["cargo", "build", "--release", "--offline", "--manifest-path", crate / "Cargo.toml", "--example", "compare"], env=env, check=True)
rust_program = out / "target/release/examples/compare"

FIXED = ["", "1", "1234", "123456", "654321", "0000", "aaaaaaaa", "qwerty123", "P@ssw0rd2024!", "Passw0rd", "pa$$word", "l3tme1n", "correct horse battery staple",
         "xK9#mQ2$vL7!pR4&", "пароль1990привет", "Пароль", "йцукен", "абвгдеё", "еёжз", "e\u0308\u0436\u0437", "и\u0306клм", "1999", "2100", "1899", "19990000",
         "abcABCabc", "AbCdEf", "zyx", "monkeymonkey", "ééé", "e\u0301e\u0301é", "\u212aLM", "\u212a9#", "\r\n\r\n\r\n", "\r\r\r", "İstanbul", "ǅǆǄ", "ﬁﬁﬁ", "ßßß", "ẞss",
         "ΣΑΣ", "一二三四", "١٢٣٤", "½½½", "ⅣⅤⅥ", "ⓐⒶａＡ", "👨‍👩‍👧👨‍👩‍👧👨‍👩‍👧", "🇷🇺🇷🇺🇷🇺", "a\u0308b\u0308c\u0308", "1\u20e3 2\u20e3", "각가나", "\u1100\u1161\u11a8" * 3, "q̃werty"]
PARTS = ["password", "Pass", "qwerty", "1qaz", "2wsx", "love", "пароль", "котик", "abc", "cba", "xyz", "123", "987", "789", "0p", "йцу", "эюя", "ёжз", "2024", "1987", "@", "4", "8", "3",
         "1", "!", "|", "0", "$", "5", "7", "+", "a", "A", "z", "Z", " ", "-", "_", ".", "é", "e", "\u0301", "\u0308", "\u0306", "е", "и", "ё", "й", "Ё", "\u212a", "k", "K", "İ",
         "ı", "ß", "ǅ", "Σ", "σ", "ς", "ﬁ", "\r", "\n", "\u200d", "👩", "💻", "\ufe0f", "\u20e3", "🇷", "🇺", "中", "ก", "ำ", "क", "\u094d", "\u1100", "\u1161", "\u11a8", "\u037e", "\u1fef"]
random.seed(args.seed)


def generated():
    if random.random() < 0.5:
        return "".join(random.choice(PARTS) for _ in range(random.randrange(1, 9)))
    if random.random() < 0.5:
        piece = "".join(random.choice(PARTS) for _ in range(random.randrange(1, 5)))
        return piece + random.choice(PARTS) + piece[: random.randrange(1, len(piece) + 1)]
    return "".join(chr(random.choice([random.randrange(32, 127), random.randrange(32, 0x600), random.randrange(0, 0x3000)])) for _ in range(random.randrange(1, 14)))


letters = (chr(value) for value in range(0x110000) if not 0xD800 <= value < 0xE000)
texts = FIXED + list(letters) + [generated() for _ in range(args.count)]
data = b"".join(struct.pack("<I", len(encoded)) + encoded for encoded in (text.encode() for text in texts))
swift = subprocess.run([swift_program], input=data, stdout=subprocess.PIPE, check=True).stdout
rust = subprocess.run([rust_program], input=data, stdout=subprocess.PIPE, check=True).stdout
if not len(swift) == len(rust) == 9 * len(texts):
    raise SystemExit(f"answers: {len(texts)} texts, Swift {len(swift)} bytes, Rust {len(rust)} bytes")
different = [index for index in range(len(texts)) if swift[9 * index : 9 * index + 9] != rust[9 * index : 9 * index + 9]]
for index in different[:40]:
    print(ascii(texts[index]), [swift[9 * index], *struct.unpack("<d", swift[9 * index + 1 : 9 * index + 9])], [rust[9 * index], *struct.unpack("<d", rust[9 * index + 1 : 9 * index + 9])])
print(f"{len(texts)} texts, {len(different)} differences")
if os.environ.get("DUMP"):
    Path(os.environ["DUMP"]).write_text("".join(f"{texts[i].encode().hex()} {swift[9*i+1:9*i+9].hex()} {rust[9*i+1:9*i+9].hex()}\n" for i in different))
if args.record and not different:
    lines = []
    for index, text in enumerate(FIXED):
        bits = struct.unpack("<Q", swift[9 * index + 1 : 9 * index + 9])[0]
        lines.append(f"{text.encode().hex() or '-'} {swift[9 * index]} {bits:016x}\n")
    (crate / "tests/swift.txt").write_text("".join(lines))
raise SystemExit(bool(different))
