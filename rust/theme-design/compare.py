import argparse
import os
import random
import struct
import subprocess
import tempfile
from pathlib import Path

parser = argparse.ArgumentParser(description="Give the Swift theme design and the Rust crate the same themes and compare every colour and the text. Requires Git history through abe8be161.")
parser.add_argument("out", type=Path, help="directory for build products")
parser.add_argument("--count", type=int, default=100_000, help="made-up themes")
parser.add_argument("--seed", type=int, default=1)
parser.add_argument("--record", action="store_true", help="write the first themes and Swift's answers to tests/swift.txt")
args = parser.parse_args()
out = args.out.resolve()
out.mkdir(parents=True, exist_ok=True)
crate = Path(__file__).resolve().parent
reference = "abe8be161dc45d21a405f7cf8e652b3e75714224:packages/SettingsUI/Sources/SettingsState/SettingsAgentThemeDesign.swift"
driver = out / "main.swift"
driver.write_text(r"""import Foundation

func text(_ hex: Substring) -> String {
    let digits = Array(hex.utf8)
    var bytes = [UInt8]()
    for at in stride(from: 0, to: digits.count, by: 2) { bytes.append(UInt8(String(decoding: digits[at ..< at + 2], as: UTF8.self), radix: 16)!) }
    return String(decoding: bytes, as: UTF8.self)
}
func number(_ digits: Substring) -> UInt32 { UInt32(digits, radix: 16)! }
func list(_ word: Substring) -> [Substring] { word.split(separator: ",") }

while let line = readLine() {
    let words = line.split(separator: " ", omittingEmptySubsequences: false)
    var asked = [String: UInt32]()
    for item in list(words[3]) {
        let parts = item.split(separator: "=", omittingEmptySubsequences: false)
        asked[text(parts[0])] = number(parts[1])
    }
    let tint: SettingsAgentThemeTint = [.neutral, .soft, .rich][Int(number(words[2]))]
    let spec = SettingsAgentNewTheme(name: "", base: nil, dark: nil, accent: words[0] == "-" ? nil : number(words[0]),
                                     bubbles: list(words[1]).map(number), tint: tint, wallpaper: "", colors: asked)
    let design = SettingsAgentThemeDesign(spec, baseAccent: number(words[4]), dark: words[5] == "1", classic: words[6] == "1", tinted: words[7] == "1")
    let palette: [(name: String, color: [CGFloat])] = list(words[9]).map { item in
        let parts = item.split(separator: "=", omittingEmptySubsequences: false)
        return (text(parts[0]), parts[1].split(separator: ":").compactMap { UInt64($0, radix: 16).map { CGFloat(Double(bitPattern: $0)) } })
    }
    let written = design.text(text(words[8]), colors: palette) { value in
        value.count == 4 ? (value[0], value[1], value[2], value[3]) : nil
    }
    let hex = written.utf8.map { String(format: "%02x", $0) }.joined()
    let bubbles = design.bubbles.map { String($0, radix: 16) }.joined(separator: ",")
    let wallpaper = design.wallpaper.map { String($0, radix: 16) }.joined(separator: ",")
    print(String(design.accent, radix: 16), bubbles, design.usePaletteTint ? 1 : 0, wallpaper, hex)
}
""", encoding="utf-8")
swift_program = out / "swift-reference"
with tempfile.TemporaryDirectory() as folder:
    source = Path(folder) / "SettingsAgentThemeDesign.swift"
    source.write_bytes(subprocess.check_output(["git", "show", reference], cwd=crate))
    subprocess.run([os.environ.get("SWIFTC", "swiftc"), "-O", "-package-name", "compare", "-module-cache-path", out / "modules", source, driver, "-o", swift_program], check=True, cwd=out)
env = dict(os.environ, CARGO_TARGET_DIR=str(out / "target"), RUSTFLAGS="-C overflow-checks=on")
subprocess.run(["cargo", "build", "--release", "--offline", "--manifest-path", crate / "Cargo.toml", "--example", "compare"], env=env, check=True)
rust_program = out / "target/release/examples/compare"
random.seed(args.seed)

NAMES = ["text", "background", "grayText", "accent", "bubbleBackground_outgoing", "A", "a", "Z", "_", "é", "e\u0301", "f", "\u212a", "L", "ё", "я", "\uff21", "\U0001f600", "\ufb01", ""]
ODD = [0.0, -0.0, 1.0, 0.5, 0.999, 0.9989999999999999, 1.5, -0.5, float("inf"), float("-inf"), 0.0005, 0.04045, 0.1235, 0.0625, 1e-9, 1e300, -1e300]


def color():
    kind = random.randrange(8)
    if kind == 0:
        level = random.randrange(256)
        return level * 0x010101
    if kind == 1:
        level = random.randrange(8, 248)
        return sum((level + random.randrange(-8, 8)) << shift for shift in (0, 8, 16))
    if kind == 2:
        return random.randrange(1 << 32)
    if kind == 3:
        return random.choice([0, 0xFFFFFF, 0xFF0000, 0x00FF00, 0x0000FF, 0x808080, 0xFFFF00, 0x010101, 0xFEFEFE])
    return random.randrange(1 << 24)


def bits(value):
    return f"{struct.unpack('<Q', struct.pack('<d', value))[0]:x}"


def component():
    kind = random.randrange(6)
    if kind == 0:
        return random.choice(ODD)
    if kind == 1:
        return random.uniform(-0.1, 1.1)
    return random.randrange(256) / 255


def entry():
    name = random.choice(NAMES[:5]).encode().hex()
    if random.random() < 0.05:
        return f"{name}="
    level = component()
    rgb = [level, level, level] if random.random() < 0.6 else [component(), component(), component()]
    alpha = 1.0 if random.random() < 0.6 else component()
    return f"{name}=" + ":".join(bits(value) for value in rgb + [alpha])


def theme():
    asked = {}
    for name in random.sample(NAMES, random.choice([0, 0, 1, 3, 8])):
        asked[name.encode().hex()] = color()
    # Swift's dictionary takes canonically equal names as one
    for one, other in [("e\u0301", "é"), ("\u212a", "K")]:
        if one.encode().hex() in asked:
            asked.pop(other.encode().hex(), None)
    words = [
        "-" if random.random() < 0.2 else f"{color():x}",
        ",".join(f"{color():x}" for _ in range(random.choice([0, 0, 1, 2, 4]))),
        str(random.randrange(3)),
        ",".join(f"{name}={value:x}" for name, value in asked.items() if name),
        f"{color():x}",
        str(random.randrange(2)),
        str(random.randrange(2)),
        str(random.randrange(2)),
        random.choice(["", "name = Sky\n", "x\n"]).encode().hex(),
        ",".join(entry() for _ in range(random.choice([0, 1, 4, 16]))),
    ]
    return " ".join(words)


themes = [theme() for _ in range(args.count)]
data = ("\n".join(themes) + "\n").encode()
swift = subprocess.run([swift_program], input=data, stdout=subprocess.PIPE, check=True).stdout.decode().split("\n")
rust = subprocess.run([rust_program], input=data, stdout=subprocess.PIPE, check=True).stdout.decode().split("\n")
if not len(swift) == len(rust) == len(themes) + 1 or swift[-1] or rust[-1]:
    raise SystemExit(f"answers: {len(themes)} inputs, Swift {len(swift) - 1}, Rust {len(rust) - 1} or incomplete last line")
different = [index for index in range(len(themes)) if swift[index] != rust[index]]
for index in different[:20]:
    print(themes[index], "\n  swift", swift[index], "\n  rust ", rust[index])
print(f"{len(themes)} themes, {len(different)} differences")
if args.record and not different:
    (crate / "tests/swift.txt").write_text("".join(f"{themes[index]}|{swift[index]}\n" for index in range(60)), encoding="utf-8")
raise SystemExit(bool(different))
