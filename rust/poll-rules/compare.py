#!/usr/bin/env python3
"""Compare poll rules with the last Swift implementation. Requires Git history through abe8be161.

compare.py OUT [--count N] [--seed N] [--record] [--time]
"""
import argparse
import os
import random
import subprocess
from pathlib import Path

parser = argparse.ArgumentParser()
parser.add_argument("out", type=Path)
parser.add_argument("--count", type=int, default=200_000)
parser.add_argument("--seed", type=int, default=1)
parser.add_argument("--record", action="store_true", help="write tests/swift.txt")
parser.add_argument("--time", action="store_true", help="only time the rules, Swift and Rust in turns")
args = parser.parse_args()
crate = Path(__file__).resolve().parent
revision = "abe8be161dc45d21a405f7cf8e652b3e75714224"
out = args.out.resolve()
out.mkdir(parents=True, exist_ok=True)

POSTBOX = """
public struct PeerId: Hashable { public let id: Int; public init(_ id: Int) { self.id = id } }
public struct MediaId { public let namespace: Int32; public let id: Int64; public init(namespace: Int32, id: Int64) { (self.namespace, self.id) = (namespace, id) } }
"""
CORE = """
import Foundation
import Postbox
public enum Namespaces { public enum Media { public static let CloudPoll: Int32 = 1 } }
public struct TelegramMediaPollOption {
    public let text: String, opaqueIdentifier: Data
    public init(text: String, opaqueIdentifier: Data) { (self.text, self.opaqueIdentifier) = (text, opaqueIdentifier) }
}
public struct TelegramMediaPollOptionVoters {
    public let selected: Bool, opaqueIdentifier: Data, count: Int32?, isCorrect: Bool, recentVoters: [PeerId]
    public init(selected: Bool, opaqueIdentifier: Data, count: Int32?, isCorrect: Bool, recentVoters: [PeerId]) {
        (self.selected, self.opaqueIdentifier, self.count, self.isCorrect, self.recentVoters) = (selected, opaqueIdentifier, count, isCorrect, recentVoters)
    }
}
public struct TelegramMediaPollResults {
    public struct Solution {}
    public let voters: [TelegramMediaPollOptionVoters]?, totalVoters: Int32?, solution: Solution?
    public init(voters: [TelegramMediaPollOptionVoters]?, totalVoters: Int32?, solution: Solution?) { (self.voters, self.totalVoters, self.solution) = (voters, totalVoters, solution) }
}
public struct TelegramMediaPoll {
    public enum Kind { case poll(multipleAnswers: Bool), quiz(multipleAnswers: Bool) }
    public enum Publicity { case anonymous, `public` }
    public let pollId: MediaId, publicity: Publicity, kind: Kind, options: [TelegramMediaPollOption], results: TelegramMediaPollResults
    public let isClosed: Bool, deadlineTimeout: Int32?, openAnswers: Bool, shuffleAnswers: Bool, hideResultsUntilClose: Bool
    public init(pollId: MediaId, publicity: Publicity, kind: Kind, options: [TelegramMediaPollOption], results: TelegramMediaPollResults,
                isClosed: Bool, deadlineTimeout: Int32?, openAnswers: Bool, shuffleAnswers: Bool, hideResultsUntilClose: Bool) {
        (self.pollId, self.publicity, self.kind, self.options, self.results) = (pollId, publicity, kind, options, results)
        (self.isClosed, self.deadlineTimeout, self.openAnswers, self.shuffleAnswers, self.hideResultsUntilClose) = (isClosed, deadlineTimeout, openAnswers, shuffleAnswers, hideResultsUntilClose)
    }
}
"""
DRIVER = r"""
import ChatPollRules
import Foundation
import FoundationUtils
import Postbox
import TelegramCore

func list(_ word: Substring) -> [Substring] { word == "-" ? [] : word.split(separator: ",") }
func bytes(_ word: Substring) -> Data { Data(word.utf8) }
func ids(_ list: [Data]) -> String { list.map { String(decoding: $0, as: UTF8.self) }.joined(separator: "+") }
func flag(_ value: Bool) -> String { value ? "1" : "0" }
func tap(_ tap: ChatPollRules.Tap) -> String {
    switch tap {
    case .none: return "n"
    case let .pick(list): return "p" + ids(list)
    case let .send(list): return "s" + ids(list)
    case .wait: return "w"
    case let .results(id): return "r" + (id.map { ids([$0]) } ?? "-")
    }
}

func answer(_ option: ChatPollRules.Option) -> String {
    var parts: [String] = [ids([option.id])]
    parts.append(option.percent.map { String($0) } ?? "-")
    parts.append(option.share.map { String($0.bitPattern) } ?? "-")
    parts.append(String(option.voteCount))
    parts.append(flag(option.isSelected))
    parts.append(option.isCorrect.map(flag) ?? "-")
    parts.append(flag(option.isPicked))
    parts.append(option.mark?.rawValue ?? "-")
    parts.append(option.recentVoters.first.map { String($0.id) } ?? "-")
    return parts.joined(separator: ":")
}

while let line = readLine() {
    let words = line.split(separator: " ")
    if words[0] == "percent" {
        print(countNicePercent(votes: list(words[2]).map { Int($0)! }, total: Int(words[1])!).map(String.init).joined(separator: ","))
        continue
    }
    let flags = words[0].map { $0 == "1" }
    let options = list(words[5]).map { TelegramMediaPollOption(text: "", opaqueIdentifier: bytes($0)) }
    let voters = list(words[6]).enumerated().map { place, voter -> TelegramMediaPollOptionVoters in
        let part = voter.split(separator: ":")
        return .init(selected: part[2] == "1", opaqueIdentifier: bytes(part[0]), count: Int32(part[1]), isCorrect: part[3] == "1", recentVoters: [PeerId(place)])
    }
    let poll = TelegramMediaPoll(pollId: MediaId(namespace: flags[7] ? 1 : 0, id: Int64(words[1])!), publicity: flags[3] ? .public : .anonymous,
                                 kind: flags[0] ? .quiz(multipleAnswers: flags[1]) : .poll(multipleAnswers: flags[1]), options: options,
                                 results: .init(voters: voters.isEmpty ? nil : voters, totalVoters: Int32(words[2]), solution: nil),
                                 isClosed: flags[2], deadlineTimeout: Int32(words[3]), openAnswers: flags[6], shuffleAnswers: flags[5], hideResultsUntilClose: flags[4])
    if CommandLine.arguments.contains("time") {
        var sum = 0
        let taken = ContinuousClock().measure {
            for _ in 0 ..< 20_000 {
                sum &+= ChatPollRules(poll, vote: .init(picked: [], isSending: false)).options.count
            }
        }
        precondition(sum == 20_000 * options.count)
        print(String(format: "%.2f us", (Double(taken.components.seconds) + Double(taken.components.attoseconds) / 1e18) * 1e6 / 20_000))
        continue
    }
    let rules = ChatPollRules(poll, vote: .init(picked: list(words[7]).map(bytes), isSending: flags[8]), isPending: flags[9], isBotQuiz: flags[10])
    var parts: [String] = [rules.options.map(answer).joined(separator: ",")]
    parts.append(flag(rules.isVoted))
    parts.append(flag(rules.hidesResults))
    parts.append(flag(rules.hasSelected))
    parts.append(flag(rules.hasSelected || poll.isClosed))
    parts.append(flag(rules.showsTimeLeft))
    parts.append(rules.closes(sent: Int32(words[4])!).map { String($0) } ?? "-")
    parts.append(flag(rules.takesOptions(limit: Int(words[9])!)))
    parts.append(flag(rules.isButtonEnabled))
    parts.append(tap(rules.button))
    parts.append(tap(rules.tap(bytes(words[8]))))
    print(parts.joined(separator: " "))
}
"""


def reference(path):
    source = out / Path(path).name
    try:
        contents = subprocess.check_output(["git", "show", f"{revision}:packages/{path}"], cwd=crate)
    except subprocess.CalledProcessError:
        raise SystemExit(f"The Swift reference needs Git history through {revision}")
    source.write_bytes(contents)
    return source


def build_swift():
    for name, text in (("Postbox", POSTBOX), ("TelegramCore", CORE), ("main", DRIVER)):
        (out / f"{name}.swift").write_text(text)
    flags = ["-O", "-wmo", "-module-cache-path", out / "modules", "-I", out]
    swiftc = os.environ.get("SWIFTC", "swiftc")
    modules = {"Postbox": out / "Postbox.swift", "TelegramCore": out / "TelegramCore.swift",
               "FoundationUtils": reference("FoundationUtils/Sources/FoundationUtils/PercentCounter.swift"),
               "ChatPollRules": reference("ChatUI/Sources/ChatPollRules/ChatPollRules.swift")}
    for name, source in modules.items():
        subprocess.run([swiftc, *flags, "-parse-as-library", "-module-name", name, "-emit-module", "-emit-module-path", out / f"{name}.swiftmodule",
                        "-emit-object", "-o", out / f"{name}.o", source], check=True, cwd=out)
    program = out / "swift-reference"
    subprocess.run([swiftc, *flags, out / "main.swift", *[out / f"{name}.o" for name in modules], "-o", program], check=True, cwd=out)
    return program


def build_rust():
    env = dict(os.environ, CARGO_TARGET_DIR=str(out / "target"), RUSTFLAGS="-C overflow-checks=on")
    subprocess.run(["cargo", "build", "--release", "--offline", "--manifest-path", crate / "Cargo.toml", "--example", "compare"], env=env, check=True)
    return out / "target/release/examples/compare"


rng = random.Random(args.seed)
EDGES = [0, 1, 2, 3, 5, 7, 99, 100, 101, 671_089, 671_121, 677_900, 2**31 - 1]


def amount():
    return rng.choice(EDGES) if rng.random() < 0.3 else rng.randrange(-3 if rng.random() < 0.05 else 0, rng.choice([4, 30, 1000, 10**7]))


def joined(items):
    return ",".join(map(str, items)) or "-"


def percent():
    votes = [amount() for _ in range(rng.choice([0, 1, 2, 3, 4, 6, 10, 12, 32, 120]))]
    total = sum(v for v in votes if v > 0) if rng.random() < 0.6 else amount()
    return f"percent {min(total, 2**31 - 1)} {joined(votes)}"


def poll():
    flags = "".join("1" if rng.random() < p else "0" for p in (0.3, 0.3, 0.3, 0.5, 0.2, 0.4, 0.3, 0.9, 0.1, 0.1, 0.1))
    names = [f"o{i}" for i in range(rng.choice([0, 1, 2, 3, 4, 5, 10, 32]))]
    if names and rng.random() < 0.05:
        names.append(rng.choice(names))
    chosen = rng.random() < 0.5
    voters = []
    for name in names + ([rng.choice(names + ["x"])] if rng.random() < 0.08 else []):
        if rng.random() < 0.93:
            count = "n" if rng.random() < 0.1 else rng.choice([0, 0, 1, 1, 2, 3, amount()])
            voters.append(f"{name}:{count}:{int(chosen and rng.random() < 0.25)}:{int(rng.random() < 0.25)}")
    if rng.random() < 0.1:
        voters = []
    counted = sum(int(v.split(":")[1]) for v in voters if v.split(":")[1].isdigit())
    total = rng.choice(["-", "0", amount(), min(counted, 2**31 - 1), min(counted, 2**31 - 1)])
    picked = [rng.choice(names + ["x"]) for _ in range(rng.choice([0, 0, 1, 2, 3]))] if names else []
    poll_id = rng.choice([0, 1, -1, -2**63, 2**63 - 1, rng.randrange(-2**63, 2**63)])
    timeout = rng.choice(["-", "-", 0, 30, -5, 2**31 - 1])
    sent = rng.choice([0, 1_700_000_000, 2**31 - 1, -2**31])
    return " ".join(map(str, [flags, poll_id, total, timeout, sent, joined(names), joined(voters), joined(picked), rng.choice(names + ["x"]), rng.choice([0, 3, 10, 32])]))


def timed_cases():
    lines = []
    for count, flags in ((3, "00100001000"), (10, "10100101000"), (32, "01100101000")):
        names = [f"o{i}" for i in range(count)]
        voters = [f"{name}:{i * 7 + 3}:{int(i == 1)}:{int(i == 0)}" for i, name in enumerate(names)]
        total = sum(i * 7 + 3 for i in range(count))
        lines.append(f"{flags} 123456789 {total} - 0 {joined(names)} {joined(voters)} - o0 32")
    return lines


def run(program, lines, *words):
    output = subprocess.run([program, *words], input="".join(line + "\n" for line in lines), capture_output=True, text=True, check=True).stdout
    if output and not output.endswith("\n"):
        raise SystemExit(f"{program.name}: incomplete last answer")
    answers = output.splitlines()
    if len(answers) != len(lines):
        raise SystemExit(f"{program.name}: expected {len(lines)} answers, got {len(answers)}")
    return answers


def compare(lines):
    expected = run(swift, lines)
    differences = [(a, x, y) for a, x, y in zip(lines, expected, run(rust, lines)) if x != y]
    for a, x, y in differences[:5]:
        print(f"{a}\n  swift {x}\n  rust  {y}")
    print(f"{len(lines)} inputs, {len(differences)} differences")
    if differences:
        raise SystemExit(1)
    return expected


swift = build_swift()
rust = build_rust()
if args.record:
    lines = [percent() for _ in range(60)] + [poll() for _ in range(140)]
    recorded = [line for line in lines if len(line) < 500]
    answers = compare(recorded)
if args.time:
    for turn in range(3):
        for name, program in (("swift", swift), ("rust", rust)):
            print(f"{name} (3, 10, 32 answers): {', '.join(run(program, timed_cases(), 'time'))}")
else:
    compare([percent() if i % 4 == 0 else poll() for i in range(args.count)])
if args.record:
    (crate / "tests/swift.txt").write_text("".join(f"{a}\t{b}\n" for a, b in zip(recorded, answers)))
