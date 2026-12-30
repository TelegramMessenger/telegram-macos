import argparse
import os
import random
import struct
import subprocess
import tempfile
from pathlib import Path

parser = argparse.ArgumentParser(description="Give the Swift reveal simulation and the Rust crate the same streams and compare every keyframe. Requires Git history through abe8be161.")
parser.add_argument("out", type=Path, help="directory for build products")
parser.add_argument("--count", type=int, default=100_000, help="made-up streams")
parser.add_argument("--seed", type=int, default=1)
parser.add_argument("--record", action="store_true", help="write the first streams and Swift's answers to tests/swift.txt")
args = parser.parse_args()
out = args.out.resolve()
out.mkdir(parents=True, exist_ok=True)
crate = Path(__file__).resolve().parent
reference = "abe8be161dc45d21a405f7cf8e652b3e75714224:packages/ChatCompactRows/Sources/RichMessageLayout/"
driver = out / "main.swift"
driver.write_text(r"""import Foundation

func time(_ bits: Substring) -> Double { Double(bitPattern: UInt64(bits, radix: 16)!) }
func observation(_ word: Substring) -> (time: Double, length: Int) {
    let parts = word.split(separator: ":")
    return (time(parts[0]), Int(parts[1])!)
}

while let line = readLine() {
    let words = line.split(separator: " ", omittingEmptySubsequences: false)
    let stream = ChatLoomDrawnRichTextReveal.Stream(
        start: time(words[0]), initialCount: Int(words[2])!, initialLength: Int(words[3])!,
        observations: words[7].split(separator: ",").map(observation),
        finalized: words[6] == "-" ? nil : observation(words[6]), latest: Int(words[4])!, noAnimate: words[5] == "1")
    let (samples, complete) = ChatLoomDrawnRichTextReveal.simulate(stream, now: time(words[1]))
    print(complete ? 1 : 0, samples.map { String($0.time.bitPattern, radix: 16) + ":" + String($0.count) }.joined(separator: ","))
}
""", encoding="utf-8")
swift_program = out / "swift-reference"
with tempfile.TemporaryDirectory() as folder:
    sources = []
    for name in ("TextRevealController.swift", "RichMessageReveal.swift"):
        source = Path(folder) / name
        source.write_bytes(subprocess.check_output(["git", "show", reference + name], cwd=crate))
        sources.append(source)
    subprocess.run([os.environ.get("SWIFTC", "swiftc"), "-O", "-module-cache-path", out / "modules", *sources, driver, "-o", swift_program], check=True, cwd=out)
env = dict(os.environ, CARGO_TARGET_DIR=str(out / "target"), RUSTFLAGS="-C overflow-checks=on")
subprocess.run(["cargo", "build", "--release", "--offline", "--manifest-path", crate / "Cargo.toml", "--example", "compare"], env=env, check=True)
rust_program = out / "target/release/examples/compare"
random.seed(args.seed)

def bits(value):
    return f"{struct.unpack('<Q', struct.pack('<d', value))[0]:x}"


def length():
    return random.choice([0, 1, 2, random.randrange(50), random.randrange(2000), random.randrange(100_000), 2**31 - 1])


def stream():
    start = random.choice([0.0, 100.0, 798_000_000.0, random.uniform(-5, 1e6)])
    now = start + random.choice([0.0, -1.0, random.uniform(0, 0.1), random.uniform(0, 3), random.uniform(0, 30)])
    at, size, observations = start, random.randrange(200), []
    for _ in range(random.choice([0, 1, 2, 3, 8, 30])):
        at += random.choice([0.0, 0.0001, random.uniform(0, 0.2), random.uniform(0, 2), -0.01])
        size = max(0, size + random.choice([0, -7, random.randrange(40), random.randrange(400)]))
        observations.append(f"{bits(at)}:{size}")
    finalized = "-" if random.random() < 0.5 else f"{bits(at + random.uniform(0, 1))}:{random.choice([size, size + 5, max(0, size - 5), length()])}"
    initial = length()
    words = [
        bits(start),
        bits(now),
        str(random.choice([0, initial, random.randrange(300)])),
        str(initial),
        str(size),
        str(int(random.random() < 0.05)),
        finalized,
        ",".join(observations),
    ]
    return " ".join(words)


streams = [stream() for _ in range(args.count)]
data = ("\n".join(streams) + "\n").encode()
swift = subprocess.run([swift_program], input=data, stdout=subprocess.PIPE, check=True).stdout.decode().split("\n")
rust = subprocess.run([rust_program], input=data, stdout=subprocess.PIPE, check=True).stdout.decode().split("\n")
if not len(swift) == len(rust) == len(streams) + 1 or swift[-1] or rust[-1]:
    raise SystemExit(f"answers: {len(streams)} inputs, Swift {len(swift) - 1}, Rust {len(rust) - 1} or incomplete last line")
different = [index for index in range(len(streams)) if swift[index] != rust[index]]
for index in different[:10]:
    print(streams[index][:600], "\n  swift", swift[index][:300], "\n  rust ", rust[index][:300])
print(f"{len(streams)} streams, {len(different)} differences")
if args.record and not different:
    short = [index for index in range(len(streams)) if len(streams[index]) + len(swift[index]) < 1500][:60]
    (crate / "tests/swift.txt").write_text("".join(f"{streams[index]}|{swift[index]}\n" for index in short))
raise SystemExit(bool(different))
