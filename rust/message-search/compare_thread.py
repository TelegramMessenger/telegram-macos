import argparse
import random
import subprocess
from pathlib import Path

parser = argparse.ArgumentParser(description="Compare the tree of answers with the Swift code on the same inputs.")
parser.add_argument("out", type=Path, help="directory for build products")
parser.add_argument("--count", type=int, default=100_000, help="number of random inputs")
parser.add_argument("--seed", type=int, default=1)
args = parser.parse_args()
if args.count < 0:
    parser.error("--count must be non-negative")
out = args.out.resolve()
out.mkdir(parents=True, exist_ok=True)
crate = Path(__file__).resolve().parent
revision = "c0a39f1f72a5c2862e5b8dc2a0fa7d7b20ec2cc7"
source = "packages/LoomTelegramAPI/Sources/LoomTelegramAPI/TelegramPowerQueries.swift"
rng = random.Random(args.seed)

DRIVER = r'''
import Foundation
public typealias Value = String
extension String { static var null: String { "-" } }

enum TelegramPowerQueryRecords {
    static func threadTreeNode(messageId: String, parentId: String?, depth: Int, replyCount: Int, childIds: [String], message: Value) -> Value {
        "[\(messageId) \(parentId ?? "-") \(depth) \(replyCount) \(childIds.joined(separator: ",")) \(message)]"
    }
    static func threadTree(peerId: String, rootMessageId: String, root: Value, totalNodes: Int, maxDepthReached: Int, truncated: Bool, nodes: [Value]) -> Value {
        "\(nodes.joined()) \(root) \(totalNodes) \(maxDepthReached) \(truncated)"
    }
}

BUILDER

@main enum Compare {
    static func main() {
        let timed = CommandLine.arguments.dropFirst().first == "time"
        var output = ""
        while let line = readLine() {
            let head = line.split(separator: " ", omittingEmptySubsequences: false).map(String.init)
            let messages = (0 ..< Int(head[3])!).map { index -> TelegramThreadTreeBuilder.NodeInput in
                let words = readLine()!.split(separator: " ", omittingEmptySubsequences: false).map(String.init)
                return .init(messageId: words[0], replyToMessageId: words[1] == "-" ? nil : words[1],
                             timestamp: Int(words[2])!, value: String(index))
            }
            func build() -> String {
                TelegramThreadTreeBuilder.build(peerId: "peer", rootMessageId: head[0], messages: messages,
                                                maxDepth: Int(head[1])!, maxNodes: Int(head[2])!)
            }
            if timed {
                var best = UInt64.max
                for _ in 0 ..< 25 {
                    let start = DispatchTime.now().uptimeNanoseconds
                    precondition(!build().isEmpty)
                    best = min(best, DispatchTime.now().uptimeNanoseconds - start)
                }
                print(String(format: "%.1f", Double(best) / 1000))
                return
            }
            output += build() + "\n"
        }
        print(output, terminator: "")
    }
}
'''

text = subprocess.check_output(["git", "show", f"{revision}:{source}"], cwd=crate, encoding="utf-8")
builder = text[text.index("public enum TelegramThreadTreeBuilder"):]
builder = builder[: builder.index("\n}") + 2]
(out / "driver.swift").write_text(DRIVER.replace("BUILDER", builder))
subprocess.run(["swiftc", "-O", "-parse-as-library", "-o", str(out / "swift"), str(out / "driver.swift")], check=True)
subprocess.run(["cargo", "build", "--release", "-q", "-p", "telegram-message-search", "--example", "thread",
                "--target-dir", str(out / "target")], cwd=crate.parent, check=True)


def case():
    size = rng.choice([0, 1, 2, 3, 5, 10, 30, 80, 250])
    pool = [str(n) for n in range(max(1, rng.choice([size, size * 2, size // 2 + 1])))] + ["a", "A", "a:1", "a.1", "", "~", "-x"]
    unique = rng.random() < 0.7
    ids = rng.sample(pool, min(size, len(pool))) if unique else [rng.choice(pool) for _ in range(size)]
    chain = rng.random() < 0.3
    lines = []
    for index, name in enumerate(ids):
        if chain and index and rng.random() < 0.8:
            reply = ids[index - 1]
        else:
            reply = rng.choice(["-", ids[rng.randrange(len(ids))], ids[0], name, rng.choice(pool)])
        lines.append(f"{name} {reply} {rng.choice([0, 1, 2, rng.randrange(-5, 1000)])}")
    root = rng.choice(ids[:3] + ids[:1] * 3 + [rng.choice(pool)]) if ids else "0"
    depth = rng.choice([4, 4, 1, 2, 8, 9, 0, -1, 100])
    nodes = rng.choice([100, 200, 201, 1, 2, 5, 0, -3, 1000])
    return "\n".join([f"{root} {depth} {nodes} {len(lines)}", *lines]) + "\n"


def run(binary, data, *options):
    return subprocess.run([binary, *options], input=data.encode(), stdout=subprocess.PIPE, check=True).stdout


def answers(binary, data, count):
    output = run(binary, data)
    lines = output.splitlines()
    if (output and not output.endswith(b"\n")) or len(lines) != count or b"" in lines:
        raise SystemExit(f"{binary}: expected {count} complete answers, got {len(lines)} lines")
    return lines


cases = [case() for _ in range(args.count)]
data = "".join(cases)
binaries = [out / "swift", out / "target/release/examples/thread"]
swift, rust = (answers(binary, data, len(cases)) for binary in binaries)
differing = [index for index, (a, b) in enumerate(zip(swift, rust)) if a != b]
trees = sum(line.startswith(b"[") for line in swift)
print(f"seed {args.seed}: {len(cases)} inputs, {trees} with a tree, {len(differing)} differ")
for index in differing[:3]:
    print(cases[index][:400], swift[index][:200], rust[index][:200])

for name, messages, depth in [("20 messages", 20, 4), ("200 messages", 200, 8), ("2,000 messages", 2000, 8)]:
    lines = [f"m{n} {'-' if n == 0 else f'm{(n - 1) // 3}'} {n}" for n in range(messages)]
    data = "\n".join([f"m0 {depth} 200 {messages}", *lines]) + "\n"
    times = [run(binary, data, "time").decode().strip() for binary in binaries]
    print(f"{name}: swift {times[0]} us, rust {times[1]} us")
raise SystemExit(1 if differing else 0)
