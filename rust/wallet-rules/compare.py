import base64
import os
from pathlib import Path
import random
import struct
import subprocess
import sys
import tempfile

root = Path(__file__).resolve().parent
wallet = root.parents[1] / "packages/WalletUI"
harness = r'''
func answer(_ line: String) -> String {
    let fields = line.utf8.split(separator: 124, maxSplits: 2, omittingEmptySubsequences: false).map { String(decoding: $0, as: UTF8.self) }
    let n = UInt64(fields[1])!
    func flag(_ bit: Int) -> Bool { n & (1 << bit) != 0 }
    let text = fields[2].replacingOccurrences(of: "\\r", with: "\r", options: .literal).replacingOccurrences(of: "\\n", with: "\n", options: .literal)
    switch fields[0] {
    case "words": return walletRecoveryWords(text).joined(separator: "/")
    case "slug": return walletCollectibleGiftSlug(name: text) ?? ""
    case "id": return serverTransactionMessageHash(id: text) ?? ""
    case "hash": return walletNormalizedTransactionHash(text) ?? ""
    case "gate":
        var gate = WalletTonConnectInputGate()
        gate.appear(now: -0.0, delay: Double(bitPattern: n))
        return "\(gate.acceptsInputAfter.bitPattern) \(gate.allowsInput(now: 1))"
    default:
        let parts = text.split(separator: "|", maxSplits: 2, omittingEmptySubsequences: false)
        var d = Draft()
        d.amount = Int64(parts[0])!
        d.balance = flag(0) ? Int64(parts[1])! : nil
        d.comment = String(parts[2])
        d.amountSource = flag(1) ? .transferLink : .manual
        d.isCommentPublic = flag(2)
        d.isPeerMode = flag(3)
        d.isLoading = flag(4)
        d.isResolving = flag(5)
        d.isResolvingSigningAccess = flag(6)
        d.isSending = flag(7)
        d.isSelfTransfer = flag(8)
        if !flag(9) { d.sender = nil }
        d.recipientAddress = flag(10) ? (flag(11) ? "" : "other") : nil
        d.linkedPeer = .init(address: "other", peer: 3)
        d.quota = flag(12) ? .min : nil
        let comment: String
        switch walletSendFeeRequest(d)?.comment {
        case nil: comment = "-"
        case .some(.none): comment = "n"
        case .encrypted: comment = "e"
        case .plainText(let bytes): comment = String(bytes)
        }
        return "\(walletCanSend(d)) \(walletShouldSendAll(d)) \(walletSendCanOpenRecipientChat(d)) \(walletSendRecipientIsLoading(d)) \(walletSendLinkedPeer(d) != nil) \(comment)"
    }
}

if CommandLine.arguments.last == "bench" {
    for size in [12, 240] {
        let text = (1...size).reversed().map { "\($0). WORD\($0)\n" }.joined()
        let repeats = 12000 / size
        var times = [UInt64]()
        for _ in 0..<11 {
            let start = DispatchTime.now().uptimeNanoseconds
            var count = 0
            for _ in 0..<repeats {
                for word in walletRecoveryWords(text) { count += word.utf8.count }
            }
            times.append((DispatchTime.now().uptimeNanoseconds - start) / UInt64(repeats))
            precondition(count == repeats * (1...size).map { "word\($0)".utf8.count }.reduce(0,+))
        }
        print(size, "words", times.sorted()[5], "ns")
    }
} else {
    while let line = readLine() { print(answer(line)) }
}
'''

def cases():
    r = random.Random(4493)
    amounts = [-(2**63), -1, 0, 1, 2**53 + 1, 2**63 - 1]
    texts = ["", " ", "שלום", "👩‍💻", "á", "• “Á”", "a\\r\\nb", "ΣΟΣ", "\u200b", "x" * 4096]
    for v in [0., -0., float("inf"), -float("inf"), float("nan")]:
        yield f"gate|{struct.unpack('Q', struct.pack('d', v))[0]}|"
    for mark in [".", ":", ")", "[", "]", "(", ",", ";", '"', "-", "#", "/"]:
        for extra in ["\u200d", "\u0301", "\\r\\n"]:
            yield f"words|0|1{mark}{extra}ONE 2{extra}{mark}two"
    for i in range(50000):
        a = r.choice(amounts + [r.randrange(-2**63, 2**63)])
        yield f"send|{r.randrange(8192)}|{a}|{r.choice(amounts + [a])}|{r.choice(texts)}"
        raw = r.randbytes(r.choice([31, 32, 32, 33]))
        encoded = base64.b64encode(raw).decode()
        yield "hash|0|" + r.choice([encoded, "0X" + raw.hex(), raw.hex().upper(), encoded[:-1], encoded[:-2]+"X=", base64.urlsafe_b64encode(raw).decode().rstrip("=")])
        yield "id|0|" + r.choice([":ton:in:", ":nft:out:", ":ton:out:", ":nft:in:", ""]) + r.choice(["", "::", "a:ton:in:"]) + str(i) + ":0"
        yield f"slug|0|Gift {i}" + r.choice([" # ", "#", "#a", "#1#", " "]) + str(i)
        size = r.choice([1, 3, 12, 24])
        rows = [r.choice(["({0})", "{0}.", "[{0}]", "{0}: ", "{0})"]).format(j) + f"W{j}" for j in range(1, size+1)]
        r.shuffle(rows)
        rows[0] = r.choice([rows[0], rows[0], r.choice(texts[:-1]), "1 2 bad", "99999999999999999999999. big"])
        yield "words|0|" + r.choice([" ", ";", ",", "\\r\\n"]).join(rows)

def declined(line, reply):
    """A refusal agrees with Swift only for the two the crate documents; Swift answered every line, so any other one is a difference."""
    kind = line.split("|", 1)[0]
    if reply == "!CharacterBoundary":
        return kind in ("words", "slug", "id") and not line.isascii()
    if reply == "!Base64Padding":
        return kind == "hash"
    return False


def run(*args, **kwargs):
    return subprocess.run(args, cwd=root, check=True, **kwargs)

with tempfile.TemporaryDirectory() as folder:
    main = Path(folder) / "main.swift"
    tests = (wallet / "Tests/WalletRulesTests/WalletSendRulesTests.swift").read_text()
    draft = tests[tests.index("private enum Failure"):tests.index("private func draft")].replace("private ", "")
    main.write_text("\n".join(p.read_text() for p in sorted((wallet / "Sources/WalletRules").glob("*.swift"))) + "\n" + draft + harness)
    swift = Path(folder) / "wallet"
    run("swiftc", "-O", "-package-name", "WalletRules", main, "-o", swift)
    run("cargo", "build", "--release", "--example", "compare")
    rust = Path(os.environ.get("CARGO_TARGET_DIR", root.parent / "target")) / "release/examples/compare"
    if "--bench" in sys.argv:
        for app in [swift, rust]:
            run(app, "bench")
    else:
        inputs = list(cases())
        data = ("\n".join(inputs) + "\n").encode()
        def answers(app):
            return run(app, input=data, stdout=subprocess.PIPE).stdout.decode().split("\n")[:-1]
        expected, actual = answers(swift), answers(rust)
        errors = refusals = 0
        records = []
        for line, a, b in zip(inputs, expected, actual, strict=True):
            if b.startswith("!") and declined(line, b):
                refusals += 1
            elif a != b:
                if errors < 8:
                    print(repr((line, a, b))[:400])
                errors += 1
            elif len(records) < 450 and len(line) < 240:
                records.append(line + "\t" + a + "|\n")
        print(len(inputs), "cases,", refusals, "refusals,", errors, "differences")
        if errors:
            sys.exit(1)
        if "--record" in sys.argv:
            (root / "tests/swift.txt").write_text("".join(records))
