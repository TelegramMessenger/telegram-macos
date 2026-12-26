import argparse
import subprocess
import sys
import tempfile
from hashlib import sha256
from pathlib import Path
from statistics import median
from struct import pack

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]
EXE = ".exe" if sys.platform == "win32" else ""


def u(*values):
    return b"".join(pack(">I", v & 0xffffffff) for v in values)


def segment(number, kind, body, refs=b""):
    return u(number) + bytes([kind, len(refs) << 5]) + refs + b"\x01" + u(len(body)) + body


def case(body, shared=b"", width=8, height=8, work=1 << 31, stop=0):
    return u(width, height, work, stop, len(shared)) + shared + u(len(body)) + body


def page(w, h, black=0):
    return u(w, h, 0, 0) + bytes([4 * black, 0, 0])


def generic(w, h, x=0, y=0, flags=0, rule=0, adaptive=False):
    places = ["03fffdff02fefefe", "03ff", "02ff", "02ff"][(flags >> 1) & 3]
    if adaptive:
        places = "f9010123ff000480"[:len(places)]
    return u(w, h, x, y) + bytes([rule, flags]) + bytes.fromhex(places) + bytes(range(113))


def cases(count=100_000):
    arithmetic = bytes.fromhex(
        "00000000300001000000130000000800000008000000000000000000000000000001260001000000"
        "2400000008000000080000000000000000000003fffdff02fefefefec7f7a752fcc993ffac"
    )
    words = bytes.fromhex(
        "00000000300001000000130000000800000008000000000000000000000000000001000001000000"
        "1800010000000200000002e9c5f800f88888e88888888f008000000002062001010000002e000000"
        "08000000080000000000000000000011000000000002010000000000000000000000000000000000"
        "000340"
    )
    symbols = bytes.fromhex(
        "00010000000800000008fffffffda7dffffff6bf7fffffdafdffffff6bf7fffffdafdffffff6bf7f"
        "ffffdafdffffff6bf7fffffdafe00200"
    )
    table = bytes.fromhex(
        "0e0000000000000042010100c08050301c10090502c180d0703c20110904c28150b05c30190d06c3"
        "81d0f07c40211108c48251309c5029150ac582d170bc6031190cc68351b0dc70391d0ec783d1f0fc"
        "7e3f1f8fcfc0"
    )
    yield case(arithmetic)
    yield case(words)
    yield case(words[65:], words[:65])
    yield case(b"")
    yield case(arithmetic, stop=1)
    for kind, body in [(0, symbols), (53, table), (48, page(-1, -1))]:
        yield case(segment(0, 48, page(64, 64)) + segment(1, kind, body), width=64, height=64)
    region = u(4000, 4000) + bytes(10) + bytes.fromhex("03fffdff02fefefe") + bytes(9)
    for parts in [[(48, page(4000, 4000))] + [(38, region)] * 2000, [(48, page(8000, 8000))] * 2000]:
        yield case(b"".join(segment(i, kind, body) for i, (kind, body) in enumerate(parts)), width=64, height=64, stop=3)
    for w, h in [(0, 0), (1, 0), (0, 1), (65536, 1), (65537, 1), (1, 65537), (1 << 16, 1 << 16), (1 << 24, 1 << 24)]:
        yield case(b"", width=w, height=h)
    for work in [0, 1, 127, 128, 129, 199, 200, 201, 10000, 16384, 20000, 21000, 25000, 1 << 31]:
        yield case(arithmetic, work=work)
    sources = [arithmetic, words]
    for w, h in [(0, 4), (1, 1), (3, 15), (4, 7), (8, 8), (9, 11), (15, 17), (16, 16), (31, 7), (37, 25)]:
        for flags in range(0, 16, 2):
            for adaptive in [False, True]:
                data = segment(1, 38, generic(w, h, flags=flags, adaptive=adaptive))
                yield case(data, width=w, height=h)
                if w == 15 and flags < 8 and not adaptive:
                    sources.append(data)
    for flag in [0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 14, 15, 127, 128, 255]:
        patterns = segment(1, 16, bytes([flag, 3, 4]) + u(6) + bytes(range(26)))
        grid = u(9, 7, -55, 3) + pack(">HH", 768, 64)
        body = u(23, 19, -3, 2) + bytes([0, flag]) + grid + bytes(range(35))
        halftone = segment(2, 22, body, b"\x01")
        yield case(halftone, patterns, width=23, height=19)
        if flag in (0, 8):
            sources.append(patterns + halftone)
    for rule in range(8):
        for x, y in [(-99, 2), (-8, -3), (-3, -2), (0, 0), (5, 5), (7, -7), (8, 3), (16, 4), (1 << 31, -(1 << 31))]:
            binary = segment(1, 48, page(19, 13, 1)) + segment(2, 38, generic(17, 12, x, y, rule=rule))
            yield case(binary, width=18, height=15)
    for flag in range(4):
        for kind in [36, 38]:
            first = segment(1, kind, generic(17, 13))
            body = u(19, 11, -3, 1) + bytes([0, flag]) + bytes.fromhex("ffff0100") + bytes(range(45))
            refined = segment(2, 42, body, b"\x01")
            yield case(refined, first, width=21, height=18)
            if kind == 36:
                sources.append(first + refined)
    for data in [b"", b"\xff" * 10, bytes.fromhex("26a280080080")]:
        yield case(segment(1, 38, u(8, 8, 0, 0) + b"\x00\x01" + data))
    for kind in [0, 4, 6, 7, 16, 20, 22, 23, 36, 38, 39, 40, 42, 43, 48, 53, 63]:
        for size in [0, 1, 2, 31, 1 << 16, 1 << 18, 1 << 24, 1 << 31, -1]:
            yield case(segment(0, kind, u(size, size) + bytes(43)), work=1 << 20)
    for number in [255, 256, 257, 65536, 65537]:
        yield case(u(number) + b"\x70" + u(0xe0000000) + bytes(5) + u(19) + page(7, 8, 1))
    for mark in [b"\x00\x00", b"\xff\xac"]:
        yield case(u(1) + b"\x26\x00\x01" + u(-1) + generic(12, 11) + mark + u(11))
    for data in sources:
        for n in range(len(data) + 1):
            yield case(data[:n])
    for data in [arithmetic, words]:
        for i, b in enumerate(data):
            yield case(data[:i] + bytes([b ^ 255]) + data[i + 1:], work=1 << 20)
    seed = 4529

    def next_int(n):
        nonlocal seed
        seed = (seed * 6364136223846793005 + 1442695040888963407) & ((1 << 64) - 1)
        return (seed >> 33) % n

    for _ in range(count):
        data = bytearray(sources[next_int(len(sources))])
        for _ in range(1 + next_int(5)):
            index = next_int(len(data))
            data[index] ^= 1 + next_int(255)
        if next_int(5) == 0:
            del data[next_int(len(data)):]
        yield case(bytes(data), width=1 + next_int(29), height=1 + next_int(22), work=1 << 18)


def run(*args):
    return subprocess.run(args, check=True, stdout=subprocess.PIPE).stdout.decode("ascii").splitlines()


def reference(main, scratch):
    source = ROOT / "packages" / "DocumentXPC" / "Sources" / "DocumentPDF"
    reader = source / "PDFJBIG2.swift"
    text = reader.read_text(encoding="utf-8").replace("import PictureCompression", "")
    (scratch / reader.name).write_text(text.replace("= FaxReader(", "= TraceFaxReader("), encoding="utf-8")
    program = scratch / "main.swift"
    driver = main.read_text(encoding="utf-8")
    if main.suffix == ".md":
        driver = driver.split("### JBIG2 reference", 1)[1].split("~~~swift\n", 1)[1].split("~~~", 1)[0]
    program.write_text(driver, encoding="utf-8")
    fax = ROOT / "packages" / "BoundedInflate" / "Sources" / "PictureCompression" / "FaxReader.swift"
    binary = scratch / ("swift-jbig2" + EXE)
    sources = [source / "PDFBudget.swift", fax, scratch / reader.name, program]
    response = scratch / "inputs.rsp"
    response.write_text("\n".join('"' + path.as_posix() + '"' for path in sources), encoding="utf-8")
    subprocess.run(["swiftc", "-j", "6", "-O", "-wmo", "@" + str(response), "-o", binary], check=True)
    return binary


def record(answer):
    lines, traces = [], {}
    for index, row in enumerate(answer):
        value, *calls = row.split("#")
        lines.append(value)
        if calls:
            traces[index] = bytearray()
            for call in calls:
                digest, width, height, polls, used, pixels = call.split()
                data = bytes.fromhex(pixels) if pixels != "_" else b""
                traces[index] += pack(">Q", int(digest)) + u(*map(int, (width, height, polls, used)), len(data)) + data
    return lines, traces


def summary(lines, corpus):
    result = [f"corpus {len(lines)} {sha256(corpus).hexdigest()}"]
    result.extend("full " + row for row in lines[:5])
    for pos in range(0, len(lines), 256):
        digest = sha256("\n".join(lines[pos:pos+256]).encode("ascii")).hexdigest()
        result.append(f"group {pos} {digest}")
    return result


def compare(actual, expected):
    if len(actual) != len(expected):
        raise SystemExit(f"JBIG2 answer count {len(actual)} differs from {len(expected)}")
    for index, (a, b) in enumerate(zip(actual, expected)):
        if a != b:
            raise SystemExit(f"JBIG2 mismatch at row {index}\nactual {a[:100]}\nexpected {b[:100]}")


def benchmark(swift, rust, path):
    for side in (512, 1536, 4096):
        n = side * side // 8
        data = bytes((i * 73 + (i >> 2) * 37 + 3) & 255 for i in range(1024)) * (n // 1024)
        body = u(side, side, 0, 0) + bytes.fromhex("000003fffdff02fefefe") + data
        path.write_bytes(case(segment(1, 38, body), width=side, height=side))
        times, peaks = [[], []], [[], []]
        expected = None
        for _ in range(9):
            for slot, cmd in enumerate(([swift, path, "bench"], [rust, path])):
                timed = sys.platform == "linux" and Path("/usr/bin/time").exists()
                prefix = ["/usr/bin/time", "-f", "%M"] if timed else []
                p = subprocess.run(prefix + cmd, capture_output=True, text=True, check=True)
                ns, *result = map(int, p.stdout.split())
                if result[0] != n or (expected is not None and result != expected):
                    raise SystemExit("JBIG2 benchmark output mismatch")
                expected = result
                times[slot].append(ns / 1e6)
                if timed:
                    peaks[slot].append(int(p.stderr) / 1024)
        for slot, engine in enumerate(("Swift", "Rust")):
            peak = f", {median(peaks[slot]):.3f} MiB" if peaks[slot] else ""
            print(f"{side} {engine} {median(times[slot]):.3f} ms{peak}")


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--swift", type=Path)
    parser.add_argument("--debug", action="store_true")
    parser.add_argument("--bench", action="store_true")
    parser.add_argument("--save", type=Path)
    args = parser.parse_args()
    if (args.bench or args.save) and not args.swift:
        parser.error("--bench and --save need --swift")
    with tempfile.TemporaryDirectory() as work:
        scratch = Path(work)
        target = scratch / "target"
        profile = "debug" if args.debug else "release"
        build = ["cargo", "build", "--locked", "--manifest-path", HERE / "Cargo.toml",
                 "--target-dir", target, "--example", "jbig2", "-p", "telegram-pdf"]
        subprocess.run(build + ([] if args.debug else ["--release"]), check=True)
        rust = target / profile / "examples" / ("jbig2" + EXE)
        inputs = scratch / "cases.bin"
        if args.swift:
            swift = reference(args.swift, scratch)
            if args.bench:
                benchmark(swift, rust, inputs)
                return
        corpus = b"".join(cases())
        inputs.write_bytes(corpus)
        if args.swift:
            answers, traces = record(run(swift, inputs))
            if args.save:
                rows = summary(answers, corpus) + [f"fax {i} {b.hex()}" for i, b in traces.items()]
                args.save.write_text("\n".join(rows) + "\n", encoding="utf-8")
        golden = (args.save or HERE / "tests" / "jbig2.txt").read_text(encoding="utf-8").splitlines()
        expected = [row for row in golden if not row.startswith("fax ")]
        replay = {int(i): bytes.fromhex(data) for key, i, data in
                  (line.split() for line in golden if line.startswith("fax "))}
        if args.swift and traces != replay:
            raise SystemExit("Swift fax inputs or rows changed")
        fax = scratch / "fax.bin"
        with fax.open("wb") as stream:
            for index in range(int(expected[0].split()[1])):
                row = replay.get(index, b"")
                stream.write(u(len(row)) + row)
        output = run(rust, inputs, fax)
        if args.swift:
            compare(output, answers)
        compare(summary(output, corpus), expected)
        print(f"JBIG2 {profile} matched {len(output)} cases, including {len(replay)} with fax data")


if __name__ == "__main__":
    main()
