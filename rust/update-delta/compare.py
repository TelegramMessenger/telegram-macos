import bz2
import json
import random
import struct
import subprocess
import sys
import tempfile
from pathlib import Path

SWIFT_MAIN = r"""import Foundation

func digest(_ bytes: [UInt8]) -> UInt64 {
    var value: UInt64 = 0xcbf29ce484222325
    bytes.withUnsafeBytes { raw in
        var index = 0
        while index + 8 <= raw.count {
            value = (value ^ UInt64(littleEndian: raw.loadUnaligned(fromByteOffset: index, as: UInt64.self))) &* 0x100000001b3
            value ^= value >> 29
            index += 8
        }
        while index < raw.count {
            value = (value ^ UInt64(raw[index])) &* 0x100000001b3
            index += 1
        }
    }
    return value
}

var output = [UInt8]()

func answer(_ old: [UInt8], _ patch: [UInt8]) -> Bool {
    output.removeAll(keepingCapacity: true)
    do {
        var patch = try BinaryPatch(patch, maximumSize: 1 << 27)
        try patch.apply(to: old) { chunk, count in output.append(contentsOf: chunk[0 ..< count]) }
        return true
    } catch {
        return false
    }
}

func member(_ packed: [UInt8], _ size: Int) -> Bool {
    output = [UInt8](repeating: 0, count: size)
    do {
        var decoder = try Bzip2Decoder(packed, in: 0 ..< packed.count)
        try decoder.read(into: &output, at: 0, count: size)
        try decoder.finish()
        return true
    } catch {
        output = []
        return false
    }
}

func run(_ old: [UInt8], _ patch: [UInt8], _ first: String) -> Bool {
    first.hasPrefix("member:") ? member(patch, Int(first.dropFirst(7))!) : answer(old, patch)
}

let times = CommandLine.arguments.count > 1 ? Int(CommandLine.arguments[1])! : 0
while let line = readLine() {
    let paths = line.split(separator: " ").map(String.init)
    let old = paths[0].hasPrefix("member:") ? [] : [UInt8](try! Data(contentsOf: URL(fileURLWithPath: paths[0])))
    let patch = [UInt8](try! Data(contentsOf: URL(fileURLWithPath: paths[1])))
    if times == 0 {
        let done = run(old, patch, paths[0])
        print("\(done) \(output.count) \(String(digest(output), radix: 16))")
        continue
    }
    var taken = [Double]()
    for _ in 0 ..< times {
        let start = DispatchTime.now().uptimeNanoseconds
        _ = run(old, patch, paths[0])
        taken.append(Double(DispatchTime.now().uptimeNanoseconds - start) / 1e6)
    }
    taken.sort()
    print(String(format: "%.1f", taken[times / 2]))
}
"""


def offset(value):
    return struct.pack("<Q", value if value >= 0 else -value | 1 << 63)


def patch_of(records, difference, extra, size, level, packed):
    control = b"".join(offset(value) for record in records for value in record)
    if packed:
        control, difference, extra = (bz2.compress(part, level) for part in (control, difference, extra))
    name = b"BSDIFF40" if packed else b"BSDIFN40"
    return name + offset(len(control)) + offset(len(difference)) + offset(size) + control + difference + extra


def content(dice, length):
    kind = dice.randrange(4)
    if kind == 0:
        return dice.randbytes(length)
    if kind == 1:
        piece = dice.randbytes(dice.randrange(1, 300))
        return (piece * (length // len(piece) + 1))[:length]
    sound = bytearray()
    while len(sound) < length:
        if dice.randrange(2):
            sound += bytes([dice.choice((0, 0, 0, 1, 255))]) * dice.choice((1, 3, 4, 5, 6, 255, 259, 260, 5000))
        else:
            sound += dice.randbytes(dice.choice((1, 4, 40, 4000 if kind == 3 else 12)))
    return bytes(sound[:length])


def whole(dice, size, packed):
    records, added, copied, left = [], 0, 0, size
    while left:
        add = dice.randrange(0, left + 1) if dice.randrange(4) else left
        copy = dice.randrange(0, left - add + 1)
        if add + copy == 0:
            add = left
        records.append((add, copy, dice.randrange(-1000, 1000)))
        added, copied, left = added + add, copied + copy, left - add - copy
    level = dice.choice((1, 1, 2, 9))
    return patch_of(records, content(dice, added), content(dice, copied), size, level, packed)


def damaged(dice, patch):
    kind = dice.randrange(6)
    if kind == 0:
        return patch[: dice.randrange(len(patch) + 1)]
    if kind == 1:
        changed = bytearray(patch)
        for _ in range(dice.choice((1, 1, 2, 8))):
            changed[dice.randrange(len(changed))] ^= 1 << dice.randrange(8)
        return bytes(changed)
    if kind == 2 and len(patch) > 32:
        changed = bytearray(patch)
        changed[24:32] = offset(struct.unpack("<Q", patch[24:32])[0] % (1 << 27) + dice.choice((-1, 1, 70000)))
        return bytes(changed)
    return patch


def cases(folder, small, large):
    dice = random.Random(4504)
    lines = []

    def add(old, patch):
        path = folder / f"patch{len(lines)}"
        path.write_bytes(patch)
        lines.append(f"{old} {path}")

    olds = []
    for index, length in enumerate((0, 1, 1000, 70000, 3_000_000)):
        path = folder / f"old{index}"
        path.write_bytes(content(dice, length))
        olds.append(path)
    for _ in range(small):
        size = dice.choice((0, 1, 24, dice.randrange(2000), dice.randrange(200_000)))
        add(dice.choice(olds), damaged(dice, whole(dice, size, dice.randrange(5) > 0)))
    bases = [whole(dice, dice.randrange(17 << 20, 22 << 20), True) for _ in range(large // 20)]
    for index in range(large):
        base = bases[index % len(bases)]
        add(olds[-1], base if index < len(bases) else damaged(dice, base))
    members = [content(dice, length) for length in (0, 1, 70000, 3_000_000)]
    members += [content(dice, dice.randrange(17 << 20, 22 << 20)) for _ in range(4)]
    for plain in members:
        packed = bz2.compress(plain, dice.choice((1, 9)))
        for index in range(12 if len(plain) > 16 << 20 else 200):
            path = folder / f"member{len(lines)}"
            path.write_bytes(packed if index == 0 else damaged(dice, packed))
            size = max(0, len(plain) + (dice.choice((-1, 1)) if index % 7 == 3 else 0))
            lines.append(f"member:{size} {path}")
    return lines


def main():
    crate = Path(__file__).resolve().parent
    out = Path(sys.argv[1]).resolve() if len(sys.argv) > 1 else Path(tempfile.mkdtemp())
    out.mkdir(parents=True, exist_ok=True)
    main_swift = out / "main.swift"
    main_swift.write_text(SWIFT_MAIN)
    revision = "abe8be161dc45d21a405f7cf8e652b3e75714224"
    reference = out / "swift_patch"
    with tempfile.TemporaryDirectory(dir=out) as folder:
        sources = []
        for name in ("BinaryPatch.swift", "Bzip2Decoder.swift"):
            path = Path(folder) / name
            source = f"{revision}:packages/BoundedInflate/Sources/UpdateDelta/{name}"
            path.write_bytes(subprocess.check_output(["git", "show", source], cwd=crate))
            sources.append(path)
        subprocess.run(["swiftc", "-O", "-wmo", *sources, main_swift, "-o", reference], check=True)
    subprocess.run(
        ["cargo", "build", "--release", "--offline", "-q", "-p", "update-delta", "--example", "compare_patch"],
        cwd=crate.parent,
        check=True,
    )
    metadata = subprocess.run(
        ["cargo", "metadata", "--no-deps", "--offline", "--format-version", "1"],
        cwd=crate.parent,
        capture_output=True,
        check=True,
    ).stdout
    target = Path(json.loads(metadata)["target_directory"]) / "release/examples/compare_patch"
    with tempfile.TemporaryDirectory(dir=out) as folder:
        lines = cases(Path(folder), 20_000, 160)
        given = "".join(f"{line}\n" for line in lines)
        swift, rust = (
            subprocess.run([program], input=given, capture_output=True, text=True, check=True).stdout.splitlines()
            for program in (reference, target)
        )
    differences = [index for index, (first, second) in enumerate(zip(swift, rust)) if first != second]
    for index in differences[:10]:
        print(f"case {index}: Swift {swift[index]}, Rust {rust[index]}")
    refused = sum(line.startswith("false") for line in swift)
    print(f"{len(lines)} cases, {len(lines) - refused} applied, {refused} refused, {len(differences)} differences")
    sys.exit(1 if differences or len(swift) != len(lines) or len(rust) != len(lines) else 0)


if __name__ == "__main__":
    main()
