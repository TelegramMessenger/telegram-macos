import argparse
import os
import random
import subprocess
import sys
from pathlib import Path

parser = argparse.ArgumentParser(description="Compare the Rust crate with the Swift code on the same lines, including the refusals, and end with an error at the first difference.")
parser.add_argument("out", type=Path, help="directory for build products and the corpus")
parser.add_argument("--reference", type=Path, required=True, help="the Swift driver (main.swift) from the text of the request")
parser.add_argument("--scale", type=float, default=1.0, help="multiplier for the number of damaged files")
parser.add_argument("--seed", type=int, default=1)
parser.add_argument("--record", type=Path, help="write the answers of Swift for a small part of the corpus to this file")
args = parser.parse_args()
out = args.out.resolve()
out.mkdir(parents=True, exist_ok=True)
crate = Path(__file__).resolve().parent
root = crate.parents[1]
sources = root / "packages" / "ImageDecodeXPC" / "Sources"
sys.path.insert(0, str(crate))
import compare_inputs as seeds

swiftc = os.environ.get("SWIFTC", "swiftc")
flags = ["-O", "-module-cache-path", str(out / "modules")]
module = out / "ImageDecodeValidation.swiftmodule"
subprocess.run([swiftc, *flags, "-wmo", "-parse-as-library", "-emit-object", "-emit-module", "-module-name", "ImageDecodeValidation",
                "-emit-module-path", module, *sorted((sources / "ImageDecodeValidation").glob("*.swift")), "-o", out / "validation.o"],
               check=True, cwd=out)
swift_program = out / "swift-reference"
reference = out / "main.swift"
reference.write_bytes(args.reference.read_bytes())
swift_sources = [reference, out / "validation.o"]
swift_sources[:0] = [sources / "ImageDecodeHEIF" / f"HEIF{name}.swift" for name in ("Bitstream", "Boxes", "Color", "Items", "Picture")]
subprocess.run([swiftc, *flags, "-I", out, *swift_sources, "-o", swift_program], check=True, cwd=out)
env = dict(os.environ, CARGO_TARGET_DIR=str(out / "target"), RUSTFLAGS="-C overflow-checks=on")
subprocess.run(["cargo", "build", "--release", "--offline", "--manifest-path", crate / "Cargo.toml", "--example", "compare"], env=env, check=True)
rust_program = out / "target" / "release" / "examples" / "compare"

rng = random.Random(args.seed)
seed_lines = set()
lines = []


def hexed(data):
    return data.hex()


def damage(mode, prefix, data, budget):
    def line(changed):
        lines.append(f"{mode} {prefix}{hexed(changed)}")

    if len(data) > 8192:
        line(data)
        return
    seed_lines.add(len(lines))
    line(data)
    ends = range(len(data)) if len(data) <= budget else sorted(rng.sample(range(len(data)), budget))
    for end in ends:
        line(data[:end])
    places = range(len(data)) if len(data) <= budget else sorted(set(rng.sample(range(len(data)), budget)) | set(range(min(48, len(data)))))
    for place in places:
        for value in (0, 1, 0x7f, 0x80, 255, rng.randrange(256)):
            line(data[:place] + bytes([value]) + data[place + 1:])
    line(data + b"\0")
    for _ in range(int(max(2, budget // 8) * args.scale)):
        changed = bytearray(data)
        for _ in range(rng.choice([2, 3, 5, 9])):
            if changed:
                changed[rng.randrange(len(changed))] = rng.randrange(256)
        if rng.random() < 0.3 and changed:
            del changed[rng.randrange(len(changed)):][: rng.choice([1, 2, 9, 40])]
        if rng.random() < 0.2:
            changed[rng.randrange(len(changed) + 1):0] = bytes(rng.randrange(256) for _ in range(rng.choice([1, 4, 16])))
        line(bytes(changed))


budget = max(20, int(110 * args.scale))
for data in seeds.heif_variants():
    damage("heif", "", data, budget)
for data in seeds.header_seeds(rng):
    damage("hdr", "", data, budget)
for data in seeds.jp2_seeds(rng):
    damage("pdi", "", data, budget)
for data in seeds.pdf_seeds(rng):
    damage("scan", "", data, budget)
for data in seeds.icns_seeds(rng):
    for pixels in (0, 16, 100, 512, 1024, 5000):
        if pixels in (0, 100, 512):
            seed_lines.add(len(lines))
        lines.append(f"icns {pixels} {hexed(data)}")
    damage("icns", "64 ", data, budget // 2)
for round_ in range(int(3000 * args.scale)):
    av1 = rng.random() < 0.4
    configuration = seeds.hevc_configuration(rng)
    width = (configuration[21] & 3) + 1
    data = seeds.av1_data(rng) if av1 else seeds.hevc_data(rng, width)
    for changed in (data, data[: len(data) // 2], data + bytes([0, 0, 1])):
        if round_ < 90:
            seed_lines.add(len(lines))
        lines.append(f"bit {'a' if av1 else 'h'} {hexed(configuration)} {hexed(changed)}")
    index = rng.randrange(len(configuration))
    lines.append(f"bit h {hexed(configuration[:index] + bytes([rng.randrange(256)]) + configuration[index + 1:])} {hexed(data)}")
    lines.append(f"bit h {hexed(configuration[:index])} {hexed(data)}")

for kind, configuration, data in seeds.bit_boundaries():
    if data:
        for changed in (data, data[:-1], data + bytes([0])):
            seed_lines.add(len(lines))
            lines.append(f"bit {kind} {hexed(configuration)} {hexed(changed)}")
    else:
        lines.append(f"bit {kind} {hexed(configuration)} ")
for _ in range(int(120 * args.scale)):
    kind, configuration, data = seeds.bit_valid(rng)
    seed_lines.add(len(lines))
    lines.append(f"bit {kind} {hexed(configuration)} {hexed(data)}")
    for end in range(len(data)):
        lines.append(f"bit {kind} {hexed(configuration)} {hexed(data[:end])}")
    for place in range(len(data)):
        for value in (0, 1, 2, 3, 0x80, 255):
            lines.append(f"bit {kind} {hexed(configuration)} {hexed(data[:place] + bytes([value]) + data[place + 1:])}")
    for place in range(len(configuration)):
        for value in (0, 1, 2, 0x7f, 255):
            lines.append(f"bit {kind} {hexed(configuration[:place] + bytes([value]) + configuration[place + 1:])} {hexed(data)}")
for number_, dictionary in enumerate(seeds.PDF_DICTIONARIES + [b"/Filter /Flate#80", b"/Filter /Flate#81", b"/Filter /Flate#7f", b"/Filter [ ] /Filter /FlateDecode",
                                                              b"/Filter /FlateDecode /Filter [ ]", b"/Filter /Fl /Filter /Fl", b"/Filter [ /Fl /Fl ]", b"/Filter [ /Fl /Fl /Fl ]"]):
    for suffix in (b" /W 1", b" /Type /ObjStm", b" /First 3", b" /XRef", b""):
        damage("scan", "", seeds.pdf_stream(dictionary + suffix, number_=number_ + 1), 24)
for number_, text in enumerate(("/Length 18446744073709551620 /Type /XRef", "/Length 9223372036854775807 /W 1", "/Length 9223372036854775808 /W 1",
                                "/Length -9223372036854775808 /W 1", "/Length -9223372036854775809 /W 1", "/Length 922337203685477580 /W 1",
                                "/Length 0922337203685477580 /W 1", "/Length 00000000000000000000000000000000000000000000000000000003 /W 1",
                                "/DecodeParms [ 511 ] /Filter /FlateDecode /W 1", "/DecodeParms [ 512 ] /Filter /FlateDecode /W 1",
                                "/DecodeParms [ 513 ] /Filter /FlateDecode /W 1", "/DecodeParms [ -1 ] /Filter /FlateDecode /W 1", "/DecodeParms [ 00000512 ] /Filter /FlateDecode /W 1",
                                "/DecodeParms [ 5 0 R ] /Filter /FlateDecode /W 1", "/DecodeParms 512 /Filter /FlateDecode /W 1", "/DecodeParms 513 /Filter /FlateDecode /W 1", "/DecodeParms [ << /Predictor 12 >> ] /Filter /FlateDecode /W 1",
                                "/Filter /" + "#46" * 21 + "ilter", "/Filter /F" + "#" * 62 + "l")):
    seed_lines.add(len(lines))
    lines.append(f"scan {hexed(seeds.pdf_stream(text.encode(), number_=number_ + 1))}")
for prefix in (b"\n", b" ", b"\n\n", b"\r\n", b"\0", b"\t \n", b"x\n", b">>", b"\n>>", b"%\n", b"<<>>", b"<<>>\n", b"1 0 obj\n<<>>\n", b" 1 0 obj <<>> ", b"\n1 0 obj\n<< /W 1 >>\n"):
    for tail in (b"stream\n", b"stream\r\nabc", b"stream", b"stream \n", b" stream\n"):
        seed_lines.add(len(lines))
        lines.append(f"scan {hexed(prefix + tail)}")
source = out / "inputs.txt"
source.write_text("\n".join(lines) + "\n")
swift_out, rust_out = out / "swift.txt", out / "rust.txt"
for program, target in ((swift_program, swift_out), (rust_program, rust_out)):
    with source.open() as stdin, target.open("w") as stdout:
        subprocess.run([program], stdin=stdin, stdout=stdout, check=True)

differences = 0
with source.open() as inputs, swift_out.open() as swift, rust_out.open() as rust:
    for number, (case, expected, actual) in enumerate(zip(inputs, swift, rust)):
        if expected != actual:
            differences += 1
            if differences <= 20:
                print(f"DIFFERENT line {number}: {case[:200].rstrip()}\n  swift: {expected[:300].rstrip()}\n  rust:  {actual[:300].rstrip()}")
counts = {}
for line in lines:
    counts[line.split(" ", 1)[0]] = counts.get(line.split(" ", 1)[0], 0) + 1
swift_lines = sum(1 for _ in swift_out.open())
rust_lines = sum(1 for _ in rust_out.open())
print(" ".join(f"{mode}={count}" for mode, count in sorted(counts.items())))
print(f"inputs {len(lines)} comparisons {len(lines)} differences {differences + abs(swift_lines - rust_lines)}")


def compact(text):
    out, index = [], 0
    while index < len(text):
        run = 0
        while text[index + 2 * run: index + 2 * run + 2] == "00" and index + 2 * run < len(text):
            run += 1
        if run >= 4:
            out.append(f"z{run}.")
            index += 2 * run
        else:
            out.append(text[index: index + 2])
            index += 2
    return "".join(out)


if args.record:
    with source.open() as inputs, swift_out.open() as swift, args.record.open("w") as record:
        kept = seen = 0
        for number, (case, answer) in enumerate(zip(inputs, swift)):
            seen += number in seed_lines
            if number in seed_lines and seen % 5 == 0 or number % 4000 == 0:
                mode, *parts = case.rstrip("\n").split(" ")
                keep = [compact(part) for part in parts]
                record.write(f"{mode} {' '.join(keep)}\t{answer}")
                kept += 1
        print(f"recorded {kept} lines")
sys.exit(1 if differences or swift_lines != rust_lines else 0)
