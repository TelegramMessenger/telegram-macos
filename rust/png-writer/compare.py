import argparse
import os
from pathlib import Path
import subprocess
from tempfile import TemporaryDirectory

HERE = Path(__file__).resolve().parent
SOURCES = HERE.parents[1] / "packages" / "PlatformServices" / "Sources" / "PlatformServices"
FILES = ("PlatformCRC32.swift", "PlatformDeflate.swift", "PlatformPNG.swift")
EXE = ".exe" if os.name == "nt" else ""


def record(stream):
    header = stream.read(4)
    if len(header) != 4:
        raise ValueError("missing output length")
    size = int.from_bytes(header, "little")
    data = stream.read(size)
    if len(data) != size:
        raise ValueError("incomplete file")
    return data


def compare(directory, reference):
    driver = directory / "main.swift"
    driver.write_bytes(reference.read_bytes())
    executable = directory / ("reference" + EXE)
    subprocess.run(["swiftc", "-O", "-wmo", *(SOURCES / name for name in FILES),
                    driver, "-o", executable], cwd=directory, check=True)
    with (directory / "swift.bin").open("wb") as output:
        subprocess.run([executable, "cases", "pixels"], cwd=directory, stdout=output, check=True)
    cases = (directory / "cases").read_text(encoding="utf-8").splitlines()
    written = 0
    with (directory / "swift.bin").open("rb") as swift, (directory / "rust.bin").open("rb") as rust:
        for index, case in enumerate(cases):
            expected, actual = record(swift), record(rust)
            if expected != actual:
                offset = next((i for i, (a, b) in enumerate(zip(expected, actual)) if a != b),
                              min(len(expected), len(actual)))
                raise SystemExit(f"case {index} ({case}), byte {offset}, lengths {len(expected)} and {len(actual)}")
            written += bool(actual)
        if swift.read(1) or rust.read(1):
            raise SystemExit("unexpected trailing output")
    print(f"{written} identical files, {len(cases) - written} identical refusals")


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--swift", type=Path, help="Swift driver from the pull request")
    args = parser.parse_args()
    with TemporaryDirectory() as temp:
        directory = Path(temp).resolve()
        target = directory / "target"
        flags = ["--release", "--locked", "--target-dir", target, "-p", "telegram-png-writer"]
        if args.swift is None:
            subprocess.run(["cargo", "test", *flags], cwd=HERE, check=True)
        else:
            subprocess.run(["cargo", "build", *flags, "--example", "png_compare"], cwd=HERE, check=True)
            runner = target / "release" / "examples" / ("png_compare" + EXE)
            subprocess.run([runner, "corpus"], cwd=directory, check=True)
            compare(directory, args.swift.resolve())


if __name__ == "__main__":
    main()
