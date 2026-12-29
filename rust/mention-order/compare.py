import argparse
import os
import random
import shlex
import subprocess
import tempfile
from pathlib import Path

crate = Path(__file__).resolve().parent
revision = "9941a72872546e01c96b4ba5c62f005a00a4506c"

types = r'''
import Foundation
typealias PeerId = Int64
extension Int64 { var isAnonymousSavedMessages: Bool { self == -1 } }
enum L { enum chatList { static let authorHidden = "Hidden" }; enum peer { static let deletedUser = "Deleted" } }
struct Bot { let inlinePlaceholder: String? }
class Peer {
    let slot: Int, id: PeerId, title: String, fallback: String?, addressName: String?, match: Bool
    var indexName: Peer { self }
    func matchesByTokens(_ query: String) -> Bool { match }
    var displayTitle: String { PeerDisplayRule.title(self, other: { $0.fallback }) }
    init(_ slot: Int, _ id: PeerId, _ title: String, _ fallback: String?, _ username: String?, _ match: Bool) {
        (self.slot, self.id, self.title, self.fallback, addressName, self.match) = (slot, id, title, fallback, username, match)
    }
}
final class TelegramGroup: Peer {}
final class TelegramChannel: Peer {}
final class TelegramCommunity: Peer {}
final class TelegramUser: Peer {
    var firstName: String?, lastName: String?, phone: String?, botInfo: Bot?
}
'''

driver = r'''
func text(_ s: Substring) -> String? {
    switch s { case "-": return nil; case "~": return ""; case "CR": return "\r"; case "CRLF": return "\r\n"; default: return String(s) }
}
func answer(_ line: String) -> String {
    var fields = line.split(separator: " ").makeIterator()
    func next() -> Substring { fields.next()! }
    let query = text(next())!, flags = Int(next())!, count = Int(next())!
    func on(_ bit: Int) -> Bool { flags & (1 << bit) != 0 }
    let authors = (0..<Int(next())!).map { _ in Int64(next())! }
    var peers: [Peer] = [], scores: [Double] = []
    for i in 0..<Int(next())! {
        let id = Int64(next())!, kind = next(), a = text(next()), b = text(next()), phone = text(next()), username = text(next()), match = next() == "1"
        scores.append(Double(next())!)
        if kind == "u" || kind == "b" {
            let p = TelegramUser(i, id, "", nil, username, match)
            (p.firstName, p.lastName, p.phone) = (a, b, phone)
            if kind == "b" { p.botInfo = Bot(inlinePlaceholder: "") }
            peers.append(p)
        } else { peers.append(TelegramGroup(i, id, a ?? "", b, username, match)) }
    }
    let me = peers[0], members = Array(peers[2..<(count+2)]), chats = Array(peers.dropFirst(count+2))
    let order = ComposerSuggestions.ordered(members, latestAuthors: authors, first: on(0) ? me.id : nil, title: { $0.displayTitle })
    let recent = Array(zip(chats, scores.dropFirst(count+2)))
    let normal = ComposerSuggestions.mentions(members: members, recentBots: recent, pairedBot: on(1) ? peers[1] : nil, query: query, account: me.id, isChannel: on(2), title: PeerDisplayRule.raw)
    let search = ComposerSuggestions.searchedMentions(members: members, chats: chats, account: on(6) ? me : nil, query: query, includesNameless: on(3), includesInlineBots: on(4), excluded: on(5) ? me.id : nil, isDeleted: { $0.displayTitle == L.peer.deletedUser })
    let words = peers.compactMap(\.addressName)
    let tags = ComposerSuggestions.hashtags(words, query: query).joined(separator: ",").utf8.map(String.init)
    let commands = ComposerSuggestions.commands(Array(words.indices), query: query, text: { words[$0] }).map(String.init)
    let titles = peers.map { ($0.displayTitle + "|" + PeerDisplayRule.raw($0)).replacingOccurrences(of: "\r\n", with: "CRLF") }
    let lists = [order, normal, search].map { $0.map { String($0.slot) } }
    return (lists + [tags, commands, titles]).map { $0.joined(separator: ",") }.joined(separator: "/")
}
while let line = readLine() { print(answer(line)) }
'''

speed = r'''
@inline(never) func order(_ members: [Peer], _ authors: [PeerId]) -> [Peer] {
    ComposerSuggestions.ordered(members, latestAuthors: authors, first: nil, title: { $0.displayTitle })
}
let authors = (0..<100).map { Int64($0*7%16) }
for count in [64, 200, 2000] {
    let members: [Peer] = (0..<count).map { i in
        let p = TelegramUser(i, Int64(i), "", nil, nil, false)
        p.firstName = "Person" + String(i*137%count)
        p.lastName = "Smith"
        return p
    }
    let runs = 20000/count
    var times: [UInt64] = [], checksum = 0
    for _ in 0..<7 {
        let start = DispatchTime.now().uptimeNanoseconds
        for _ in 0..<runs { checksum += order(members, authors)[count/2].slot }
        times.append((DispatchTime.now().uptimeNanoseconds-start)/UInt64(runs))
    }
    print("Swift", count, times.sorted(), "ns", checksum)
}
'''

def original(path):
    try:
        return subprocess.check_output(["git", "show", f"{revision}:packages/{path}"], cwd=crate,
                                       env=dict(os.environ, GIT_NO_LAZY_FETCH="1"), encoding="utf-8")
    except (OSError, subprocess.CalledProcessError) as error:
        raise SystemExit(f"The Swift reference needs {path} at {revision} in local Git history") from error

def source():
    rules = "ChatCore/Sources/ChatMessageRules"
    files = ["TelegramUtils/Sources/PeerDisplayName/PeerDisplayName.swift",
             f"{rules}/PairedInlineBotMention.swift", f"{rules}/ComposerSuggestions.swift"]
    return types + "\n".join(line for path in files for line in original(path).splitlines()
                             if not line.startswith("import ")).replace("public ", "").replace("package ", "") + "\n"

def case(r, size):
    pick = r.choice
    names = ["-", "~", "A", "A", "Alice", "Zoë", "Å", "أمل", "אור", "张", "한", "👩‍💻", "a‍", "q́", "CRLF", "Deleted", "🇵🇱", "Ă", "ذ", "क"]
    words = ["~", "CR", "CRLF", "a", "AL", "alice", "Al", "bot", "BOT", "Bob"]
    authors = [r.randrange(-1, 8) for _ in range(r.randrange(10))]
    n = 2 + size + r.randrange(5)
    fields = [pick(words), r.randrange(128), size, len(authors), *authors, n]
    for _ in range(n):
        fields.extend([r.randrange(-1, 8) if r.randrange(16) else pick([-(2**63), 2**63-1]), pick("uubg"), pick(names), pick(names), pick(["-", "~", "123"]),
                       pick(words + ["-", "-"]), r.randrange(2), pick(["0.14", "0.139", "1", "nan", "-0.0", "inf", "-inf"])])
    return " ".join(map(str, fields))

def run():
    parser = argparse.ArgumentParser()
    parser.add_argument("--cases", type=int, default=200000)
    parser.add_argument("--seed", type=int, default=1)
    parser.add_argument("--record", type=Path)
    parser.add_argument("--speed", action="store_true")
    args = parser.parse_args()
    rng = random.Random(args.seed)
    runner = shlex.split(os.environ.get("RUNNER", ""))
    with tempfile.TemporaryDirectory() as tmp:
        out = Path(tmp)
        (out / "main.swift").write_text(source() + (speed if args.speed else driver))
        subprocess.run(["swiftc", "-O", out / "main.swift", "-o", out / "swift"], check=True)
        example = "speed" if args.speed else "compare"
        subprocess.run(["cargo", "build", "--release", "--offline", "--locked", "--example", example, "--target-dir", out], cwd=crate, check=True)
        programs = [out / "swift", out / "release/examples" / example]
        if args.speed:
            for p in programs:
                subprocess.run([*runner, p], check=True)
            return
        different, recorded = 0, []
        for start in range(0, args.cases, 10000):
            lines = [case(rng, 10000 if i == 500 else rng.randrange(12)) for i in range(start, min(start+10000, args.cases))]
            data = ("\n".join(lines)+"\n").encode()
            swift, rust = [subprocess.check_output([*runner, p], input=data).decode().splitlines() for p in programs]
            for line, expected, actual in zip(lines, swift, rust, strict=True):
                if expected != actual:
                    if different < 3:
                        print(line[:500], expected[:200], actual[:200])
                    different += 1
                if len(recorded) < 400:
                    recorded.append(f"{line} => {expected}\n")
        print(f"{args.cases} cases, {different} different")
        if different:
            raise SystemExit(1)
        if args.record:
            args.record.write_text("".join(recorded))

if __name__ == "__main__":
    run()
