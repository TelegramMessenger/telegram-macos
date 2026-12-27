from pathlib import Path
from tempfile import TemporaryDirectory
import argparse
import os
import subprocess

HERE = Path(__file__).resolve().parent
SOURCES = HERE.parents[1] / "packages" / "PlatformServices" / "Sources" / "PlatformServices"
FILES = ("JPEGEncodingTables", "PortableImageProfile", "PhotoJPEGPlane", "PhotoJPEGScan",
         "PlatformPhotoJPEG", "PlatformJPEG")
EXE = ".exe" if os.name == "nt" else ""


def run(*args, cwd, stdout=None):
    subprocess.run(args, cwd=cwd, stdout=stdout, check=True)


def record(file):
    header = file.read(4)
    if len(header) != 4:
        raise ValueError("missing file length")
    size = int.from_bytes(header, "little")
    data = file.read(size)
    if len(data) != size:
        raise ValueError("short file")
    return data


def compare(directory, reference):
    (directory / "main.swift").write_text(reference.read_text(encoding="utf-8"), encoding="utf-8")
    swift = directory / ("reference" + EXE)
    run("swiftc", "-O", "-wmo", *(SOURCES / (name + ".swift") for name in FILES),
        "main.swift", "-o", swift, cwd=directory)
    with (directory / "swift.bin").open("wb") as output:
        run(swift, "cases", "pixels", cwd=directory, stdout=output)
    lines = (directory / "cases").read_text(encoding="utf-8").splitlines()
    written = 0
    with (directory / "swift.bin").open("rb") as swift, (directory / "rust.bin").open("rb") as rust:
        for index, line in enumerate(lines):
            expected, actual = record(swift), record(rust)
            if expected != actual:
                offset = next((i for i, (a, b) in enumerate(zip(expected, actual)) if a != b),
                              min(len(expected), len(actual)))
                raise SystemExit(f"case {index} ({line}), byte {offset}, lengths {len(expected)} and {len(actual)}")
            written += bool(actual)
        if swift.read(1) or rust.read(1):
            raise SystemExit("extra output")
    print(f"{written} identical files, {len(lines) - written} identical refusals")


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--swift", type=Path, help="Swift driver from the pull request")
    args = parser.parse_args()
    with TemporaryDirectory() as scratch:
        directory = Path(scratch).resolve()
        target = directory / "target"
        options = ["--release", "--locked", "--target-dir", target, "-p", "telegram-jpeg-writer"]
        if args.swift is None:
            run("cargo", "test", *options, cwd=HERE)
        else:
            run("cargo", "build", *options, "--example", "jpeg_compare", cwd=HERE)
            run(target / "release" / "examples" / ("jpeg_compare" + EXE), "corpus", cwd=directory)
            compare(directory, args.swift.resolve())


if __name__ == "__main__":
    main()
