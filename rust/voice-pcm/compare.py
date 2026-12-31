#!/usr/bin/env python3
"""Runs the last Swift-only RecorderPCM.swift beside this crate on the same random and odd inputs.

    python3 compare.py [out] --count 100000

Requires the pre-switch commit a12b576316 in local Git history.
"""
import argparse
import random
import struct
import subprocess
import tempfile
from pathlib import Path

CRATE = Path(__file__).resolve().parent
SWIFT = (
    "a12b576316b31f77e4b8670e3c0385fdd161de5f:"
    "packages/MediaRecorder/Sources/VoiceRecording/RecorderPCM.swift"
)

DRIVER = r'''
import Foundation
func hex(_ bytes: [UInt8]) -> String {
    let digits = Array("0123456789abcdef".utf8)
    var out = [UInt8](); out.reserveCapacity(bytes.count * 2)
    for byte in bytes { out.append(digits[Int(byte >> 4)]); out.append(digits[Int(byte & 15)]) }
    return String(decoding: out, as: UTF8.self)
}
func unhex(_ text: Substring) -> [UInt8] {
    let chars = Array(text.utf8)
    func value(_ c: UInt8) -> UInt8 { c >= 97 ? c - 87 : c - 48 }
    return stride(from: 0, to: chars.count, by: 2).map { value(chars[$0]) << 4 | value(chars[$0 + 1]) }
}
while let line = readLine() {
    let words = line.split(separator: " ", omittingEmptySubsequences: false)
    let first = words[1], second = words[2]
    let chunks = words.dropFirst(3).map(unhex)
    var answer = ""
    switch words[0] {
    case "up":
        if var up = RecorderPCM16Upsampler(sampleRate: Int32(first)!) {
            for chunk in chunks { answer += hex(up.resample(chunk)) + ";" }
            answer += hex(up.finish()) + ";"
            answer += hex(up.finish())
        } else { answer = "nil" }
    case "lin":
        var linear = LinearPCM16Resampler(inputRate: Int(first)!, outputRate: Int(second)!)
        for chunk in chunks { answer += hex(linear.resample(pcm16Bytes: chunk)) + ";" }
    case "meter":
        var meter = RecorderWaveformMeter()
        for chunk in chunks {
            meter.consume(chunk) { answer += "\($0.bitPattern)," }
            answer += ";"
        }
        answer += "\(meter.peak) \(meter.peakCount) \(meter.micLevelPeak) \(meter.micLevelPeakCount);"
        meter.trim(from: Double(bitPattern: UInt64(first)!), to: Double(bitPattern: UInt64(second)!))
        answer += "\(hex([UInt8](recorderPCM16Data(meter.samples)))) \(meter.peak) \(meter.peakCount)"
    case "wave":
        if let result = recorderDisplayWaveform(pcm16Samples(chunks.flatMap { $0 }), buckets: Int(first)!) {
            answer = "\(hex([UInt8](result.samples))) \(result.peak)"
        } else { answer = "nil" }
    case "packet":
        var packet = [UInt8]()
        for chunk in chunks {
            var offset = 0
            while offset < chunk.count {
                if recorderFillEncoderPacket(&packet, from: chunk, offset: &offset) {
                    answer += hex(packet) + "|"
                    packet.removeAll()
                }
            }
        }
        answer += hex(packet)
    default:
        fatalError()
    }
    print(answer)
}
'''


def pcm(rng, size):
    style = rng.randrange(5)
    if style == 0:
        return bytes(size)
    if style == 1:
        return rng.randbytes(size)
    values = (-32768, -32767, -1, 0, 1, 2, 32767) if style == 2 else None
    span = 40 if style == 3 else 3000
    out = bytearray()
    for _ in range(size // 2):
        out += struct.pack("<h", rng.choice(values) if values else rng.randint(-span, span))
    return bytes(out) + rng.randbytes(size % 2)


def case(rng):
    kind = rng.choice(("up", "lin", "meter", "wave", "packet"))
    long = rng.random() < 0.02
    limit = {"meter": 9000, "packet": 7000}.get(kind, 2400) if long else 120
    chunks = [pcm(rng, rng.randrange(limit)) for _ in range(rng.randrange(1, 5))]
    first = second = 0
    if kind == "up":
        first = rng.choice((16000, 24000, 16000, 24000, 8000, 48000, 0, -1))
    elif kind == "lin":
        rates = (8000, 11025, 16000, 22050, 32000, 44100, 48000, 88200, 96000, 192000, 1, 7, 0, -5, 2**31 - 1, 2**31)
        first, second = rng.choice(rates), rng.choice(rates)
        if rng.random() < 0.3:
            first, second = rng.randrange(1, 200000), rng.randrange(1, 200000)
        if first > 0 and second / first > 64:
            first = second // rng.randrange(1, 64) or 1
    elif kind == "meter":
        odd = (float("nan"), float("inf"), -float("inf"), -0.0, 0.0, 0.5, 1.0, 2.0, -3.0)
        bits = lambda x: struct.unpack("<Q", struct.pack("<d", x))[0]
        first, second = (bits(rng.choice(odd) if rng.random() < 0.3 else rng.random()) for _ in range(2))
    elif kind == "wave":
        first = rng.choice((-1, 0, 1, 2, 3, 7, 100, 400, rng.randrange(1, 1500), 2**62))
    return " ".join([kind, str(first), str(second)] + [chunk.hex() for chunk in chunks])


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("out", nargs="?")
    parser.add_argument("--count", type=int, default=100000)
    args = parser.parse_args()
    if args.count <= 0:
        parser.error("--count must be positive")
    out = Path(args.out or tempfile.mkdtemp())
    out.mkdir(parents=True, exist_ok=True)
    (out / "main.swift").write_text(DRIVER)
    with tempfile.TemporaryDirectory() as folder:
        reference = Path(folder) / "RecorderPCM.swift"
        reference.write_bytes(subprocess.check_output(["git", "show", SWIFT], cwd=CRATE))
        subprocess.run(["swiftc", "-O", str(reference), str(out / "main.swift"), "-o", str(out / "swift-side")], check=True)
    subprocess.run(["cargo", "build", "--release", "--example", "compare", "--target-dir", str(out / "target")], cwd=CRATE, check=True)
    rng = random.Random(1)
    lines = [case(rng) for _ in range(args.count)]
    text = ("\n".join(lines) + "\n").encode()
    swift, rust = (
        subprocess.run([str(program)], input=text, stdout=subprocess.PIPE, check=True).stdout.decode().split("\n")[:-1]
        for program in (out / "swift-side", out / "target" / "release" / "examples" / "compare")
    )
    different = [i for i, (a, b) in enumerate(zip(swift, rust)) if a != b]
    missing = abs(len(lines) - len(swift)) + abs(len(lines) - len(rust))
    print(f"{len(lines)} cases, {len(different)} differences, {missing} missing")
    for i in different[:3]:
        print(lines[i][:300], "\n swift", swift[i][:300], "\n rust ", rust[i][:300])
    raise SystemExit(1 if different or missing else 0)


if __name__ == "__main__":
    main()
