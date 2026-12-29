import os
import statistics
import subprocess
import sys
import tempfile
from pathlib import Path

root = Path(__file__).resolve().parent
revision = "6196563b58ed8fd3237fa4157210aff23daff2b5"
source = "packages/LoomPlugins/Sources/LoomPlugins/PluginComposer.swift"
try:
    code = subprocess.check_output(["git", "show", f"{revision}:{source}"], cwd=root, encoding="utf-8")
except subprocess.CalledProcessError:
    raise SystemExit(f"The Swift reference needs Git history through {revision}")

def section(start, end):
    a = code.index(start)
    return code[a:code.index(end, a)]

stubs = r'''
import Foundation
public struct PlatformColor: Equatable {
    enum Space { case sRGB }
    let space = Space.sRGB
    let components: [CGFloat]
    init(red: CGFloat, green: CGFloat, blue: CGFloat) { components = [red,green,blue,1] }
    var bits: String { components.prefix(3).map { String(Double($0).bitPattern, radix:16) }.joined(separator:",") }
}
enum TelegramWriteDecision { case denied, rateLimited }
enum TelegramAPIErrorCode: String { case permissionDenied, confirmationUnavailable, hiddenPeer, confirmationRequired, rateLimited }
struct LoomPluginManifest { static let composePermission = "compose" }
struct Session {
    let active, runtimeAvailable, permission, background, visible: Bool
    var context: Self { self }
    var point: Self { self }
    func allows(_ s: String) -> Bool { permission }
    func canSeePeer(_ id: Int) -> Bool { visible }
}
struct Target { let id: Int }
class Probe {
    var slot: LoomPluginComposerSlot?, slotProblem: LoomPluginComposerSlotProblem?
    var peer: LoomPluginComposerPeer?, target: Target?, session: Session?
    var now = 0.0, labelShownAt = 0.0, slotStableSince = 0.0, pluginTextAt = -Double.infinity
    var sending = false, front = true, sendTimes: [Double] = [], resync: (() -> Void)?
    var answer = "no", current = ""
    func uptime() -> Double { now }
    func isFrontmost() -> Bool { front }
    func currentText() -> String { current }
    func setTarget(_ t: Target?, focus: Bool) { target = t }
    func refuse(hint: String?) -> Bool { answer = hint ?? "no"; return false }
'''

probe = stubs + section("    public static let labelDelay", "    public let view:")
probe += section("    public var commandPrefix: String? {", "    func textEdited")
probe += section("    func setCommandText", "        showText(text, in: embeddedView)") + "return true\n}\n"
probe += section("    public func submit", "        let permission = TelegramReadPermission")
probe += section("        guard let session, let target else { return refuse", "            _ = journal.recordHostWrite")
probe += 'answer = hint ?? code.rawValue; return false\n}\n'
probe += section("        guard session.active, session.runtimeAvailable, session.allows", "        sendTimes.append(now)")
probe += 'answer = "send" + text; return true\n}\n'
probe += section("    private func routeCommand", '        embeddedView.publish("hint"')
probe += 'answer = "command" + text; return true\n}\n}\n'
probe += section("public struct LoomPluginComposerPeer", "public protocol LoomPluginComposerBackend")
probe += section("public struct LoomPluginComposerSlot:", "public final class LoomPluginComposer {")
probe += section("enum LoomPluginComposerContrast", "    static func samples(")
probe += code[code.index("    static func resolve(_ slot:"):]

driver = r'''
typealias Contrast = LoomPluginComposerContrast
let sizes = ["", "8", "13.25", "19", "nan", "-0", "inf", "1e300", "12e-1", "x"]
let inks = ["#123456","#111111ff","#FF00CC00","#FFffff","garbage","","#00ffCC"]
let prefixes = ["","/","//","!","#$","abc",":","\\",">",".."]
let words = ["","a","/hi","//x","/\u{301}","/\u{200d}","\r\n","👩‍💻","אב"," \u{200b} ","\u{2028}","é"]
func gray(_ value: CGFloat) -> Contrast.RGB { .init(red:value,green:value,blue:value) }
func answer(_ seed: Int) -> String {
    var state = seed
    func draw(_ n: Int) -> Int { state = (state * 1664525 + 1013904223) & 0xffffffff; return (state >> 8) % n }
    func flag() -> Bool { draw(2) == 1 }
    func yes() -> Bool { draw(10) != 0 }
    func ink() -> String { inks[draw(inks.count)] }
    let fields = [flag() ? "glass" : "",flag() ? "monospaced" : "",sizes[draw(sizes.count)],ink(),ink(),ink(),prefixes[draw(prefixes.count)]]
    let slot = LoomPluginComposerSlot.parse("composer:" + fields.joined(separator:";"))!
    let samples = (0..<draw(7)).map { _ in gray(CGFloat(draw(256))/255) }
    let colors = Contrast.resolve(slot, samples:samples)
    let p = Probe()
    p.slot = yes() ? slot : nil
    p.slotProblem = p.slot != nil && !yes() ? .clipped : nil
    if yes() {
        p.target = Target(id: 1)
        if yes() { p.peer = .init(title:"chat", canSend:yes(), unreadCount:1) }
    }
    p.session = Session(active:yes(),runtimeAvailable:yes(),permission:yes(),background:!yes(),visible:yes())
    p.front = yes()
    let prefix = p.commandPrefix ?? ""
    p.current = flag() ? "" : "draft"
    let text = String(repeating:prefix,count:draw(3)) + words[draw(words.count)]
    let changed = p.setCommandText(text)
    p.now = [0,0.299,0.3,1,Double.nan,Double.infinity,-0.0,Double.greatestFiniteMagnitude][draw(8)]
    _ = p.submit(text)
    let result = p.answer.utf8.map { String($0,radix:16) }.joined(separator:".")
    return "\(slot.style) \(slot.monospaced) \(Double(slot.size).bitPattern) \(slot.commandPrefix ?? "-") \(colors.text.bits) \(colors.placeholder.bits) \(colors.accent.bits) \(colors.backdrop) \(changed) \(result)"
}
if CommandLine.arguments.count == 2 {
    let n = Int(CommandLine.arguments[1])!, runs = 288000 / n
    let samples = (0..<n).map { gray(CGFloat($0 % 32)/255) }
    var total = 0
    let start = DispatchTime.now().uptimeNanoseconds
    for i in 0..<runs {
        let c = Contrast.resolve(LoomPluginComposerSlot(text: PlatformColor(red:CGFloat(i % 255)/255,green:0,blue:0)),samples:samples)
        total += Int(c.text.components[0]*1000)
    }
    print(Double(DispatchTime.now().uptimeNanoseconds - start) / Double(runs), total)
} else { for seed in 0..<200000 { print(answer(seed)) } }
'''

def answers(program):
    output = subprocess.check_output([program])
    lines = output.splitlines()
    if len(lines) != 200000:
        raise SystemExit(f"{program.name}: expected 200000 answers, got {len(lines)}")
    if not output.endswith(b"\n") or b"" in lines:
        raise SystemExit(f"{program.name}: incomplete or empty answer")
    return lines


with tempfile.TemporaryDirectory() as tmp:
    main = Path(tmp) / "main.swift"
    main.write_text(probe + driver, encoding="utf-8")
    swift = Path(tmp) / "swift"
    subprocess.run(["swiftc", "-O", main, "-o", swift], check=True)
    subprocess.run(["cargo", "build", "--locked", "--release", "--example", "compare"], cwd=root, check=True)
    rust = Path(os.environ.get("CARGO_TARGET_DIR", root.parent / "target")) / "release/examples/compare"
    if "--bench" in sys.argv:
        for n in ["144", "3600"]:
            times, sums = [[], []], set()
            for _ in range(9):
                for binary, samples in zip([swift, rust], times):
                    ns, total = subprocess.check_output([binary, n]).split()
                    samples.append(float(ns))
                    sums.add(total)
            if len(sums) != 1:
                raise SystemExit(f"Swift and Rust contrast totals disagree for {n} samples")
            print(n, "Swift, Rust ns (min, median)", [(min(t), statistics.median(t)) for t in times])
    else:
        expected, actual = answers(swift), answers(rust)
        errors = [i for i, (a, b) in enumerate(zip(expected, actual)) if a != b]
        print(len(expected), "cases,", len(errors), "differences")
        for i in errors[:3]:
            print(i, expected[i], actual[i])
        if errors:
            sys.exit(1)
        if "--record" in sys.argv:
            (root / "tests/swift.txt").write_bytes(b"".join(str(i).encode() + b" " + expected[i] + b"\n" for i in range(0, 200000, 500)))
