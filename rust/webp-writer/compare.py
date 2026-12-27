from pathlib import Path
from statistics import median
from tempfile import TemporaryDirectory
import argparse
import os
import subprocess
import sys

HERE = Path(__file__).resolve().parent
SOURCES = HERE.parents[1] / "packages" / "PlatformServices" / "Sources" / "PlatformServices"
FILES = ("PlatformWebP", "PlatformDeflate", "VP8BitWriter", "VP8Block", "VP8Coefficients",
         "VP8Encoder", "VP8Prediction", "WebPAlphaCoder", "WebPPlanes", "WebPTables")
EXE = ".exe" if os.name == "nt" else ""
SWIFT = """import Foundation

public enum PlatformColorSpace { case sRGB, displayP3 }
public struct PlatformPixels {
    let premultipliedRGBA: Data
    let colorSpace: PlatformColorSpace
}
public struct PlatformImage {
    let width, height: Int
    func pixels(width: Int, height: Int, colorSpace: PlatformColorSpace) -> PlatformPixels? { nil }
}

let time = CommandLine.arguments[1] == "time"
let input = try FileHandle(forReadingFrom: URL(fileURLWithPath: "pixels"))
let output = FileHandle.standardOutput
for line in try String(contentsOfFile: "cases", encoding: .utf8).split(whereSeparator: \\.isNewline) {
    let fields = line.split(separator: " ")
    let w = Int(fields[0])!, h = Int(fields[1])!, q = Double(fields[2])!
    let data = input.readData(ofLength: Int(fields[4])!)
    let pixels = PlatformPixels(premultipliedRGBA: data, colorSpace: fields[3] == "0" ? .sRGB : .displayP3)
    let start = DispatchTime.now().uptimeNanoseconds
    let result = PlatformWebP.encode(width: w, height: h, pixels: pixels, quality: q) ?? Data()
    let ns = DispatchTime.now().uptimeNanoseconds - start
    if time {
        print(ns, result.count)
    } else {
        output.write(Data((0 ..< 4).map { UInt8(truncatingIfNeeded: result.count >> ($0 * 8)) }))
        output.write(result)
    }
}
"""


def run(*args, cwd, stdout=None):
    subprocess.run(args, cwd=cwd, stdout=stdout, check=True)


def build(directory):
    (directory / "main.swift").write_text(SWIFT, encoding="utf-8")
    swift = directory / ("reference" + EXE)
    run("swiftc", "-O", "-wmo", *(SOURCES / (name + ".swift") for name in FILES),
        "main.swift", "-o", swift, cwd=directory)
    target = directory / "target"
    run("cargo", "build", "--release", "--locked", "--target-dir", target,
        "-p", "telegram-webp-writer", "--example", "compare", cwd=HERE)
    return swift, target / "release" / "examples" / ("compare" + EXE)


def record(file):
    size = int.from_bytes(file.read(4), "little")
    data = file.read(size)
    if len(data) != size:
        raise SystemExit("a program stopped early")
    return data


def compare(swift, rust, directory):
    run(rust, "corpus", cwd=directory)
    with (directory / "swift.bin").open("wb") as output:
        run(swift, "write", cwd=directory, stdout=output)
    lines = (directory / "cases").read_text(encoding="utf-8").splitlines()
    written = 0
    with (directory / "swift.bin").open("rb") as expected, (directory / "rust.bin").open("rb") as actual:
        for index, line in enumerate(lines):
            a, b = record(expected), record(actual)
            if a != b:
                place = next((i for i, pair in enumerate(zip(a, b)) if pair[0] != pair[1]), min(len(a), len(b)))
                raise SystemExit(f"picture {index} ({line}): byte {place}, {len(a)} and {len(b)} bytes")
            written += bool(b)
    print(f"{written} files with the same bytes, refused by both {len(lines) - written}")


def once(program, directory):
    process = subprocess.Popen([program, "time"], cwd=directory, stdout=subprocess.PIPE, text=True)
    ns, size = map(int, process.stdout.read().split())
    if not hasattr(os, "wait4"):
        process.wait()
        return ns / 1e6, size, 0
    memory = os.wait4(process.pid, 0)[2].ru_maxrss
    process.returncode = 0
    return ns / 1e6, size, memory / (1 << 20 if sys.platform == "darwin" else 1 << 10)


def measure(swift, rust, directory):
    print("| Picture | Swift ms | Rust ms | Times faster | Swift MB | Rust MB | File |")
    print("|---|---:|---:|---:|---:|---:|---:|")
    for side in (512, 1024, 2048):
        for alpha in (0, 1):
            run(rust, "picture", str(side), str(alpha), cwd=directory)
            results = {swift: [], rust: []}
            for turn in range(9):
                for program in (swift, rust) if turn % 2 else (rust, swift):
                    results[program].append(once(program, directory))
            (a, size, before), (b, other, after) = (map(median, zip(*results[p])) for p in (swift, rust))
            if size != other:
                raise SystemExit("different files")
            name = f"{side} x {side}" + (", alpha" if alpha else "")
            print(f"| {name} | {a:,.1f} | {b:,.1f} | {a / b:.2f} | {before:.1f} | {after:.1f} | {size:,.0f} |", flush=True)


def main():
    parser = argparse.ArgumentParser(description="The Swift writer of this repository and the crate write the same pictures")
    parser.add_argument("--time", action="store_true", help="time and memory of six larger pictures, nine runs in turns")
    args = parser.parse_args()
    with TemporaryDirectory() as scratch:
        directory = Path(scratch).resolve()
        (measure if args.time else compare)(*build(directory), directory)


if __name__ == "__main__":
    main()
