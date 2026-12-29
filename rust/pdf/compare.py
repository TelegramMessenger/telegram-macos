import argparse
import hashlib
import os
from pathlib import Path
import re
import struct
import subprocess
import sys
import tempfile
from collections import Counter
from zipfile import ZipFile

sys.dont_write_bytecode = True
from corpus import cases, features, samples
from reference import SWIFT

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]
EXE = ".exe" if os.name == "nt" else ""
GOLDEN = HERE / "tests" / "swift.txt"


def swift_packages(work):
    revision = "a12b576316b31f77e4b8670e3c0385fdd161de5f"
    sources = [
        "BoundedInflate/Sources/BoundedInflate", "BoundedInflate/Sources/ContentDigest", "BoundedInflate/Sources/PictureCompression",
        "DocumentXPC/Sources/DocumentPDF", "DocumentXPC/Sources/DocumentIcons/PortableSVG.swift",
        "PlatformServices/Sources/PathRaster", "Svg/Sources/Svg/SvgFont.swift",
        *(f"PlatformServices/Sources/PlatformServices/OpenType{name}.swift" for name in ("Font", "FormulaFont", "Outlines")),
    ]
    archive = work / "swift.zip"
    try:
        subprocess.run(["git", "archive", "--format=zip", "--output", archive, f"{revision}:packages", *sources], cwd=ROOT, check=True)
    except subprocess.CalledProcessError:
        if subprocess.run(["git", "cat-file", "-e", revision], cwd=ROOT, stderr=subprocess.DEVNULL).returncode == 0:
            raise
        raise SystemExit(f"The PDF Swift comparison needs Git history through {revision}. Fetch the full loom history and retry.") from None
    folder = work / "swift"
    with ZipFile(archive) as files:
        files.extractall(folder)
    return folder


def swift_program(work):
    (work / "main.swift").write_text(SWIFT, encoding="utf-8")
    packages = swift_packages(work)
    pdf = packages / "DocumentXPC/Sources/DocumentPDF"
    shared = packages / "BoundedInflate/Sources"
    path = packages / "PlatformServices/Sources/PathRaster"
    files = [pdf / ("PDF" + name + ".swift") for name in ("Budget", "Object", "File", "Filters", "Cipher", "Names")]
    files += [shared / "ContentDigest" / (name + ".swift") for name in ("SHA256Digest", "SHA512Digest", "WipedBytes")]
    files += [shared / "BoundedInflate/BoundedInflate.swift", shared / "PictureCompression/LZWReader.swift",
              path / "TrueTypeOutlines.swift", path / "CFFCharset.swift"]
    source = "\n".join(file.read_text(encoding="utf-8") for file in files)
    source = re.sub(r"^import (ContentDigest|BoundedInflate|PictureCompression|PathRaster)$", "", source, flags=re.M)
    source += "\n" + next(line for line in (path / "PathRaster.swift").read_text(encoding="utf-8").splitlines()
                         if line.startswith("public typealias PathPoint")) + "\n"
    (work / "core.swift").write_text(source, encoding="utf-8")
    reference = work / ("reference" + EXE)
    subprocess.run(["swiftc", "-j", "6", "-O", "-wmo", "core.swift", "main.swift", "-o", reference], cwd=work, check=True)
    return reference


def build(work, debug, example):
    target = work / "target"
    cmd = ["cargo", "build", "--locked", "--manifest-path", HERE / "Cargo.toml", "--target-dir", target,
           "--example", example]
    env = dict(os.environ)
    if not debug:
        cmd.append("--release")
    if example == "attack":
        env.update(CARGO_PROFILE_RELEASE_OVERFLOW_CHECKS="true", CARGO_PROFILE_RELEASE_DEBUG_ASSERTIONS="true")
    subprocess.run(cmd, check=True, env=env)
    return target / ("debug" if debug else "release") / "examples" / (example + EXE)


def attack(work, seconds, threads):
    folder = work / "samples"
    folder.mkdir()
    for i, pdf in enumerate([*features(), *(pdf for _, pdf in samples())]):
        if len(pdf) < 60000:
            (folder / f"{i}.pdf").write_bytes(pdf)
    subprocess.run([build(work, False, "attack"), folder, str(seconds), str(threads)], check=True)


def read_record(stream):
    head = stream.read(4)
    if len(head) != 4:
        raise ValueError("missing reply")
    size, = struct.unpack("<I", head)
    data = stream.read(size)
    if len(data) != size:
        raise ValueError("truncated reply")
    return head + data


def records(labels, output, other=None):
    digest = hashlib.sha256()
    first = 0
    accepted = 0
    for index, (name, mode) in enumerate(labels):
        record = read_record(output)
        if other is not None:
            expected = read_record(other)
            if record != expected:
                offset = next(i for i, (x, y) in enumerate(zip(record, expected)) if x != y)
                raise ValueError(f"{name} case {index}, first difference at byte {offset}")
        if mode not in (1, 2, 3) and record[4:12] != b"\xff" * 8:
            accepted += 1
        if index in (1, 2, 21, 22, 23):
            yield f"full {index} {record.hex()}"
        digest.update(record)
        if index - first == 1023 or name in ("samples", "names", "features", "expanded", "tokens") or (
                index + 1 == len(labels) or labels[index + 1][0] != name):
            yield f"{name} {first} {index} {digest.hexdigest()}"
            first = index + 1
            digest = hashlib.sha256()
    if output.read(1) or (other is not None and other.read(1)):
        raise ValueError("extra reply")
    print(f"{len(labels)} cases, {accepted} opened PDFs")


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--swift", action="store_true")
    parser.add_argument("--debug", action="store_true")
    parser.add_argument("--bench", action="store_true")
    parser.add_argument("--attack", type=int, metavar="SECONDS")
    parser.add_argument("--threads", type=int, default=os.cpu_count())
    args = parser.parse_args()
    with tempfile.TemporaryDirectory() as folder:
        work = Path(folder)
        if args.attack:
            attack(work, args.attack, args.threads)
            return
        rust = build(work, args.debug, "open" if args.bench else "compare")
        swift = swift_program(work) if args.swift else None
        if args.bench:
            from bench import measure
            measure(work, [swift, rust] if swift else [rust])
            return
        inputs = work / "inputs"
        labels = []
        with inputs.open("wb") as dest:
            for name, mode, data in cases():
                labels.append((name, mode))
                dest.write(struct.pack("<BI", mode, len(data)))
                dest.write(data)
        print(dict(Counter(name for name, _ in labels)), flush=True)
        output = work / "rust.bin"
        subprocess.run([rust, inputs, output], check=True)
        if swift:
            expected = work / "swift.bin"
            expected.touch()
            subprocess.run([swift, inputs, expected], check=True)
            with output.open("rb") as actual, expected.open("rb") as reference:
                rows = list(records(labels, actual, reference))
        else:
            with output.open("rb") as actual:
                rows = list(records(labels, actual))
        golden = GOLDEN.read_text(encoding="utf-8").splitlines()
        if rows != golden:
            row = next((i for i, pair in enumerate(zip(rows, golden)) if pair[0] != pair[1]), min(len(rows), len(golden)))
            raise SystemExit(f"Difference at record {row + 1}, got {rows[row:row+1]}, expected {golden[row:row+1]}")
        print("All replies match Swift.")


if __name__ == "__main__":
    main()
