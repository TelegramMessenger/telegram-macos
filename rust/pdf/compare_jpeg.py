import argparse
import base64
import hashlib
import re
import struct
import subprocess
import sys
import tempfile
from itertools import islice
from pathlib import Path
from random import Random
from statistics import median

sys.dont_write_bytecode = True
from compare import EXE, HERE, ROOT, swift_packages

RECORD = HERE / "tests" / "jpeg-swift.txt"


def word(value):
    return struct.pack(">H", value)


def segment(marker, body):
    return bytes((255, marker)) + word(len(body) + 2) + body


def start(width, height, factors, mode=0xc0, ids=None):
    ids = ids or bytes(range(1, len(factors) + 1))
    components = b"".join(bytes((i, factor, 0)) for i, factor in zip(ids, factors))
    frame = b"\x08" + word(height) + word(width) + bytes([len(ids)]) + components
    quantize = segment(0xdb, b"\0" + bytes(range(17, 81)))
    dc = b"\x00\x01" + bytes(15) + b"\x00"
    ac = b"\x10\x01\x01" + bytes(14) + b"\x03\x00"
    return b"\xff\xd8" + quantize + segment(mode, frame) + segment(0xc4, dc + ac)


def scan(ids, first=0, last=63, shifts=0):
    return segment(0xda, bytes([len(ids)]) + b"".join(bytes([i, 0]) for i in ids) + bytes([first, last, shifts]))


def entropy(blocks):
    pattern = "".join("00" + f"{x:03b}" + "0" + f"{7 - x:03b}" + "10" for x in range(8))
    body = int(pattern, 2).to_bytes(11, "big") * ((blocks + 7) // 8)
    return body[:(blocks * 11 + 7) // 8].replace(b"\xff", b"\xff\x00")


def photo(width, height):
    blocks = ((width + 15) // 16) * ((height + 15) // 16) * 6
    return start(width, height, [34, 17, 17]) + scan([1, 2, 3]) + entropy(blocks) + b"\xff\xd9"


def samples(root):
    tests = root / "packages/DocumentXPC/Tests/DocumentPDFTests/PDFDocumentTests.swift"
    source = tests.read_text(encoding="utf-8")
    fixture = re.search(r'base64Encoded:\s*"(/9j/[^"]+)"', source)
    if not fixture:
        raise ValueError(f"No JPEG fixture in {tests}")
    yield "swift-photo", base64.b64decode(fixture[1], validate=True)
    yield "small", photo(17, 11)
    yield "odd", photo(37, 27)
    for name, factors in [
        ("gray", [17]), ("wide", [65, 33, 17]), ("tall", [20, 18, 17]),
        ("odd-factors", [67, 49, 18]), ("cmyk", [17] * 4),
    ]:
        ids = list(range(1, len(factors) + 1))
        yield name, start(19, 13, factors) + scan(ids) + entropy(60) + b"\xff\xd9"
    adobe = segment(0xee, b"Adobe" + bytes(6) + b"\x02")
    yield "adobe-cmyk", start(7, 8, [17] * 4) + adobe + scan([1, 2, 3, 4]) + entropy(4)
    yield "rgb-id", start(7, 8, [17] * 3, 0xc1, b"RGB") + scan(b"RGB") + entropy(3)
    yield "adobe-rgb", start(7, 8, [17] * 3, 0xc1, b"RGB") + adobe + scan(b"RGB") + entropy(3)
    yield "adobe-raw", start(7, 8, [17] * 3) + segment(0xee, b"Adobe" + bytes(7)) + scan([1, 2, 3]) + entropy(3)
    yield "wide-quantizers", start(9, 11, [17]) + segment(0xdb, b"\x10" + bytes(range(128))) + scan([1]) + entropy(4)
    late = segment(0xdb, b"\0" + bytes(range(64)))
    yield "late-quantizers", start(17, 19, [17]) + scan([1]) + entropy(9) + late
    restart = segment(0xdd, word(1))
    yield "restarts", start(17, 8, [17]) + restart + scan([1]) + entropy(1) + b"\xff\xd3" + entropy(1) + b"\xff\xd5" + entropy(1)
    yield "no-restart", start(24, 7, [17]) + restart + scan([1]) + entropy(2) + b"\xff\xd9"
    yield "separate", start(19, 13, [34, 17, 17]) + b"".join(scan([i]) + entropy(8) for i in range(1, 4))
    progressive = start(19, 13, [17], 0xc2) + scan([1], 0, 0, 1) + b"\x00"
    progressive += scan([1], 1, 63, 1) + entropy(6) + scan([1], 1, 63, 16) + entropy(6)
    yield "progressive", progressive + scan([1], 0, 0, 16) + b"\x45"
    long_codes = segment(0xc4, b"\x00" + bytes(15) + b"\x01\x06\x10" + bytes(15) + b"\x01\x00")
    yield "long-code", start(8, 8, [17]) + long_codes + scan([1]) + b"\x00\x00\x80\x00\x00"
    yield "stuffing", start(8, 8, [17]) + scan([1]) + b"\xff\x00\xfe\xff\x00"
    yield "zero-scale", start(7, 3, [17]) + segment(0xdb, bytes(65)) + scan([1]) + entropy(1)
    for size in [0, 1, 7, 8, 9, 16, 17, 127, 65535]:
        yield f"edge-{size}", start(size, size, [17]) + scan([1])


def excessive():
    first = bytes.fromhex("ffd8ffdb004300") + bytes([1]) * 64
    frame = bytes.fromhex("ffc2000b080800080001011100ffc400140001") + bytes(16)
    return first + frame + scan([1], 0, 0) * 2000 + b"\xff\xd9"


def cases(root, count):
    seed = Random(4529)
    pool = list(samples(root))
    normal = 1 << 31
    for name, data in pool:
        yield "valid-" + name, data, None, normal, 0
        for mode in (-1, 0, 1):
            yield "transform", data, mode, normal, 0
        for stop in (0, 1, 2):
            yield "limits", data, None, 32768 + 512, stop
        for end in range(len(data)):
            yield "cuts", data[:end], None, normal, 0
        for i in range(len(data)):
            b = bytearray(data)
            b[i] ^= 255
            yield "changed", b, None, 1 << 17, 0
    yield "excessive-scans", excessive(), None, normal, 3
    for _ in range(count):
        _, data = seed.choice(pool)
        b = bytearray(data)
        for _ in range(seed.randrange(1, 6)):
            b[seed.randrange(len(b))] ^= seed.randrange(1, 256)
        if seed.randrange(6) == 0:
            b = b[:seed.randrange(len(b))]
        yield "seed-4529", b, seed.choice([None, 0, 1]), 1 << 17, 0


def build(folder, swift, debug):
    target = folder / "target"
    flags = [] if debug else ["--release"]
    subprocess.run([
        "cargo", "build", "--locked", "--example", "jpeg", "--manifest-path", HERE / "Cargo.toml",
        "--target-dir", target, *flags,
    ], check=True)
    rust = target / ("debug" if debug else "release") / "examples" / ("jpeg" + EXE)
    if not swift:
        return rust, None
    source = swift.read_text(encoding="utf-8")
    if swift.suffix == ".md":
        source = source.split("### JPEG reference", 1)[1].split("~~~swift\n", 1)[1].split("~~~", 1)[0]
    main = folder / "main.swift"
    main.write_text(source, encoding="utf-8")
    ref = folder / ("swift-jpeg" + EXE)
    pdf = swift_packages(folder) / "DocumentXPC/Sources/DocumentPDF"
    subprocess.run([
        "swiftc", "-O", "-wmo", "-j", "4", pdf / "PDFBudget.swift", pdf / "PDFJPEG.swift", main, "-o", ref,
    ], check=True)
    return rust, ref


def run(exe, batch, swift=False):
    source = bytearray()
    for _, data, transform, work, stop in batch:
        source.extend(f"{transform} {work} {stop} ".encode())
        source.extend(base64.b64encode(data) if swift else data.hex().encode())
        source.append(10)
    data = subprocess.run([exe], input=source, stdout=subprocess.PIPE, check=True).stdout.replace(b"\r\n", b"\n")
    if not data.endswith(b"\n") or b"\r" in data:
        raise ValueError(f"{exe.name} returned an incomplete JPEG reply")
    output = data.splitlines()
    if len(output) != len(batch):
        raise ValueError(f"{exe.name} returned {len(output)} replies for {len(batch)} inputs")
    if swift:
        for i, row in enumerate(output):
            if not row.endswith(b" -"):
                header, samples = row.rsplit(b" ", 1)
                output[i] = header + b" " + base64.b64decode(samples, validate=True).hex().encode()
    return output


def compare(rust, ref, record):
    inputs = iter(cases(ROOT, 100_000))
    expected = [] if record else RECORD.read_text(encoding="utf-8").splitlines()
    checkpoint = []
    total = decoded = 0
    while batch := list(islice(inputs, 1024)):
        actual = run(rust, batch)
        answers = run(ref, batch, swift=True) if ref else actual
        digest = hashlib.sha256()
        for (name, blob, mode, work, stop), answer, got in zip(batch, answers, actual):
            if answer != got:
                raise ValueError(f"case {total} {name} transform={mode} work={work} stop={stop} data={blob.hex()}")
            digest.update(answer + b"\n")
            if name in ("valid-long-code", "valid-edge-1", "valid-stuffing", "excessive-scans"):
                checkpoint.append(f"{total} {name} {answer.decode('ascii')}")
            total += 1
            decoded += not got.endswith(b" -")
        checkpoint.append(f"{total} {digest.hexdigest()}")
        if not record and checkpoint != expected[:len(checkpoint)]:
            raise ValueError(f"JPEG output changed in cases {total - len(batch)}..{total - 1}")
    if record:
        RECORD.write_text("\n".join(checkpoint) + "\n", encoding="utf-8")
    elif checkpoint != expected:
        raise ValueError("JPEG reference has extra records")
    print(f"JPEG matched {total} cases including {decoded} decoded images")


def measure(rust, swift, folder):
    path = folder / "input.jpg"
    for w, h in [(640, 480), (1920, 1080), (4096, 3072)]:
        path.write_bytes(photo(w, h))
        results = {swift: [], rust: []}
        expected = None
        for _ in range(9):
            for exe, runs in results.items():
                reply = subprocess.run(["/usr/bin/time", "-f", "%M", exe, path], capture_output=True, check=True)
                ns, *actual = map(int, reply.stdout.split())
                if expected is not None and expected != actual:
                    raise ValueError("work, sample count or checksum changed")
                expected = actual
                runs.append((ns / 1e6, int(reply.stderr) / 1024))
        for exe, runs in results.items():
            ms, mib = map(median, zip(*runs))
            print(f"{w}x{h} {exe.name} {ms:.3f} ms {mib:.3f} MiB", flush=True)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--swift", type=Path, help="main.swift or the Markdown request containing the JPEG reference")
    parser.add_argument("--record", action="store_true")
    parser.add_argument("--bench", action="store_true", help="measure both builds on Linux")
    parser.add_argument("--debug", action="store_true")
    args = parser.parse_args()
    if (args.record or args.bench) and not args.swift:
        parser.error("--record and --bench require --swift")
    if args.bench and (args.debug or args.record):
        parser.error("--bench requires Release binaries and a separate run from --record")
    with tempfile.TemporaryDirectory() as tmp:
        folder = Path(tmp)
        rust, ref = build(folder, args.swift, args.debug)
        if args.bench:
            measure(rust, ref, folder)
        else:
            compare(rust, ref, args.record)


if __name__ == "__main__":
    main()
