#!/usr/bin/env python3
"""Runs the Swift that the app had before beside the crate on the same made-up cases and compares the answers bit for bit.

compare.py [CASES] [--record N] [--time]
"""
import random
import struct
import subprocess
import sys
import tempfile
from pathlib import Path

CRATE = Path(__file__).resolve().parent
REFERENCE = "8e3719254821eb2414e453115af31a293d7729eb"

DRIVER = r'''
public enum BroadcastFormat: Equatable { case listener, unified }
var words: [Substring] = []
var at = 0
func word() -> String { defer { at += 1 }; return String(words[at]) }
func int() -> Int { Int(word())! }
func int64() -> Int64 { Int64(word())! }
func float() -> Double { Double(bitPattern: UInt64(word(), radix: 16)!) }
func bits(_ value: Double) -> String { value.isNaN ? "nan" : String(value.bitPattern, radix: 16) }
func optional(_ value: Int64?) -> String { value.map { String($0) } ?? "-" }
func event(_ event: BroadcastListenerTimeline.Event) -> String {
    switch event {
    case let .play(timestamp, host, offset, announced): return "play,\(timestamp),\(bits(host)),\(offset),\(announced)"
    case let .announce(timestamp, host): return "announce,\(timestamp),\(bits(host))"
    case let .stall(host): return "stall,\(bits(host))"
    }
}
func answer() -> String {
    var out: [String] = []
    switch word() {
    case "T":
        let start = int(), resume = int()
        var timeline = BroadcastListenerTimeline(startBufferMs: start, resumeBufferMs: resume)
        timeline.firstOffsetMs = int()
        for _ in 0 ..< int() {
            switch word() {
            case "append":
                let timestamp = int64()
                let audio: Int? = int() == 1 ? int() : nil
                let video = int() == 1
                timeline.append(.init(timestampMs: timestamp, audioDurationMs: audio, hasVideo: video, readyTime: float()))
            case "advance": out.append(contentsOf: timeline.advance(now: float()).map(event))
            case "remove": out.append("\(timeline.removeAll())")
            default:
                let now = float()
                out.append(String(timeline.bufferedAheadMs(now: now)))
                out.append(optional(timeline.positionMs(now: now)))
                out.append(timeline.nextWakeTime.map(bits) ?? "-")
            }
            out.append(String(timeline.queue.count))
        }
    case "L":
        let format: BroadcastFormat = int() == 1 ? .unified : .listener
        let edge = BroadcastLivePosition.edgeMs(format: format, reportedMs: int64())
        let count = float(), stalls = int(), increase = float()
        let latency = BroadcastLivePosition.targetLatencyMs(liveSyncDurationCount: count, stallCount: stalls, liveSyncOnStallIncrease: increase)
        out.append("\(edge) \(latency) \(BroadcastLivePosition.liveSyncPositionMs(edgeMs: edge, targetLatencyMs: latency, windowMs: int64()))")
        out.append(String(BroadcastLivePosition.partTimestamp(containing: int64())))
    default:
        var stream = BroadcastStreamTimeline()
        for _ in 0 ..< int() {
            let timestamp = int64()
            let duration: Double? = int() == 1 ? float() : nil
            out.append(bits(stream.offset(timestampMs: timestamp, audioDurationSeconds: duration)))
        }
    }
    return out.joined(separator: " ")
}
while let line = readLine() {
    words = line.split(separator: " ")
    at = 0
    print(answer())
}
'''


def raw(value):
    return format(struct.unpack("<Q", struct.pack("<d", value))[0], "x")


def whole(r):
    return r.choice([0, 1, 999, 1000, 1001, -1, -1000, r.randrange(-5000, 5000), 1700000000000 + r.randrange(5000)])


def case(r):
    kind = r.choice("TTTTLS")
    if kind == "L":
        return " ".join(map(str, ["L", r.randrange(2), whole(r), raw(r.choice([0.0, 1.0, 3.0, 2.5, r.uniform(-3, 9)])), r.randrange(-3, 9),
                                  raw(r.choice([0.0, 0.5, 1.0, r.uniform(-2, 3)])), r.choice([0, 1000, 30000, r.randrange(-100, 60000)]), whole(r)]))
    if kind == "S":
        operations, timestamp = [], 1000 * r.randrange(100)
        for _ in range(r.randrange(1, 12)):
            timestamp += r.choice([1000, 1000, 1000, 2000, 0, -1000, 500])
            duration = f"1 {raw(r.choice([0.998, 1.0, 1.0026666, r.uniform(0, 2)]))}" if r.random() < 0.85 else "0"
            operations.append(f"{timestamp} {duration}")
        return " ".join(["S", str(len(operations)), *operations])
    words = ["T", str(r.choice([0, 1000, 2000, 3000, r.randrange(4000)])), str(r.choice([0, 1000, 2000])), str(r.choice([0, 0, 0, 250, 999, 1000, 1500, -100]))]
    operations, now, timestamp = [], 100.0, 1000 * r.randrange(100)
    for _ in range(r.randrange(1, 30)):
        now += r.choice([0.0, 0.001, 0.25, 0.5, 0.998, 1.0, 1.0000000005, 2.0, r.uniform(0, 3)])
        kind = r.choice(["append", "append", "advance", "advance", "look", "remove" if r.random() < 0.3 else "look"])
        if kind == "append":
            timestamp += r.choice([1000, 1000, 1000, 0, 3000])
            audio = f"1 {r.choice([0, 500, 998, 999, 1000, 1002, r.randrange(1100)])}" if r.random() < 0.8 else "0"
            operations.append(f"append {timestamp} {audio} {r.randrange(2)} {raw(now + r.choice([0.0, -0.5, 0.7]))}")
        elif kind == "remove":
            operations.append("remove")
        else:
            operations.append(f"{kind} {raw(now)}")
    return " ".join(words + [str(len(operations)), *operations])


def swift_program(folder):
    main = Path(folder) / "main.swift"
    main.write_text("import Foundation\n" + DRIVER)
    program = Path(folder) / "swift-broadcast"
    sources = [Path(folder) / f"Broadcast{name}.swift" for name in ["ListenerTimeline", "LivePosition", "StreamTimeline"]]
    for source in sources:
        path = f"{REFERENCE}:packages/BroadcastPlayback/Sources/{source.name}"
        source.write_bytes(subprocess.run(["git", "show", path], cwd=CRATE, capture_output=True, check=True).stdout)
    subprocess.run(["swiftc", "-O", "-package-name", "p", *sources, str(main), "-o", str(program)], check=True)
    return program


def answers(program, cases):
    result = subprocess.run([str(program)], input="\n".join(cases) + "\n", capture_output=True, text=True, check=True)
    return result.stdout.split("\n")[:-1]


def main():
    arguments = sys.argv[1:]
    record = 0
    if "--record" in arguments:
        place = arguments.index("--record")
        record = int(arguments[place + 1])
        del arguments[place : place + 2]
    count = int(arguments[0]) if arguments else 60000
    subprocess.run(["cargo", "build", "-q", "--release", "-p", "telegram-broadcast-timeline", "--example", "compare"], cwd=CRATE.parent, check=True)
    metadata = subprocess.run(["cargo", "metadata", "--no-deps", "--format-version", "1"], cwd=CRATE.parent, capture_output=True, text=True, check=True)
    import json
    rust = Path(json.loads(metadata.stdout)["target_directory"]) / "release/examples/compare"
    r = random.Random(4493)
    cases = [case(r) for _ in range(count)]
    with tempfile.TemporaryDirectory() as folder:
        theirs = answers(swift_program(folder), cases)
    ours = answers(rust, cases)
    if len(theirs) != count or len(ours) != count:
        print(f"answers missing: Swift {len(theirs)}, Rust {len(ours)}, cases {count}")
        return 1
    different = [i for i in range(count) if theirs[i] != ours[i]]
    for i in different[:3]:
        print(f"case {cases[i]}\n swift {theirs[i]}\n rust  {ours[i]}")
    print(f"compared {count} cases, {len(different)} differences")
    if record and not different:
        lines = [f"{c} => {a}" for c, a in zip(cases, ours) if a and len(c) + len(a) < 2000][:record]
        (CRATE / "tests/swift.txt").write_text("\n".join(lines) + "\n")
    return 1 if different else 0


if __name__ == "__main__":
    raise SystemExit(main())
