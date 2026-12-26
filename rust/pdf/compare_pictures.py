import argparse
import base64
import hashlib
import re
from pathlib import Path
from random import Random
from statistics import median
import struct
import subprocess
import sys
import tempfile
import zlib

sys.dont_write_bytecode = True
from compare import EXE, HERE, ROOT, build, read_record
from corpus import samples


def case(mode, dictionary, data, expanded=b"", x=1, y=1):
    head = struct.pack("<BBBIII", mode, x, y, len(dictionary), len(data), len(expanded))
    return head + dictionary + data + expanded


def image(width, height, space=b"/RGB", bits=8, more=b""):
    return b"<</W %d/H %d/CS%s/BPC %d" % (width, height, space, bits) + more + b">>"


def cases():
    rng = Random(4529)
    for name, pdf in samples():
        if name not in ("testImagesUseTheirColorsMasksAndFilters", "testBilevelScansAreDrawn"):
            continue
        streams = rb"\d+ 0 obj\n(<<[^\n]*/Subtype/Image[^\n]+>>)\nstream\n(.*?)\nendstream"
        for header, data in re.findall(streams, pdf, re.S):
            fax = b"\xff\0" * 4 if b"/CCITTFaxDecode" in header else b""
            for step in (1, 2, 3):
                yield case(2 if b"/ImageMask" in header else 1, header, data, fax, step, step)
    for width, height in ((1, 1), (5, 7), (16, 16), (33, 2)):
        for bits in (1, 2, 4, 8, 16):
            for space, components in ((b"/G", 1), (b"/RGB", 3), (b"/CMYK", 4), (b"[/Indexed/RGB 1<ff00000000ff>]", 1)):
                length = ((width * bits * components + 7) // 8) * height
                data = rng.randbytes(length)
                for extra in (b"", b"/Mask[" + b"0 75 " * components + b"]/Interpolate true",
                              b"/D[" + b"1 0 " * components + b"]/Interpolate true"):
                    header = image(width, height, space, bits, extra)
                    for step in (1, 2, 5):
                        yield case(1, header, data, x=step, y=step)
                        yield case(3, header, data, x=step, y=2)
                        if components == 1:
                            yield case(2, header, data, x=step, y=step)
    for width, height in ((0, 1), (-1, 5), (1, 131073), (20000, 20000), (1 << 38, 1 << 38)):
        yield case(1, image(width, height), b"")
    for name in (b"/Unknown", b"/JPXDecode", b"/DCT", b"/JBIG2Decode", b"/Crypt", b"[/Crypt /AHx /RL]",
                 b"[" + b"/Crypt" * 8 + b"]", b"[" + b"/Crypt" * 9 + b"]"):
        for mode in (0, 1):
            yield case(mode, image(3, 3, more=b"/F" + name), b"ff00ffff80>")
    for predictor in (1, 2, 10, 11, 12, 13, 14, 15):
        for colors in (1, 3, 4, 32, 33):
            for bits in (1, 2, 4, 8, 16, 32):
                row = (colors * bits * 7 + 7) // 8
                raw = b"".join(bytes([i]) + rng.randbytes(row) for i in range(6)) + b"\x01\x07"
                params = b"/F/Fl/DP<</Predictor %d/Columns 7/Colors %d/BitsPerComponent %d>>" % (predictor, colors, bits)
                yield case(0, b"<<" + params + b">>", zlib.compress(raw, 0), raw)
    for early in (0, 1):
        data = b"\x80\x10\x48\x50\x10"
        yield case(0, b"<</Filter/LZWDecode/DecodeParms<</EarlyChange %d>>>>" % early, data, b"AB")
    for size in (0, 1, 2, 3, 5, 16, 65, 129):
        raw = rng.randbytes(size)
        for name, encoded in ((b"AHx", raw.hex().encode() + b">"), (b"A85", base64.a85encode(raw) + b"~>"),
                              (b"RL", b"\x81\x01" + raw + b"\x80")):
            for i in range(len(encoded) + 1):
                yield case(0, b"<</F/" + name + b">>", encoded[:i])
    for i in range(100000):
        if i % 4 == 0:
            width, height = rng.randrange(1, 14), rng.randrange(1, 9)
            header = image(width, height, rng.choice([b"/RGB", b"/G", b"/CMYK"]), rng.choice([1, 2, 4, 8, 16]),
                           rng.choice([b"", b"/IM true", b"/Interpolate true", b"/Mask[0 5 1 4 1 8 4 9]"]))
            yield case(rng.choice([1, 2, 3]), header, rng.randbytes(rng.randrange(150)),
                       x=rng.randrange(1, 5), y=rng.randrange(1, 5))
        else:
            name = rng.choice([b"ASCIIHexDecode", b"ASCII85Decode", b"RunLengthDecode"])
            data = rng.randbytes(rng.randrange(1, 100))
            if name == b"ASCIIHexDecode":
                data = data.hex().encode()
            if name == b"ASCII85Decode":
                data = base64.a85encode(data)
            changed = bytearray(data)
            for _ in range(1 + rng.randrange(5)):
                changed[rng.randrange(len(data))] ^= rng.randrange(1, 256)
            yield case(0, b"<</Filter/" + name + b">>", changed)


def swift_program(request, work, name="Picture"):
    body = request.read_text(encoding="utf-8")
    driver = body.split(f"### {name} reference", 1)[1].split("~~~swift\n", 1)[1].split("~~~", 1)[0]
    (work / "main.swift").write_text(driver, encoding="utf-8")
    pdf = ROOT / "packages/DocumentXPC/Sources/DocumentPDF"
    shared = ROOT / "packages/BoundedInflate/Sources"
    modules = ("Budget", "Object", "File", "Filters", "Cipher", "Function", "ColorSpace", "Picture", "JPEG", "JBIG2")
    files = [pdf / ("PDF" + name + ".swift") for name in modules]
    files += [shared / "ContentDigest" / (name + ".swift") for name in ("SHA256Digest", "SHA512Digest", "WipedBytes")]
    files += [shared / "BoundedInflate/BoundedInflate.swift", shared / "PictureCompression/LZWReader.swift",
              shared / "PictureCompression/FaxReader.swift"]
    source = "\n".join(file.read_text(encoding="utf-8") for file in files)
    source = re.sub(r"^import (ContentDigest|BoundedInflate|PictureCompression)$", "", source, flags=re.M)
    (work / "core.swift").write_text(source, encoding="utf-8")
    reference = work / ("reference" + EXE)
    subprocess.run(["swiftc", "-j", "6", "-O", "-wmo", "core.swift", "main.swift", "-o", reference], cwd=work, check=True)
    return reference


def measure(label, commands):
    timer = ["/usr/bin/time", "-f", "%M"] if sys.platform == "linux" else []
    rows = {cmd[0]: [] for cmd in commands}
    checks = set()
    for _ in range(9):
        for cmd in commands:
            run = subprocess.run(timer + cmd, check=True, capture_output=True, text=True)
            *metadata, ns = map(int, run.stdout.split())
            checks.add(tuple(metadata))
            rows[cmd[0]].append((ns / 1e6, int(run.stderr) / 1024 if timer else None))
    if len(checks) != 1:
        raise ValueError("Output or budget changed")
    for program, values in rows.items():
        times, peaks = zip(*values)
        print(label, program.name, median(times), median(peaks) if timer else "")


def benchmark(programs):
    for size in (512, 2048, 3072):
        for compressed in ("0", "1"):
            label = f"{size} " + ("RL" if compressed == "1" else "RGB")
            measure(label, [[program, str(size), compressed] for program in programs])


def benchmark_colors(args, work):
    rust = build(work, False, "colors")
    fixtures = work / "colors"
    subprocess.run([rust, fixtures], check=True)
    swift = swift_program(args.swift, work, "Color") if args.swift else None
    for count in ("5000", "50000", "500000"):
        commands = [[swift, fixtures, count]] if swift else []
        measure(count, commands + [[rust, "--bench", count]])


def summary(output, count):
    digest = hashlib.sha256()
    first = 0
    with output.open("rb") as stream:
        for i in range(count):
            record = read_record(stream)
            if i < 5:
                yield f"full {i} {record.hex()}"
            digest.update(record)
            if i - first == 1023 or i + 1 == count:
                yield f"{first} {i} {digest.hexdigest()}"
                first = i + 1
        if stream.read(1):
            raise ValueError("Extra reply")


def compare_other_images(args, work):
    colors = build(work, args.debug, "colors")
    subprocess.run([colors], check=True)
    if args.swift:
        fixtures = work / "colors"
        subprocess.run([colors, fixtures], check=True)
        ref = swift_program(args.swift, work, "Color")
        actual = subprocess.check_output([ref, fixtures], text=True, encoding="utf-8")
        if actual.splitlines() != (HERE / "tests/colors.txt").read_text(encoding="utf-8").splitlines():
            raise SystemExit("Swift color records changed")
    for name in ("jpeg", "jbig2"):
        command = [sys.executable, HERE / f"compare_{name}.py"]
        if args.swift:
            command.extend(["--swift", args.swift])
        if args.debug:
            command.append("--debug")
        subprocess.run(command, check=True)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--swift", type=Path)
    parser.add_argument("--debug", action="store_true")
    parser.add_argument("--bench", action="store_true")
    parser.add_argument("--bench-colors", action="store_true")
    parser.add_argument("--all", action="store_true", help="also compare color functions, JPEG and JBIG2")
    args = parser.parse_args()
    if (args.bench or args.bench_colors) and (args.debug or args.all or args.bench and args.bench_colors):
        parser.error("run benchmarks separately in Release")
    with tempfile.TemporaryDirectory() as folder:
        work = Path(folder)
        if args.bench_colors:
            benchmark_colors(args, work)
            return
        rust = build(work, args.debug, "pictures")
        swift = swift_program(args.swift, work) if args.swift else None
        if args.bench:
            benchmark([swift, rust] if swift else [rust])
            return
        inputs = work / "inputs"
        with inputs.open("wb") as dest:
            for count, data in enumerate(cases(), 1):
                dest.write(data)
        output = work / "rust.bin"
        subprocess.run([rust, inputs, output, "compare"], check=True)
        if swift:
            expected = work / "swift.bin"
            expected.touch()
            subprocess.run([swift, inputs, expected, "compare"], check=True)
            with output.open("rb") as a, expected.open("rb") as b:
                for i in range(count):
                    if read_record(a) != read_record(b):
                        raise SystemExit(f"Live difference at case {i}")
                if b.read(1):
                    raise SystemExit("Extra Swift reply")
        golden = (HERE / "tests/pictures.txt").read_text(encoding="utf-8").splitlines()
        if list(summary(output, count)) != golden:
            raise SystemExit("Picture records differ from Swift")
        print(f"{count} picture and filter replies match Swift.", flush=True)
        if args.all:
            compare_other_images(args, work)


if __name__ == "__main__":
    main()
