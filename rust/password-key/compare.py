import os
import random
import subprocess
import sys
import tempfile
import time
from pathlib import Path

crate = Path(__file__).resolve().parent
source = crate.parents[1] / "packages/HiddenChats/Sources/HiddenSpaceArgon2"
driver = r"""
import Dispatch

let hex = Array("0123456789abcdef".utf8)
while let line = readLine() {
    var fields = line.split(separator: " ").makeIterator()
    let mode = fields.next()!
    func next() -> Int { Int(fields.next()!)! }
    var state = UInt64(next())
    func bytes(_ count: Int) -> [UInt8] {
        (0..<count).map { _ in
            state = state &* 6364136223846793005 &+ 1
            return UInt8(state >> 56)
        }
    }
    let output: [UInt8]
    if mode == "B" {
        let input = bytes(next()), split = next()
        output = Blake2b.hash([Array(input.prefix(split)), [], Array(input.dropFirst(split))], length: next())
    } else {
        let password = bytes(next()), salt = bytes(next()), secret = bytes(next()), data = bytes(next())
        let length = UInt32(next()), memory = UInt32(next()), passes = UInt32(next()), lanes = UInt32(next())
        let start = DispatchTime.now().uptimeNanoseconds
        guard let key = Argon2id.hash(password: password, salt: salt, secret: secret, associatedData: data,
                                    memoryKiB: memory, iterations: passes, lanes: lanes, length: length)
        else { print("-"); continue }
        if mode == "T" { print(DispatchTime.now().uptimeNanoseconds - start, terminator: " ") }
        output = key
    }
    print(String(decoding: output.flatMap { [hex[Int($0 >> 4)], hex[Int($0 & 15)]] }, as: UTF8.self))
}
"""

def build(folder):
    main = folder / "main.swift"
    main.write_text(driver)
    swift = folder / "swift-key"
    subprocess.run(["swiftc", "-O", "-whole-module-optimization", *sorted(source.glob("*.swift")), main, "-o", swift], check=True)
    target = Path(os.environ.get("CARGO_TARGET_DIR", folder / "target")).resolve()
    subprocess.run(["cargo", "build", "--release", "--locked", "--example", "compare", "--target-dir", target],
                   cwd=crate, check=True)
    return swift, target / "release/examples/compare"

def compare(programs, cases, record=None):
    data = ("\n".join(cases) + "\n").encode()
    swift, rust = [subprocess.check_output([p], input=data).decode().splitlines() for p in programs]
    if len(swift) != len(cases) or len(rust) != len(cases):
        raise SystemExit("Missing answers")
    errors = [case for case, a, b in zip(cases, swift, rust) if a != b]
    if errors:
        raise SystemExit(f"{len(errors)} differences, first input {errors[0]}")
    if record:
        record.write_text("".join(f"{case} {answer}\n" for case, answer in zip(cases, swift)))
    return len(cases)

def blake(rng, index):
    edges = [0, 1, 63, 64, 65, 127, 128, 129, 255, 256, 257, 1024, 1048576]
    size = edges[index] if index < len(edges) else rng.randrange(512)
    return f"B {rng.getrandbits(32)} {size} {rng.randint(0, size)} {1 + index % 64}"

def argon(rng):
    lanes = rng.randint(1, 4)
    memory = lanes * 8 + rng.randrange(16)
    return (f"A {rng.getrandbits(32)} {rng.randrange(260)} {rng.randint(8, 40)} {rng.randrange(32)} "
            f"{rng.randrange(64)} {rng.randint(4, 129)} {memory} {rng.randint(1, 3)} {lanes}")

def run(programs):
    rng = random.Random(9106)
    cases = [blake(rng, i) for i in range(300)]
    cases += [f"A 1 0 8 0 0 4 {settings}" for settings in ("8 1 1", "15 1 2", "16 1 2", "16 0 1", "16 1 0", "16 1 4294967295")]
    cases += ["A 2 0 7 0 0 4 8 1 1", "A 3 0 8 0 0 3 8 1 1", "A 4 129 128 64 129 1024 2100 2 4"]
    cases += ["A 5 24 32 0 0 32 65536 3 1", "A 6 24 32 0 0 32 4097 3 4", "A 7 11 8 5 3 65 6001 2 5"]
    cases += [argon(rng) for _ in range(400 - len(cases))]
    compare(programs, cases, crate / "tests/swift.txt" if "--record" in sys.argv else None)
    if "--record" in sys.argv:
        return
    total = 300
    while total < 200000:
        total += compare(programs, [blake(rng, i) for i in range(total, min(total + 10000, 200000))])
    print(f"BLAKE2b {total} cases, 0 differences", flush=True)
    start = time.monotonic()
    count = 100
    while time.monotonic() - start < 120:
        count += compare(programs, [argon(rng) for _ in range(512)])
    print(f"Argon2id {count} cases, 0 differences")

if __name__ == "__main__":
    with tempfile.TemporaryDirectory() as folder:
        run(build(Path(folder)))
