import argparse
import hashlib
import pathlib
import os
import random
import subprocess
import tempfile

ROOT = pathlib.Path(__file__).resolve().parent
PIN = "15f43aa395f83e399e46bc6f9285d0a21b2fca17"

SWIFT = r"""
import Foundation

enum Plan: UInt8 { case ready = 0, create = 1, later = 2 }
func prepare(_ flags: [UInt8], anchor: Int, mode: Int) -> String {
    let windowed = mode & 1 != 0
    let switching = mode & 2 != 0
    let restoresAll = mode & 4 != 0
    let windowStart = windowed ? max(0, anchor - 3) : 0
    let windowEnd = windowed ? windowStart + 15 : 0
    let urgent = windowed || switching
    var plans: [Plan] = []
    plans.reserveCapacity(flags.count)
    var later: [Int] = []
    for (position, flag) in flags.enumerated() {
        if flag & 1 != 0 {
            plans.append(.ready)
            continue
        }
        let wanted = switching || flag & 2 != 0 || (position >= windowStart && position < windowEnd) || flag & 4 != 0
        if wanted {
            plans.append(.create)
        } else {
            plans.append(.later)
            later.append(position)
        }
    }
    var picked: ArraySlice<Int> = []
    if restoresAll || (!urgent && plans.reduce(0) { $1 == .create ? $0 + 1 : $0 } + later.count <= 12) {
        picked = later[...]
    } else if !urgent {
        picked = later.sorted { abs($0 - anchor) < abs($1 - anchor) }.prefix(60)
    }
    var background = Set<Int>()
    for position in picked {
        plans[position] = .create
        background.insert(position)
    }
    return plans.enumerated().map { background.contains($0.offset) ? "3" : String($0.element.rawValue) }.joined()
}

func evict(_ entries: [UInt64], limit: Int, keptCount: Int) -> String {
    guard entries.count > limit else { return "" }
    let candidates = entries.enumerated().filter { $0.element & 1 == 0 }.sorted { $0.element >> 1 < $1.element >> 1 }
    var excess = entries.count - max(limit, keptCount)
    var removed: [Int] = []
    for (index, _) in candidates where excess > 0 {
        removed.append(index)
        excess -= 1
    }
    return removed.map { String($0) }.joined(separator: ",")
}
while let line = readLine() {
    let fields = line.split(separator: " ")
    let a = Int(fields[1])!
    let b = Int(fields[2])!
    if fields[0] == "p" {
        let flags = fields.count == 4 ? fields[3].utf8.map { $0 - 48 } : []
        print(prepare(flags, anchor: a, mode: b))
    } else {
        print(evict(fields.dropFirst(3).map { UInt64($0)! }, limit: a, keptCount: b))
    }
}
"""

def corpus():
    rng = random.Random(0x8239)
    for size in [0, 1, 2, 11, 12, 13, 14, 15, 16, 59, 60, 61, 100, 192, 800, 1000, 10000]:
        for index in range(1000):
            anchor = 0 if size == 0 else rng.randrange(size)
            if index % 7 == 0:
                flags = str(index % 8) * size
            else:
                flags = "".join(str(rng.randrange(8)) for _ in range(size))
            yield f"p {anchor} {index % 8} {flags}"
    for size in [0, 1, 2, 799, 800, 801, 850, 1000, 3000]:
        for index in range(1000):
            unique = rng.sample(range(max(2, size * 4)), size)
            stamps = [stamp * 2 + int(rng.random() < .35) for stamp in unique]
            kept = sum(v & 1 for v in stamps) + rng.randrange(40)
            limit = [0, 1, 60, 800, size][index % 5]
            yield f"e {limit} {kept} " + " ".join(map(str, stamps))

def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--rust-executable", type=pathlib.Path)
    args = parser.parse_args()
    with tempfile.TemporaryDirectory() as temp:
        temp = pathlib.Path(temp)
        source = temp / "Reference.swift"
        source.write_text(SWIFT, encoding="utf-8")
        swift = temp / ("reference.exe" if os.name == "nt" else "reference")
        subprocess.run(["swiftc", "-O", str(source), "-o", str(swift)], check=True)
        if args.rust_executable is None:
            subprocess.run(["cargo", "build", "--locked", "--release", "--example", "compare",
                            "--manifest-path", str(ROOT / "Cargo.toml"), "--target-dir", str(temp / "target")], check=True)
            rust = temp / "target" / "release" / "examples" / "compare"
        else:
            rust = args.rust_executable.resolve()
        if os.name == "nt":
            rust = rust.with_suffix(".exe")
        cases = list(corpus())
        input_bytes = ("\n".join(cases) + "\n").encode()
        outputs = [subprocess.run([str(executable)], input=input_bytes, stdout=subprocess.PIPE, check=True).stdout.replace(b"\r\n", b"\n") for executable in [swift, rust]]
        left, right = [out.splitlines() for out in outputs]
        if len(left) != len(cases) or len(right) != len(cases):
            raise SystemExit("incorrect number of output rows")
        for i, (a, b) in enumerate(zip(left, right)):
            if a != b:
                raise SystemExit(f"case {i} differs: {cases[i][:200]}: {a[:200]} vs {b[:200]}")
        print(f"Swift scheduling/retention oracle ({PIN}): {len(cases)} exact cases, SHA256 {hashlib.sha256(outputs[0]).hexdigest()}")

if __name__ == "__main__":
    main()
