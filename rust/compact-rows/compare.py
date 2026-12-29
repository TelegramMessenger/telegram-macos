import random
import struct
import subprocess
import sys
import tempfile
from pathlib import Path

HERE = Path(__file__).resolve().parent
REVISION = "c0a39f1f72a5c2862e5b8dc2a0fa7d7b20ec2cc7"


def swift_source(path):
    return subprocess.check_output(["git", "show", f"{REVISION}:packages/{path}"], cwd=HERE, encoding="utf-8")


ROW = swift_source("ChatCore/Sources/ChatCore/ChatCompactRowGeometry.swift")
CARD = swift_source("ChatUI/Sources/ChatUI/Compact/ChatCompactCardGeometry.swift")
STREAM = swift_source("ChatCompactRows/Sources/ChatCompactRules/ChatCompactStreamReveal.swift")


def section(source, start, end):
    return source[source.index(start):source.index(end, source.index(start))]


SOURCE = STREAM + r'''
#if canImport(CoreGraphics)
import CoreGraphics
#endif
struct LoomHostTextLayout {
    struct Line { let trimmedWidth: CGFloat; let isRightToLeft: Bool }
    let size: CGSize, lines: [Line]
}
enum LoomView { static var interfaceRightToLeft = false }
struct ChatHistoryMetrics {
    static var current = Self()
    static let defaultContentInnerInset: CGFloat = 0
    var historyInset, rowTopOffset, bubblePadding, historyWideWidth, serviceTopicInset: CGFloat
    init() { historyInset = 0; rowTopOffset = 0; bubblePadding = 0; historyWideWidth = 0; serviceTopicInset = 0 }
}
struct ChatCompactRowGeometry {
''' + section(ROW, '    public struct Right:', '    public struct Input') + section(ROW, '    public struct RightFrames:', '    public let blockWidth') + section(ROW, '    public static var leftInset:', '    public static func block(') + section(ROW, '    public static let listAvatarColumn:', '    public static func rightFrames(') + section(ROW, '    public static func lastLine(', '    public static func textColumn(') + ROW[ROW.index('    public static func monoforumLeadingInset('):] + r'''
typealias G = ChatCompactRowGeometry
typealias C = ChatCompactCardGeometry
enum Value {
    case bool(Bool), double(CGFloat), rect(CGRect)
    var asFiniteDouble: CGFloat? { if case let .double(x) = self, x.isFinite { return x }; return nil }
    var isTruthy: Bool { if case let .bool(x) = self { return x }; return false }
}
typealias LoomRecord = [String: Value]
enum ChatHistoryStatus {
    static func rect(_ v: Value?) -> CGRect? {
        guard case let .rect(r)? = v, [r.origin.x,r.origin.y,r.size.width,r.size.height].allSatisfy({$0.isFinite}) else { return nil }
        return r
    }
}
var block: CGFloat = 0, stampWidth: CGFloat = 0, fill: CGFloat = 0
var chips: CGFloat?
var below = false
var values = LoomRecord()
extension ChatCompactRowGeometry {
    static func block(_ w: CGFloat, list: Bool = false, chrome: Chrome) -> CGFloat { blockValue() }
    static func rightFrames(_ r: Right, isIncoming: Bool, leading: CGFloat) -> RightFrames { .init(width: stampWidth) }
}
func blockValue() -> CGFloat { block }
struct ChatCompactReply {
    func measureBubble(blockWidth: CGFloat, fillWidth: CGFloat) { fill = fillWidth }
    func place(content: CGRect, incoming: Bool, bubbled: Bool, headerHeight: CGFloat, top: CGFloat, elementsInset: CGFloat) {}
}
struct ChatReactionsLayout { func measure(for width: CGFloat) { chips = width } }
struct DataCard {
    static var textX: CGFloat = 0
    static let mediaBubbleCornerInset: CGFloat = 1
    let contentSize: CGSize, phone: Bool?, phoneWidth: CGFloat, force: Bool
    let actionText: String? = nil
    var arguments: Bool? { phone }
    var subtitleWidth: CGFloat { phoneWidth }
    var topOffset: CGFloat { 0 }
    var lastLineWidth: CGFloat { 0 }
    func contentSize(blockWidth: CGFloat) -> CGSize? { contentSize }
    func forceRightLine(_ content: CGSize, right: CGSize) -> Bool { force }
}
typealias ChatCompactCallCard = DataCard
typealias ChatCompactContactCard = DataCard
typealias ChatCompactInvoiceCard = DataCard
typealias ChatCompactTodoCard = DataCard
typealias ChatCompactGiveawayCard = DataCard
''' + section(CARD, 'struct ChatCompactCardGeometry:', '    static let document') + r'''
    static func plan(_ handler: String, row: CGFloat, incoming: Bool, chrome: Chrome, size: CGSize, stamp: CGSize = .zero,
                     reply: ChatCompactReply? = nil, reactions: ChatReactionsLayout? = nil, block: CGFloat = 0, details: LoomRecord = [:]) -> LoomRecord? {
        if handler != "move" { below = details["below"]?.isTruthy == true }
        return values
    }
''' + section(CARD, '    init(rowWidth:', '    static func list(') + CARD[CARD.index('    static func contact('):] + r'''
typealias S = ChatCompactStreamReveal
func bits(_ v: CGFloat) -> String { v.isNaN ? "nan" : String(Double(v).bitPattern, radix: 16) }
func rect(_ r: CGRect) -> String { [r.origin.x,r.origin.y,r.size.width,r.size.height].map(bits).joined(separator: ",") }
func show(_ r: S.Reveal?) -> String { r.map { "\($0.from),\($0.to),\(bits(CGFloat($0.duration))),\($0.restart)" } ?? "-" }
let texts = ["", "Hi😀!", "Hi😄!\r\n", "e\u{301}", "é", "👩‍💻", "مرحبا", String(repeating: "abc", count: 40)]
func answer(_ input: String) {
    var words = input.split(separator: " ").makeIterator()
    let n = Int(words.next()!)!
    func on(_ bit: Int) -> Bool { n & (1 << bit) != 0 }
    let a = (0..<10).map { _ in CGFloat(Double(bitPattern: UInt64(words.next()!, radix: 16)!)) }
    let size = CGSize(width:a[0], height:a[1]), r = CGRect(origin:CGPoint(x:a[2],y:a[3]),size:size)
    LoomView.interfaceRightToLeft = on(0)
    ChatHistoryMetrics.current.historyInset = a[2]
    ChatHistoryMetrics.current.bubblePadding = a[3]
    ChatHistoryMetrics.current.historyWideWidth = a[4]
    ChatHistoryMetrics.current.serviceTopicInset = a[5]
    let body = G.Body(.init(size:size, lines:Array(repeating:.init(trimmedWidth:a[0],isRightToLeft:on(1)),count:n % 3)))
    let topic = G.monoforumLeadingInset(vertical:on(2), isIncoming:on(3), isList:on(4))
    let frames = G.RightFrames(date:r,width:a[4]).offsetBy(dx:a[5],dy:a[6])
    var out = [body.lastLine.map { bits($0.width) + String($0.single) } ?? "-",String(body.forcesLine),bits(topic),
               bits(G.innerInset),bits(G.listLeftInset(avatarColumn:on(5))),bits(frames.size.height),rect(frames.date!)]
    block = a[5].isFinite ? a[5] : 0
    stampWidth = a[4].isFinite ? a[4] : 0
    chips = nil
    DataCard.textX = a[6]
    values = ["height":.double(a[7]),"bubble":.rect(r),"content":.rect(r),"stamp":.rect(r),"leading":.bool(on(6))]
    if on(12) && on(13) { values.removeValue(forKey:"stamp") }
    var chrome = G.Chrome(nameWidth:a[2])
    chrome.forwardWidth = a[3]
    let data = DataCard(contentSize:size,phone:on(7) ? true : nil,phoneWidth:a[7],force:on(8))
    let reactions: ChatReactionsLayout? = on(9) ? .init() : nil
    let card: C
    switch n % 5 {
''' + ''.join(f'    case {i}: card = C.{name}(data,rowWidth:400,isIncoming:true,chrome:chrome,right:.init(),reply:.init(){extra})!\n'
              for i, name in enumerate(['contact','call','todo','giveaway','invoice'])
              for extra in ['' if name == 'invoice' else ',reactions:reactions']) + r'''
    default: fatalError()
    }
    out += [bits(fill),chips.map(bits) ?? "-",String(below),String(card.drawable),bits(card.contentSize.width),bits(card.height)]
    values = ["leading":.bool(on(10)), "x":.double(a[6])]
    out.append(card.moved(rowWidth:500,isIncoming:true,chrome:chrome).map { rect($0.bubbleFrame) } ?? "-")
    S.begin(n,at:1e6)
    _ = S.update(n,text:texts[(n >> 3) % 8],at:-2)
    if let w = S.update(n,text:texts[n % 8],at:Double(a[8])) {
        let ranges = [NSRange(location:n % 23 - 3,length:n % 30),NSRange(location:7,length:100)]
        out.append(show(w.reveal(at:Double(a[9]))))
        out += S.blocks(w,ranges:ranges,at:Double(a[9])).map(show)
    } else { out.append("nil") }
    print(out.joined(separator:" "))
}
'''
SOURCE += r'''
@inline(never) func run(_ window: S.Window, _ ranges: [NSRange], _ loops: Int) -> Int {
    var sum = 0
    for i in 0..<loops {
        let answers = S.blocks(window, ranges:ranges, at:Double(i % 250) / 1000)
        for item in answers { sum &+= item?.from ?? -1 }
    }
    return sum
}
if CommandLine.arguments.count > 1 {
    for count in [8, 1024] {
        let loops = 400000 / count
        S.begin(count,at:0)
        let window = S.update(count,text:String(repeating:"x",count:count*16),at:0)!
        let ranges = (0..<count).map { NSRange(location:$0*16,length:16) }
        var times = [Double]()
        var sum = 0
        for _ in 0..<11 {
            let start = DispatchTime.now().uptimeNanoseconds
            sum &+= run(window,ranges,loops)
            times.append(Double(DispatchTime.now().uptimeNanoseconds-start)/Double(loops))
        }
        print(count, times.sorted()[5], sum)
    }
} else { while let line = readLine() { answer(line) } }
'''


def cases(count):
    rng = random.Random(4493)
    odd = [0., -0., 1., -1., 5e-324, 1e300, -1e300, float("inf"), -float("inf"), float("nan")]
    for n in range(count):
        a = [rng.choice(odd) if rng.random() < 0.18 else rng.uniform(-20, 500) for _ in range(8)]
        start = rng.uniform(-10, 10)
        time = rng.choice(odd) if n % 7 == 0 else start + rng.uniform(-0.02, 0.27)
        yield str(n) + " " + " ".join(struct.pack(">d", x).hex() for x in [*a, start, time]) + "\n"


def main(folder):
    source, swift = folder / "main.swift", folder / "swift"
    source.write_text(SOURCE)
    subprocess.run(["swiftc", "-O", source, "-o", swift], check=True)
    rust = ["cargo", "run", "--quiet", "--release", "--example", "compare", "--"]
    if "--bench" in sys.argv:
        for program in ([swift], rust):
            subprocess.run([*program, "bench"], cwd=HERE, check=True)
        return
    inputs = folder / "inputs"
    count = 200000
    with inputs.open("w") as f:
        f.writelines(cases(count))
    for program, output in [([swift], "swift.txt"), (rust, "rust.txt")]:
        with inputs.open() as f, (folder / output).open("w") as out:
            subprocess.run(program, cwd=HERE, stdin=f, stdout=out, check=True)
    differences = 0
    recorded = []
    with inputs.open() as f, (folder / "swift.txt").open() as s, (folder / "rust.txt").open() as r:
        for i, (case, expected, actual) in enumerate(zip(f, s, r, strict=True)):
            if expected == "\n" or actual == "\n" or not expected.endswith("\n") or not actual.endswith("\n"):
                raise SystemExit(f"Incomplete answer for case {i}")
            if expected != actual:
                differences += 1
                if differences <= 3:
                    print(case, expected, actual)
            if i % 461 == 0 and "7ff8000000000000" not in case.split()[1:3] and len(recorded) < 400:
                recorded.append(case.strip() + " => " + expected)
    print(count, "cases,", differences, "differences")
    if differences:
        sys.exit(1)
    if "--record" in sys.argv:
        (HERE / "tests/swift.txt").write_text("".join(recorded))


if __name__ == "__main__":
    with tempfile.TemporaryDirectory() as tmp:
        main(Path(tmp))
