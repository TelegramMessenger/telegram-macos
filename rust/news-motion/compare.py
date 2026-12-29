import random
import struct
import subprocess
import sys
import tempfile
from pathlib import Path

HERE = Path(__file__).resolve().parent
NEWS = HERE.parents[1] / "packages/NewsUI/Sources/NewsRules"

def sources():
    files = ["NewsListMotion", "NewsReadingMotion", "NewsListViewport"]
    source = "\n".join((NEWS / (f + ".swift")).read_text() for f in files)
    partition = (NEWS / "NewsFeedDiff.swift").read_text().split("package func newsPartitionIndex")[1].split("\n}")[0]
    rows = (NEWS / "NewsListRows.swift").read_text().split("package func firstRow(endingAfter")[1].split("package func overlapping")[0]
    return source + "\npackage func newsPartitionIndex" + partition + "\n}\n" + """
package struct NewsRow { let key: Int; let height: CGFloat }
package struct NewsListRows {
    let items: [NewsRow]
    let offsets: [CGFloat]
    package func firstRow(endingAfter""" + rows + "}\n"

DRIVER = r'''
func bits(_ v: CGFloat?) -> String { v.map { $0.isNaN ? "n" : String(Double($0).bitPattern, radix: 16) } ?? "-" }
func span(_ r: Range<CGFloat>?) -> String { bits(r?.lowerBound) + "," + bits(r?.upperBound) }
func keys(_ rows: [Int]) -> String { rows.map(String.init).joined(separator: ",") }
func action(_ a: NewsReadingMotion.Step) -> String {
    switch a { case .hold: return "h"; case .stop: return "s"; case .run: return "r"; case let .place(p): return bits(p) }
}
let rows = NewsListRows(items: (0..<32).map { NewsRow(key: $0, height: 20) }, offsets: (0..<32).map { CGFloat($0 * 20) })
while let line = readLine() {
    let fields = line.split(separator: " "), i = Int(fields[1])!
    let a = fields.dropFirst(2).map { CGFloat(Double(bitPattern: UInt64($0, radix: 16)!)) }
    let x = a[0], y = a[1], h = a[2], d = Double(a[3]), t = Double(a[4]), shift = a[5]
    var out: [String] = []
    switch fields[0] {
    case "L":
        var speed = NewsScrollSpeed(), p = NewsListPacing(), edges = NewsListEdges()
        speed.sample(x, at: 0); speed.shift(by: shift); speed.sample(y, at: d); speed.sample(h, at: t)
        p.settle(until: d); p.republished(from: d, to: t); p.fillCost = Double(x)
        out = [bits(speed.velocity(at: t)), bits(speed.velocity(at: t+d)), String(speed.hasMomentum(at: t)), bits(CGFloat(p.republishDelay(at: t))), bits(CGFloat(p.fillDelay(at: t)))]
        for now in [d, t, t+0.05] {
            let shown = NSRange(location: i%7 == 0 ? NSNotFound : i%91, length: 10)
            out.append(edges.reached(from: x, to: y, shown: shown, count: 100, at: now).map { String(describing:$0) } ?? "-")
        }
    case "M":
        var m = NewsReadingMotion()
        m.begin(at: 0)
        if i%2 == 0 { out.append(action(m.move(to: y, from: x, height: h, duration: d, at: 0))) }
        if i%11 != 0 { out.append(action(m.track(to: y+shift, from: x, height: h, animated: i%5 != 0, at: t))) }
        if i%4 == 1 { out.append(action(m.track(to: y, from: x, height: h, animated: true, at: t))) }
        out += [bits(m.kept(at: x+shift)), String(m.isMoved(to: x+shift))]
        if i%5 == 1 { out.append(bits(m.listMoved(by: shift, residual: y-x, at: x))) }
        for k in 0..<3 {
            let (next, runs) = m.step(at: t+Double(k)/60, offset: x+shift, isHeld: k==0 && i%4==0, isAttached: i%13 != 0) { i%7==0 ? y : nil }
            out += [bits(next), String(runs)]
            if let next { m.placed = next }
        }
    default:
        let v = NewsListViewport(top:x, height:h, velocity:shift)
        var r = NewsRowReach()
        r.visible = v.visible; r.build = v.build; r.kept = v.kept(dormant:i%2==0); r.leadsDown = shift >= 0
        r.prepare(100..<150, at:d)
        out = [span(r.visible), span(r.build), span(r.kept), String(v.isNear(top:y,bottom:y+20)), String(r.evicts(top:y,height:20,at:t)), String(r.isVisible(top:y,height:20)), String(r.isOutsideBuild(top:y,height:20)), bits(r.buildDistance(top:y,height:20))]
        let lazy: Set<Int> = [2,6,12,24], stubbed: Set<Int> = [3,5,10,14,16,30]
        let filled = v.fillOrder(lazy:lazy,stubbed:stubbed,place:{ (CGFloat($0*20), CGFloat($0*20+20)) }, waits:{ $0==10 })
        out += [keys(v.prefetchOrder(rows) { $0.key%4 != 0 }.map(\.key)), keys(filled)]
        print(keys(Array(lazy)), keys(Array(stubbed)), terminator:" ")
    }
    print(out.joined(separator:"|"))
}
'''

def inputs():
    rng = random.Random(4493)
    edge = [0., -0., .05, .12, .25, .5, 1., 2., -2., 4., 300., 1e300, float("inf"), -float("inf"), float("nan")]
    for i in range(200010):
        x = rng.randint(-10, 70) * 10.
        values = [x, x + rng.choice([.25, .5, -1, 0, 3, 10, -15, 80, 600]), rng.randint(0, 24)*10., rng.randint(0, 30)/100, rng.randint(0, 1500)/100, rng.randint(-500, 500)/4]
        if i%3 != 2:
            values[4] /= 100
            if i%5 == 0:
                values[(i//5)%6] = rng.choice(edge)
        yield "LMV"[i%3] + f" {i} " + " ".join(struct.pack(">d", v).hex() for v in values)

def main():
    cases = list(inputs())
    def run(cmd):
        output = subprocess.check_output(cmd, cwd=HERE, input=("\n".join(cases) + "\n").encode()).decode()
        if not output.endswith("\n"):
            sys.exit(f"{cmd[0]}: missing final newline in replies")
        replies = output.replace("\r\n", "\n")[:-1].split("\n")
        if any(not line.strip() or "\r" in line for line in replies):
            sys.exit(f"{cmd[0]}: malformed reply")
        if len(replies) != len(cases):
            sys.exit(f"{cmd[0]}: expected {len(cases)} replies, got {len(replies)}")
        return replies
    with tempfile.TemporaryDirectory() as folder:
        path = Path(folder) / "main.swift"
        path.write_text(sources() + DRIVER)
        swift = path.with_suffix("")
        subprocess.run(["swiftc", "-package-name", "NewsUI", "-O", path, "-o", swift], check=True)
        expected = run([swift])
    for i in range(2, len(cases), 3):
        order, expected[i] = expected[i].rsplit(" ", 1)
        cases[i] += " " + order
    actual = run(["cargo", "run", "--quiet", "--release", "--example", "compare"])
    diff = [i for i in range(len(cases)) if actual[i] != expected[i]]
    for i in diff[:3]:
        print(cases[i], expected[i], actual[i])
    print(f"{len(cases)} cases, {len(diff)} differences")
    if diff:
        sys.exit(1)
    if "--record" in sys.argv:
        (HERE / "tests/swift.txt").write_bytes("".join(f"{c} => {a}\n" for c,a in zip(cases[:360], expected)).encode())

if __name__ == "__main__":
    main()
