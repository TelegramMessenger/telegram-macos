import os
import random
import shlex
import statistics
import subprocess
import sys
import tempfile
from pathlib import Path

here = Path(__file__).resolve().parent
packages = here.parents[1] / "packages"
core = packages / "LoomPlugins/Sources/LoomPluginsCore"

def part(file, start, end=None):
    path = core / ("Plugin" + file + ".swift")
    if file == "UpdateSource":
        reference = "0afd1f9b01:" + str(path.relative_to(packages.parent))
        text = subprocess.check_output(["git", "show", reference], cwd=here, text=True)
    else:
        text = path.read_text()
    return text[text.index(start):text.index(end) if end else None].replace("package ", "") + "\n"

effects = (packages / "LoomCompilerXPC/Sources/LoomCompilerXPC/LoomSandboxEffects.swift").read_text()
source = """
import Foundation
enum ActionOp { case timer, animate(Int,[ActionOp]), ifElse(Int,[ActionOp],[ActionOp]), other }
struct Document { let nodes, exprs, actions, sources, state: Range<Int> }
enum LoomPluginError: Error { case denied(String), budget(String) }
typealias LoomRecord = [String: Value]
enum Value {
    case double(Double), record(LoomRecord), list([Value]), string(String)
    var asDouble: Double? { if case let .double(n) = self { return n }; return nil }
    var asString: String? { if case let .string(s) = self { return s }; return nil }
}
enum LoomAssetArchivePayload { static let maximumSourceBytes = 131072, maximumInputBytes = 16777216 }
struct ModelPreviewLimits { static let plugin = ModelPreviewLimits(); let maxAnimationClips = 64 }
enum LoomSandboxEffects {
""" + effects[effects.index("public static let particleSymbols"):effects.index("static var particleMaximums")] + "}\n"
source += part("Links", "package enum LoomPluginLinks", "    package static func validatedExternalURL") + "}\n"
source += part("Payments", "public struct LoomPluginInvoice", "public struct LoomPluginPaymentRequest")
source += part("Payments", "public enum LoomPluginPaymentRefusal", "package static func check(") + "}\n"
source += part("Context", "extension String", "public enum LoomPluginContext")
source += part("UpdateSource", "public struct LoomPluginUpdateSource")
source += part("Limits", "public struct LoomPluginBudget", "public static func engine")
source += part("Limits", "public func overrun", "func admit").replace("public func", "func") + "}\n"
source += part("Limits", "enum LoomPluginLimits")
source += part("OverlayProfile", "public enum LoomPluginOverlayTarget", "static let clearedProps")
source += part("OverlayProfile", "private static func load").replace("private static func load", "static func load")
source += "enum Rules {\n" + part("DocumentRules", "private static func safe").replace("private static", "static")
source += r'''
if CommandLine.arguments.count > 1 {
    let n = Int(CommandLine.arguments[1])!, rounds = 65536 / n
    let links = (0..<n).map { "https://t.me/invoice/order_\($0)" }
    var bytes = 0
    let start = DispatchTime.now().uptimeNanoseconds
    for _ in 0..<rounds { for link in links { bytes += LoomPluginPayments.slug(link)!.utf8.count } }
    print((DispatchTime.now().uptimeNanoseconds - start) / UInt64(rounds), bytes)
    exit(0)
}
while let line = readLine() {
    let v = line.components(separatedBy: "|")
    func yes(_ i: Int) -> Bool { v[i] == "1" }
    func count(_ i: Int) -> Range<Int> { 0..<Int(v[i])! }
    func number(_ i: Int) -> Value { .double(Double(v[i])!) }
    switch v[0] {
    case "invoice":
        let item = LoomPluginInvoice(botID: Int64(v[1])!, currency: v[2], amount: Int64(v[3])!, recurring: yes(4))
        print(LoomPluginPayments.verify(yes(5) ? item : nil, declaredBotID: Int64(v[6]))?.rawValue ?? "ok")
    case "slug": print(LoomPluginPayments.slug(v[1]) ?? "-")
    case "target": print(LoomPluginOverlayTarget(v[1]) != nil)
    case "source":
        let source = LoomPluginUpdateSource(repository: v[1], path: v[2])
        print(source.isValid, source.releaseAsset(v[3]) != nil)
    case "load":
        var fields: LoomRecord = ["birthRate": number(1), "lifetime": number(2), "lifetimeRange": number(3)]
        if yes(5) { fields["cells"] = .list([.record(["lifetime": number(4)]), .record([:])]) }
        do { print(try LoomPluginOverlayProfile.load(fields, inherited: nil).bitPattern) } catch { print("-") }
    case "text":
        let text = String(repeating: v[1].replacingOccurrences(of: "~", with: "\r\n"), count: Int(v[2])!)
        print(text.truncatedUTF8(256).utf8.count, text.prefix(1024).utf8.count)
    case "ops":
        let inner = [ActionOp](repeating: yes(2) ? .timer : .other, count: Int(v[1])!)
        print(Rules.safe([.ifElse(0, [], [.animate(0, inner)])], background: yes(3)))
    default:
        let doc = Document(nodes: count(2), exprs: count(3), actions: count(4), sources: count(5), state: count(6))
        let budget = Int(v[1])! < 8 ? LoomPluginBudget.initial : .doubled
        print(budget.overrun(doc) ?? "-")
    }
}
'''

rng = random.Random(4493)
pick = rng.choice
def case(i):
    bot = pick([0, -7, 7, 2**63-1, -2**63])
    odd = pick(["", ".", "..", "a/", "a.git", "a-b", "a_b", "א", "👩‍💻", "é", "a"*101])
    name = f"order_{i}"
    url = "https://github.com/"
    def rate(maximum):
        return pick(["NaN", "inf", "-inf", "-0.0", maximum, maximum+1, 0, rng.uniform(-maximum, maximum), rng.random()])
    match i % 8:
        case 0: return "invoice", bot, pick(["USD", "XTR", "XTR", "XTR", "XTŔ"]), pick([0, -1, 1, 2**63-1, -2**63, rng.randrange(1,2**63)]), i//8%2, int(i%40 != 0), pick([bot, bot, 0, 7, "nil"])
        case 1: return "slug", pick(["t.me/$", "HTTPS://T.ME/invoice/", "telegram.dog/invoice/", "tg://invoice?slug=", "tg://invoice?x=", "https://a@t.me/$", ""]) + pick([name, "", "a"*128, "a"*129, name+"?", name+"#x", name+"&x=y", "a"*260])
        case 2: return "target", pick(["window", "chat", "screen:"+odd, "screen:"+name, "screen:"+"a"*100])
        case 3: return "source", url+pick(["a/b", "a/b", "a/"+odd, odd+"/b"]), pick([odd, "a/b", "a/"*8+"b"]), url+pick(["A/B", "a/b", "a/c"])+"/releases/download/"+pick([odd, name])+"/a.loomplugin"
        case 4: return "load", rate(60), rate(12), rate(4), rate(12), i//8%2
        case 5: return "text", pick(["a", "א", "👩‍💻", "é", "~", "x~y", odd]), pick([0, 255, 256, 257, 1024, 1025])
        case 6: return "ops", pick([0, 1, 127, 128, 129, 512]), i//8%2, i//16%2
        case _: return "budget", pick([7, 8, 9]), *(pick([0, n, n+1, n*2, n*2+1, rng.randrange(n*3)]) for n in [1024,4096,512,32,256])

with tempfile.TemporaryDirectory() as tmp:
    swift = Path(tmp) / "main.swift"
    swift.write_text(source)
    subprocess.run(["swiftc", "-O", swift, "-o", swift.with_suffix("")], check=True)
    subprocess.run(["cargo", "build", "--release", "--example", "compare"], cwd=here, check=True)
    programs = [swift.with_suffix(""), Path(os.environ.get("CARGO_TARGET_DIR", here.parent/"target"))/"release/examples/compare"]
    def run(program, args=(), data=None):
        return subprocess.check_output([*shlex.split(os.getenv("RUNNER", "")), program, *args], input=data, text=True).splitlines()
    if "--bench" in sys.argv:
        for n in ["1", "256"]:
            pairs = [[list(map(int, run(p, [n])[0].split())) for p in programs] for _ in range(7)]
            assert all(a[1] == b[1] > 0 for a,b in pairs)
            for label, results in zip(["Swift", "Rust"], zip(*pairs)):
                times = [r[0] for r in results]
                print(n, label, "ns min median max", min(times), statistics.median(times), max(times))
    else:
        cases = ["|".join(map(str, case(i))) for i in range(400 if "--sample" in sys.argv else 200000)]
        data = "\n".join(cases)+"\n"
        expected, actual = [run(p, data=data) for p in programs]
        if len(expected) != len(cases) or len(actual) != len(cases):
            sys.exit(f"expected {len(cases)} replies each, got Swift {len(expected)} and Rust {len(actual)}")
        differences = [(line, a, b) for line, a, b in zip(cases, expected, actual) if a != b]
        print(len(cases), "cases,", len(differences), "differences", differences[:3])
        if differences:
            sys.exit(1)
        if "--record" in sys.argv:
            (here/"tests/swift.txt").write_text("".join(f"{line}\t{answer}\n" for line, answer in zip(cases[:400], expected)))
