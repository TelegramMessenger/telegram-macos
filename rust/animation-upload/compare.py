import hashlib
import os
import statistics
import subprocess
import sys
import tempfile
from pathlib import Path

root = Path(__file__).resolve().parent
repo = root.parents[1]
source = Path("packages/LocalAnimations/Sources/LocalAnimationsCore")
reference = "c13bc688c0684b999c87851148f2d1eb22fd30d2"


def swift_reference(name, expected):
    # The original implementation is an oracle, not another production copy.
    # A shallow/offline checkout can provide the two exact files explicitly.
    folder = os.environ.get("ANIMATION_UPLOAD_SWIFT_REFERENCE_DIR")
    if folder:
        data = (Path(folder) / name).read_bytes()
    else:
        try:
            data = subprocess.check_output(["git", "show", f"{reference}:{source / name}"], cwd=repo)
        except subprocess.CalledProcessError:
            sys.exit(f"Need original Swift from {reference}; set ANIMATION_UPLOAD_SWIFT_REFERENCE_DIR to its exact source directory")
    blob = hashlib.sha1(f"blob {len(data)}\0".encode() + data).hexdigest()
    if blob != expected:
        sys.exit(f"Wrong Swift reference for {name}: {blob}, expected {expected}")
    return data.decode("utf-8")

driver = r'''
let unicode = CommandLine.arguments.contains("--unicode")
let names = unicode ? ["e\u{301}","é","f","K","K"] : ["a","b","K","x","y"]
let hints = unicode ? ["é.tgs.gz","e\u{301}.bin","K.tgs","f.tgs\u{301}","f.tgs\u{200d}","\r\né.tgs\r\n","אב.bin","👩‍💻.tgs","e\u{600}.bin","", "f.bin", "K.tgs.gz"] : ["a.tgs.gz","b.bin","K.tgs","x.tgs\u{301}","y.tgs\u{200d}","\r\na.tgs\r\n","אב.bin","👩‍💻.tgs","x\u{600}.bin","", "y.bin", "K.tgs.gz"]
let times = [-0.0,Double.nan,Double.infinity,-Double.infinity,Double.greatestFiniteMagnitude,2,10]
let traceLogs = CommandLine.arguments.contains("--logs")
func answer(_ seed: Int) -> String {
    var state = seed
    func draw(_ n: Int) -> Int { state = (state * 1664525 + 1013904223) & 0xffffffff; return (state >> 8) % n }
    let files = names.prefix(draw(6)).map { ($0, Data([UInt8(draw(4))])) }
    let attempts = draw(5), delay = times[draw(times.count)], fail = draw(16)
    var trace = "", scans = 0, sent: Data?, wait = 0, serial = 0
    var initial: [RemoteAnimationsPostedDocument] = []
    for _ in 0..<draw(7) {
        let id = Int32(draw(22)+1), hint = hints[draw(hints.count)], caption = hints[draw(hints.count)]
        let size = Int64(draw(3)), byte = draw(6)
        initial.append(.init(messageId: id, fileName: hint, caption: caption, size: size, data: {
            trace += "d\(id),"
            return byte == 5 && scans == 1 ? nil : Data([UInt8(byte % 5)])
        }))
    }
    let plan = RemoteAnimationsUploadPlan(files: files, confirmAttempts: attempts, confirmInterval: delay, postDelay: 2, send: { name, bytes in
        trace += "s" + name
        serial += 1
        wait = draw(4)
        sent = draw(5) == 1 ? Data([99]) : bytes
        return [RemoteAnimationsSendResult.left,.failed,.timedOut][draw(3)]
    }, scan: { from in
        scans += 1
        trace += "r\(from),"
        if scans == fail { return nil }
        if scans == 1 || from < 100 {
            var docs = initial
            if let data = sent {
                if wait > 0 { wait -= 1 }
                else {
                    let id = Int32(30+serial)
                    docs.append(.init(messageId: id,fileName: nil,caption: "",size: 1,data: { trace += "d\(id),"; return data }))
                }
            }
            return .init(messageIds: docs.map(\.messageId), documents: docs)
        }
        return .init(messageIds: [], documents: [])
    }, sleep: { trace += "w\($0.bitPattern)," }, log: { if traceLogs { trace += "l\($0)," } })
    let o = plan.run()
    let posted = names.map { String(o.posted[$0] ?? 0) }.joined(separator: ",")
    return "\(trace)|\(posted)|\(o.unconfirmed.joined())|\(o.mismatched.joined())|\(o.postsMade)\(o.stoppedEarly)\(o.historyReadable)"
}
if CommandLine.arguments.count == 2 && !traceLogs && !unicode {
    let n = Int(CommandLine.arguments[1])!, runs = 4000 / n
    let files = (0..<n).map { (name: String($0), bytes: Data(String(format: "%064d", $0).utf8)) }
    let start = DispatchTime.now().uptimeNanoseconds
    var total = 0
    for _ in 0..<runs {
        let plan = RemoteAnimationsUploadPlan(files: files, send: { _,_ in fatalError() }, scan: { from in
            let docs: [RemoteAnimationsPostedDocument] = (Int(from)..<max(Int(from), min(Int(from)+100,n))).map { i in
                .init(messageId: Int32(i+1), fileName: nil, caption: "", size: 64, data: { files[i].bytes })
            }
            return .init(messageIds: docs.map(\.messageId),documents: docs)
        }, sleep: { _ in }, log: { _ in })
        total += plan.run().posted.count
    }
    print(Double(DispatchTime.now().uptimeNanoseconds - start) / Double(runs), total)
} else { for seed in 0..<200000 { print(answer(seed)) } }
'''

with tempfile.TemporaryDirectory() as tmp:
    main = Path(tmp) / "main.swift"
    cache = swift_reference("RemoteAnimationsCache.swift", "6db3098d7a422ceae2a2c5d401b2680b0ddf2db3")
    start = cache.index("public func remoteResourceKey(")
    main.write_text(swift_reference("RemoteAnimationsUploadPlan.swift", "e734014d47d54982f78d1e9d2f7c438714df35f9") + "\n" + cache[start:cache.index("\n}", start)+2] + driver)
    swift = Path(tmp) / "swift"
    subprocess.run(["swiftc", "-DDEBUG", "-O", main, "-o", swift], check=True)
    subprocess.run(["cargo", "build", "--release", "--example", "compare"], cwd=root, check=True)
    rust = Path(os.environ.get("CARGO_TARGET_DIR", root.parent / "target")) / "release/examples/compare"
    if "--bench" in sys.argv:
        for n in ["16", "1000"]:
            times, sums = [[], []], set()
            for _ in range(9):
                for binary, samples in zip([swift, rust], times):
                    ns, total = subprocess.check_output([binary, n]).split()
                    samples.append(float(ns))
                    sums.add(total)
            assert sums == {b"4000"}
            print(n, "Swift, Rust ns (min, median)", [(min(t), statistics.median(t)) for t in times])
    else:
        args = [arg for arg in ("--logs", "--unicode") if arg in sys.argv]
        if args and "--record" in sys.argv:
            sys.exit("Do not record extended modes into the original Swift trace corpus")
        expected, actual = [subprocess.check_output([exe, *args]).splitlines() for exe in [swift, rust]]
        if len(expected) != 200000 or len(actual) != 200000:
            sys.exit(f"expected 200000 replies each, got Swift {len(expected)} and Rust {len(actual)}")
        errors = [i for i, (a, b) in enumerate(zip(expected, actual)) if a != b]
        print(len(expected), "cases,", len(errors), "differences")
        for i in errors[:3]:
            print(i, expected[i], actual[i])
        if errors:
            sys.exit(1)
        if "--record" in sys.argv:
            (root / "tests/swift.txt").write_bytes(b"".join(str(i).encode() + b" " + expected[i] + b"\n" for i in [27980, 175020, *range(1000, 200000, 500)]))
