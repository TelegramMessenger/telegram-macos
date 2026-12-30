#!/usr/bin/env python3
"""Runs the last Swift-only StoryRevealModel and this crate through the same events and compares every field after each.

Requires abe8be161 in local Git history.
python3 compare.py [--cases 200000] [--seed 1] [--bench] [--record]
"""

import argparse
import os
import random
import re
import struct
import subprocess
import tempfile
from pathlib import Path

HERE = Path(__file__).resolve().parent
SOURCE = (
    "abe8be161dc45d21a405f7cf8e652b3e75714224:"
    "packages/ChatListUI/Sources/ChatListRules/StoryRevealModel.swift"
)

HARNESS = r'''
func number(_ field: Substring) -> Double { Double(bitPattern: UInt64(field, radix: 16)!) }
func bits(_ value: Double) -> String { value.isNaN ? " nan" : " " + String(value.bitPattern, radix: 16) }
let phases: [StoryRevealInput.Phase] = [.none, .mayBegin, .began, .changed, .stationary, .ended, .cancelled]
let momenta: [StoryRevealInput.Momentum] = [.none, .began, .changed, .ended]
enum Op {
    case handle(StoryRevealInput, CGFloat), scroll(CGFloat, Double), set(Bool, Bool, Double), finish(Double), advance(Double), enable(Bool), take, stop
}
func op(_ text: Substring) -> Op {
    let f = text.split(separator: " ")
    switch f[0] {
    case "h":
        return .handle(StoryRevealInput(phase: phases[Int(f[1])!], momentum: momenta[Int(f[2])!], deltaX: CGFloat(number(f[3])), deltaY: CGFloat(number(f[4])), precise: f[5] == "1", time: number(f[6])), CGFloat(number(f[7])))
    case "s": return .scroll(CGFloat(number(f[1])), number(f[2]))
    case "r": return .set(f[1] == "1", f[2] == "1", number(f[3]))
    case "f": return .finish(number(f[1]))
    case "a": return .advance(number(f[1]))
    case "e": return .enable(f[1] == "1")
    case "t": return .take
    default: return .stop
    }
}
func apply(_ model: StoryRevealModel, _ op: Op) -> String {
    switch op {
    case let .handle(input, offset): return model.handle(input, tableOffset: offset) == .consumed ? "1" : "0"
    case let .scroll(offset, time): model.tableDidScroll(offset: offset, time: time)
    case let .set(revealed, animated, time): model.setRevealed(revealed, animated: animated, time: time)
    case let .finish(time): model.finishIfPartial(time: time)
    case let .advance(time): return model.advance(to: time) ? "1" : "0"
    case let .enable(enabled): model.enabled = enabled
    case .take: return model.takeTableDelta().map { bits(Double($0)) } ?? "-"
    case .stop: model.stopGlide()
    }
    return ""
}
func state(_ m: StoryRevealModel, _ out: inout String) {
    out += bits(Double(m.fraction))
    if let s = m.spring { for v in [s.omega, Double(s.target), Double(s.from), s.velocity, s.start] { out += bits(v) } } else { out += " -" }
    if let g = m.glide { for v in [g.start, Double(g.fromFraction), Double(g.fromOffset), g.speed, g.duration] { out += bits(v) } } else { out += " -" }
    out += bits(Double(m.glideOffset))
    out += bits(Double(m.pendingTableDelta))
    out += m.caughtTarget.map { bits(Double($0)) } ?? " -"
    out += bits(m.lastTime)
    let axis = m.axis == .undecided ? 0 : (m.axis == .vertical ? 1 : 2)
    out += " \(axis) \(m.gestureDrivesHeader ? 1 : 0) \(m.samples.count)"
    switch m.presentation {
    case .revealed: out += " R"
    case .concealed: out += " C"
    case let .moving(fraction, opening, tracking): out += " M" + bits(Double(fraction)) + " \(opening ? 1 : 0) \(tracking ? 1 : 0)"
    }
}
let bench = CommandLine.arguments.contains("bench")
while let line = readLine() {
    let parts = line.split(separator: ";")
    let start = parts[0]
    let ops = parts.dropFirst().map { op($0) }
    let make = { StoryRevealModel(revealed: start.first == "1", opensAfterScroll: start.last == "1") }
    if bench {
        let reps = max(1, 100_000 / (ops.count + 1))
        var times: [Double] = []
        var total = 0.0
        for _ in 0..<15 {
            let begin = DispatchTime.now().uptimeNanoseconds
            for _ in 0..<reps {
                let model = make()
                for one in ops {
                    switch one {
                    case let .handle(input, offset): if model.handle(input, tableOffset: offset) == .consumed { total += 1 }
                    case let .advance(time): model.advance(to: time)
                    default: _ = apply(model, one)
                    }
                }
                total += Double(model.fraction)
            }
            times.append(Double(DispatchTime.now().uptimeNanoseconds - begin) / Double(reps) / 1000)
        }
        times.sort()
        if total >= 0 { print(String(format: "%.3f", times[7])) }
        continue
    }
    let model = make()
    var text = ""
    for one in ops {
        text += apply(model, one)
        state(model, &text)
        text += ";"
    }
    print(text)
}
'''


def swift_source():
    text = subprocess.check_output(["git", "show", SOURCE], cwd=HERE, encoding="utf-8")
    text = re.sub(r"\bprivate(\(set\))? ", "", text)
    return text + HARNESS


def bits(value):
    return struct.pack(">d", value).hex().lstrip("0") or "0"


def handle(phase, momentum, dx, dy, precise, time, offset):
    return f"h {phase} {momentum} {bits(dx)} {bits(dy)} {int(precise)} {bits(time)} {bits(offset)}"


def delta(rng):
    return rng.choice([0.0, 0.0, 1.0, -1.0, 3.5, -3.5, 12.0, -12.0, 40.0, -40.0, 75.0, -75.0, 200.0, -200.0,
                       rng.uniform(-30, 30), -0.0, 1e-9])


def offset(rng):
    return rng.choice([0.0, 0.0, 0.0, 0.0, -5.0, 0.5, 0.50001, 2.0, 4.0, 4.5, 60.0])


def gesture(rng, time):
    step = lambda: rng.choice([1 / 120, 1 / 60, 1 / 60, 0.03, 0.09, 0.2, 0.0])
    where = offset(rng)
    sign = rng.choice([1, 1, -1])
    if rng.random() < 0.3:
        time += step()
        yield time, handle(1, 0, 0.0, 0.0, True, time, where)
    time += step()
    yield time, handle(2, 0, 0.0 if rng.random() < 0.6 else delta(rng), 0.0 if rng.random() < 0.5 else delta(rng), True, time, where)
    for _ in range(rng.randint(0, 12)):
        time += step()
        if rng.random() < 0.15:
            sign = -sign
        if rng.random() < 0.1:
            where = offset(rng)
        yield time, handle(rng.choice([3, 3, 3, 3, 4]), 0, delta(rng) if rng.random() < 0.15 else 0.0,
                           sign * abs(delta(rng)), True, time, where)
        if rng.random() < 0.08:
            yield time, f"a {bits(time)}"
    if rng.random() < 0.9:
        time += step()
        yield time, handle(rng.choice([5, 5, 5, 6]), 0, 0.0, 0.0, True, time, where)
    if rng.random() < 0.5:
        for index in range(rng.randint(1, 8)):
            time += step()
            yield time, handle(0, 1 if index == 0 else rng.choice([2, 2, 3]), 0.0, sign * abs(delta(rng)), True, time, where)
            if rng.random() < 0.5:
                yield time, f"a {bits(time)}"


def made(count, seed):
    rng = random.Random(seed)
    for _ in range(count):
        time = rng.choice([0.0, 1.0, 1234.5])
        ops = []
        for _ in range(rng.randint(1, 7)):
            kind = rng.random()
            if kind < 0.45:
                for time, op in gesture(rng, time):
                    ops.append(op)
            elif kind < 0.65:
                for _ in range(rng.randint(1, 20)):
                    time += rng.choice([1 / 120, 1 / 60, 0.05, 0.3, 2.0])
                    ops.append(f"a {bits(time)}")
                    if rng.random() < 0.3:
                        ops.append("t")
            elif kind < 0.73:
                time += rng.choice([1 / 60, 0.2])
                ops.append(handle(0, 0, delta(rng) if rng.random() < 0.3 else 0.0, delta(rng), rng.random() < 0.4, time, offset(rng)))
            elif kind < 0.80:
                ops.append(f"s {bits(offset(rng))} {bits(time + rng.choice([0.0, 0.01]))}")
            elif kind < 0.87:
                ops.append(f"r {rng.randrange(2)} {rng.randrange(2)} {bits(time + rng.choice([0.0, 0.01, -0.5]))}")
            elif kind < 0.91:
                ops.append(f"f {bits(time + rng.choice([0.0, 0.01, -0.5]))}")
            elif kind < 0.95:
                ops.append(f"e {rng.randrange(2)}")
            else:
                ops.append(rng.choice(["t", "x"]))
        if rng.random() < 0.02:
            at = rng.randrange(len(ops))
            odd = rng.choice([float("nan"), float("inf"), -float("inf"), 1e308])
            ops.insert(at, rng.choice([handle(3, 0, 0.0, odd, True, time, 0.0), f"a {bits(odd)}", f"r 1 1 {bits(odd)}",
                                       handle(5, 0, 0.0, 0.0, True, odd, 0.0), f"s {bits(odd)} {bits(time)}"]))
        yield ";".join([f"{rng.randrange(2)}{rng.randrange(2)}"] + ops) + "\n"


def run(command, text):
    return subprocess.run(command, input=text, capture_output=True, text=True, check=True).stdout


def replies(command, cases):
    output = run(command, "".join(cases))
    if not output.endswith("\n"):
        raise SystemExit(f"{command[0]}: missing final newline in replies")
    lines = output.splitlines()
    if len(lines) != len(cases):
        raise SystemExit(f"{command[0]}: expected {len(cases)} replies, got {len(lines)}")
    for index, (case, line) in enumerate(zip(cases, lines)):
        if line.count(";") != case.count(";") or (case.count(";") and not line.endswith(";")) or any(not event.strip() for event in line.split(";")[:-1]):
            raise SystemExit(f"{command[0]}: incomplete events for sequence {index}")
    return lines


def pull():
    """A pull that opens the row, its spring, then a flick that closes it, its glide."""
    time, ops = 0.0, [handle(2, 0, 0.0, 0.0, True, 0.0, 0.0)]
    for _ in range(20):
        time += 1 / 120
        ops.append(handle(3, 0, 0.0, 3.0, True, time, 0.0))
    ops.append(handle(5, 0, 0.0, 0.0, True, time, 0.0))
    for _ in range(40):
        time += 1 / 120
        ops.append(f"a {bits(time)}")
    ops.append(handle(2, 0, 0.0, 0.0, True, time, 0.0))
    for _ in range(12):
        time += 1 / 120
        ops.append(handle(3, 0, 0.0, -8.0, True, time, 0.0))
    ops.append(handle(5, 0, 0.0, 0.0, True, time, 0.0))
    for _ in range(60):
        time += 1 / 120
        ops.append(f"a {bits(time)}")
    return ";".join(["00"] + ops) + "\n"


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--cases", type=int, default=200000)
    parser.add_argument("--seed", type=int, default=1)
    parser.add_argument("--bench", action="store_true")
    parser.add_argument("--record", action="store_true")
    options = parser.parse_args()
    if options.cases <= 0 and not options.bench:
        parser.error("--cases must be positive")
    with tempfile.TemporaryDirectory() as folder:
        source = Path(folder) / "main.swift"
        source.write_text(swift_source(), encoding="utf-8")
        swift = str(Path(folder) / "swift-reveal")
        subprocess.run(["swiftc", "-O", "-package-name", "compare", str(source), "-o", swift], check=True)
        subprocess.run(["cargo", "build", "--release", "--offline", "-p", "telegram-story-reveal",
                        "--example", "reveal_diff"], cwd=HERE, check=True)
        target = Path(os.environ.get("CARGO_TARGET_DIR", HERE.parent / "target"))
        rust = str(target / "release/examples/reveal_diff")
        if options.bench:
            one = pull()
            print(f"a pull, a flick back and their frames ({one.count(';')} events): "
                  f"Swift {run([swift, 'bench'], one).strip()} us, Rust {run([rust, 'bench'], one).strip()} us")
            return
        done, events = 0, 0
        recording = None
        for part in range(0, options.cases, 20000):
            cases = list(made(min(20000, options.cases - part), options.seed * 1000 + part))
            expected, found = replies([swift], cases), replies([rust], cases)
            if expected != found:
                first = next((i for i, (a, b) in enumerate(zip(expected, found)) if a != b), 0)
                a, b = expected[first].split(";"), found[first].split(";")
                step = next((i for i, (x, y) in enumerate(zip(a, b)) if x != y), 0)
                raise SystemExit(f"differ at event {step}: {cases[first].split(';')[step + 1]}\nSwift {a[step]}\nRust  {b[step]}")
            done += len(cases)
            events += sum(case.count(";") for case in cases)
            if options.record and part == 0:
                chosen = [(c, a) for c, a in zip(cases, expected) if len(c) < 500][:40]
                recording = "".join(f"{c.strip()}|{a}\n" for c, a in chosen)
        if options.record:
            if not recording:
                raise SystemExit("no recordable sequences")
            (HERE / "tests/swift.txt").write_text(recording, encoding="utf-8")
        print(f"{done} sequences, {events} events, 0 differences")


if __name__ == "__main__":
    main()
