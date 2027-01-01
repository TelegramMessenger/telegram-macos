#!/usr/bin/env python3
"""Runs the app's Swift reader and writer of widget validator replies beside the Rust ones: compare.py <output folder> --loom <Loom checkout> [--cases N] [--seed N]"""
import argparse
import os
import random
import struct
import subprocess
from pathlib import Path

CRATE = Path(__file__).resolve().parent
ROOT = CRATE.parents[1]
CONTRACT = ROOT / "packages/TelegramXPC/Sources/WidgetEngineContract"
SERVICES = ROOT / "packages/PlatformServices/Sources/PlatformServices"
MAIN = r'''
import Foundation

func hex<Bytes: Sequence>(_ bytes: Bytes) -> String where Bytes.Element == UInt8 {
    var text = [UInt8]()
    let digits = Array("0123456789abcdef".utf8)
    for byte in bytes { text.append(digits[Int(byte >> 4)]); text.append(digits[Int(byte & 15)]) }
    return String(decoding: text, as: UTF8.self)
}

func dump(_ reply: WidgetValidatorReply) -> String {
    func text(_ value: String?) -> String { value.map { "+" + hex($0.utf8) } ?? "-" }
    func numbers(_ value: [Int]?) -> String { value.map { "+" + $0.map(String.init).joined(separator: ",") } ?? "-" }
    let diagnostics = reply.diagnostics.map { "[" + $0.map { "+" + hex($0.utf8) }.joined(separator: ",") + "]" }.joined()
    return "\(text(reply.text)) \(numbers(reply.canvasIds)) \(numbers(reply.canvasKeys)) \(reply.nodes) \(text(reply.stopped)) \(reply.cpuMs.bitPattern) \(diagnostics)"
}

func built(_ spec: Data) -> WidgetValidatorReply {
    let n = String(decoding: spec, as: UTF8.self).split(separator: " ").map { Int($0)! }
    func text(_ length: Int) -> String? { length >= 0 ? String(repeating: "a", count: length) : nil }
    func numbers(_ count: Int) -> [Int]? { count >= 0 ? (0 ..< count).map { $0 * -7 } : nil }
    return WidgetValidatorReply(text: text(n[0]), canvasIds: numbers(n[2]), canvasKeys: numbers(n[3]), nodes: n[2] - n[3], stopped: text(n[1]),
                                cpuMs: Double(n[0]) / 3.0, diagnostics: (0 ..< n[4]).map { _ in Array(repeating: String(repeating: "b", count: n[6]), count: n[5]) })
}

let input = FileHandle.standardInput.readDataToEndOfFile()
var at = 0
while at + 9 <= input.count {
    let length = (0 ..< 4).reduce(0) { $0 | Int(input[at + 1 + $1]) << (8 * $1) }
    let maximum = (0 ..< 4).reduce(0) { $0 | Int(input[at + 5 + $1]) << (8 * $1) }
    let kind = input[at]
    let payload = input.subdata(in: at + 9 ..< at + 9 + length)
    at += 9 + length
    if kind == UInt8(ascii: "d") {
        if let reply = WidgetValidatorXPCInterface.decode(WidgetValidatorReply.self, from: payload, max: maximum) {
            print(dump(reply), hex(WidgetValidatorXPCInterface.encode(reply)))
        } else {
            print("none")
        }
    } else {
        let bytes = WidgetValidatorXPCInterface.encode(built(payload))
        print(bytes.count, String(bytes.reduce(0xcbf2_9ce4_8422_2325 as UInt64) { ($0 ^ UInt64($1)) &* 0x100_0000_01b3 }, radix: 16))
    }
}
'''


def build(out, loom):
    out.mkdir(parents=True, exist_ok=True)
    swiftc = os.environ.get("SWIFTC", "swiftc")
    flags = ["-O", "-wmo", "-package-name", "telegram", "-module-cache-path", str(out / "modules")]
    wire = sorted((Path(loom) / "Sources/LoomWireBytes").glob("*.swift"))
    subprocess.run([swiftc, *flags, "-parse-as-library", "-emit-object", "-emit-module", "-module-name", "LoomWireBytes",
                    "-emit-module-path", out / "LoomWireBytes.swiftmodule", "-o", out / "LoomWireBytes.o", *wire], check=True)
    failure = (SERVICES / "IsolatedService.swift").read_text()
    start = failure.index("public enum IsolatedFailureCode")
    (out / "Failure.swift").write_text("import Foundation\n" + failure[start:failure.index("\n}", start) + 2] + "\n")
    sources = [out / "Failure.swift", SERVICES / "IsolatedPayload.swift"]
    for name in ["WidgetEngineConfiguration", "WidgetEngineInput", "WidgetEngineLimits", "WidgetEngineMessages", "WidgetEngineWire",
                 "WidgetValidatorMessages", "WidgetValidatorReplyWire", "WidgetWireValue"]:
        text = (CONTRACT / f"{name}.swift").read_text().replace("import PlatformServices\n", "")
        (out / f"{name}.swift").write_text(text)
        sources.append(out / f"{name}.swift")
    (out / "main.swift").write_text(MAIN)
    subprocess.run([swiftc, *flags, "-I", out, out / "main.swift", *sources, out / "LoomWireBytes.o", "-o", out / "swift-driver"], check=True)
    env = dict(os.environ, CARGO_TARGET_DIR=str(out / "target"), RUSTFLAGS="-C overflow-checks=on")
    subprocess.run(["cargo", "build", "--release", "--quiet", "--manifest-path", CRATE / "Cargo.toml", "--example", "compare"], env=env, check=True)
    return out / "swift-driver", out / "target/release/examples/compare"


def text(rng, limit):
    pool = ["a", "b", " ", "{", '"', "\0", "é", "Ж", "न", "€", "🎉", "\ufeff", "\u200d", "\n"]
    return "".join(rng.choice(pool) for _ in range(rng.randrange(limit))).encode()


def field(rng, value):
    if value is None:
        return struct.pack("<I", 0xFFFFFFFF)
    return struct.pack("<I", len(value)) + value


def reply(rng):
    out = struct.pack("<IQ", 0x31525657 if rng.random() < 0.98 else rng.randrange(1 << 32), rng.randrange(1 << 64))
    out += struct.pack("<Q", rng.choice([rng.randrange(1 << 64), 0x3FF8000000000000, 0x7FF8000000000001]))
    for limit in (40, 12):
        out += field(rng, None if rng.random() < 0.2 else text(rng, limit))
    for _ in range(2):
        if rng.random() < 0.2:
            out += struct.pack("<I", 0xFFFFFFFF)
        else:
            count = rng.randrange(6)
            out += struct.pack("<I", count) + b"".join(struct.pack("<Q", rng.randrange(1 << 64)) for _ in range(count))
    count = rng.choice([0, 0, 1, 2, 3, 64, 65]) if rng.random() < 0.3 else rng.randrange(3)
    out += struct.pack("<I", count)
    for _ in range(count):
        fields = rng.randrange(6)
        out += struct.pack("<I", fields)
        for _ in range(fields):
            out += field(rng, None if rng.random() < 0.02 else text(rng, 8))
    return out


def damaged(rng, data):
    data = bytearray(data)
    for _ in range(rng.randrange(1, 4)):
        at = rng.randrange(len(data) + 1)
        choice = rng.randrange(5)
        if choice == 0:
            del data[at:]
        elif choice == 1 and at < len(data):
            data[at] = rng.choice([0, 1, 4, 5, 0x40, 0x7F, 0x80, 0xBB, 0xBF, 0xC0, 0xEF, 0xFF, rng.randrange(256)])
        elif choice == 2:
            data[at:at] = bytes(rng.randrange(256) for _ in range(rng.randrange(1, 9)))
        elif choice == 3:
            del data[at:at + rng.randrange(1, 9)]
        else:
            data[at:at + 4] = struct.pack("<I", rng.choice([0, 1, 4096, 4097, 200000, 200001, 0xFFFFFFFE, 0xFFFFFFFF]))
    return bytes(data)


def record(kind, payload, maximum=32 << 20):
    return kind + struct.pack("<II", len(payload), maximum) + payload


def limits():
    mib = 32 << 20
    header = 24
    specs = []
    for size in (4095, 4096, 4097):
        specs += [f"-1 {size} -1 -1 0 0 0", f"1 -1 0 0 1 1 {size}"]
    specs += [f"-1 -1 {count} -1 0 0 0" for count in (199999, 200000, 200001)]
    specs += [f"-1 -1 -1 {count} 0 0 0" for count in (199999, 200000, 200001)]
    specs += [f"1 1 1 1 {count} 1 1" for count in (63, 64, 65)]
    specs += [f"1 1 1 1 1 {fields} 1" for fields in (3, 4, 5)]
    for spare in range(-24, 9):
        length = mib - header - 4 + spare
        specs += [f"{length} -1 -1 -1 0 0 0", f"{length} -1 0 -1 0 0 0", f"{length} 0 -1 -1 0 0 0", f"{length} -1 1 -1 1 1 1"]
    return b"".join(record(b"e", spec.encode()) for spec in specs), len(specs)


def cases(seed, count):
    rng = random.Random(seed)
    out = []
    for _ in range(count):
        data = reply(rng)
        if rng.random() < 0.6:
            data = damaged(rng, data)
        maximum = 32 << 20 if rng.random() < 0.95 else rng.choice([0, len(data) - 1, len(data), len(data) + 1])
        out.append(record(b"d", data, max(maximum, 0)))
    return b"".join(out)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("out", type=Path)
    parser.add_argument("--loom", required=True, type=Path, help="Loom sources (Sources/LoomWireBytes)")
    parser.add_argument("--cases", type=int, default=100_000)
    parser.add_argument("--seed", type=int, action="append")
    args = parser.parse_args()
    if args.cases <= 0:
        parser.error("--cases must be positive")
    out = args.out.resolve()
    swift, rust = build(out, args.loom)
    edge, edges = limits()
    runs = [("limits", edge, edges)] + [(f"seed {seed}", cases(seed, args.cases), args.cases) for seed in args.seed or [1, 2, 3]]
    total = 0
    for name, data, count in runs:
        answers = [subprocess.run([program], input=data, capture_output=True, check=True).stdout.splitlines() for program in (swift, rust)]
        assert len(answers[0]) == len(answers[1]) == count, (name, len(answers[0]), len(answers[1]), count)
        differ = [i for i, (a, b) in enumerate(zip(*answers)) if a != b]
        total += len(differ)
        refused = sum(a in (b"none", b"0 cbf29ce484222325") for a in answers[0])
        print(f"{name}: {count} cases, {refused} refused, {len(differ)} differ")
        for i in differ[:3]:
            print(i, answers[0][i][:300], answers[1][i][:300])
    raise SystemExit(1 if total else 0)


if __name__ == "__main__":
    main()
