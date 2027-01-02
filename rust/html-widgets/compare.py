from pathlib import Path
from subprocess import check_call, check_output
from tempfile import TemporaryDirectory

here = Path(__file__).resolve().parent
sources = here.parents[1] / "packages/HTMLBubbles/Sources/HTMLBubblePolicy"
swift = r'''
import Foundation
typealias WrappedBytes = (incoming: Int, outgoing: Int)
let recordedMarkup: [(text: String, body: Bool, light: WrappedBytes, dark: WrappedBytes, escaped: Int)] = [
    ("", false, (49, 50), (48, 49), 0),
    ("abc", false, (52, 53), (51, 52), 3),
    ("<ScRipt>", false, (57, 58), (56, 57), 14),
    ("a onclick =", false, (60, 61), (59, 60), 11),
    ("<bodyguard", true, (25, 25), (25, 25), 13),
    (" <!doctype html><BODY>", true, (22, 22), (22, 22), 34),
    ("&<>\r\n", false, (54, 55), (53, 54), 18),
    ("עברית", false, (59, 60), (58, 59), 10),
    ("👨‍👩‍👧‍👦", false, (74, 75), (73, 74), 25),
    ("e\u{301}", false, (52, 53), (51, 52), 3),
    ("<scripture", false, (59, 60), (58, 59), 13),
    (" onx=", false, (54, 55), (53, 54), 5),
]
func answer(_ i:Int)->String{
    let n = ((i * 48271 + 17) % 2147483647) / 7
    let x = Double(n%10000) / 8 - 1
    let markup = recordedMarkup[n % recordedMarkup.count]
    let t = markup.text, b = n%3 == 0
    switch i%18 {
    case 0:
        let a = HTMLBubbleLayoutPolicy.contentSafeArea(timestampWidth:x, timestampHeight:x/3,overlays:n%5>0,rightToLeft:b)
        return "\(a.bottom.bitPattern) \(a.cornerLeft.bitPattern) \(a.cornerRight.bitPattern)"
    case 2:
        let lengths = b ? markup.dark : markup.light
        let wrapped = n%5 == 1 ? lengths.outgoing : lengths.incoming
        return "\(markup.body) \(wrapped) \(markup.escaped)"
    case 3:
        let text=b ? " onabc =":(n%2==0 ? "<SCRIPT/>":"<scripters")
        return "\(HTMLWidgetStops.needsScript(text)) \(n) a b"
    case 4:
        var g=HTMLBubbleUserActionGate()
        return (0..<6).map{g.allow(now:Double($0)*Double(n%11)/10,sinceInput:Double(n%6)/2) ? "1":"0"}.joined()
    case 1, 5, 6, 7, 9, 10, 12, 13, 15, 16:
        return ""
    case 8:
        var c=HTMLWidgetCache<Int,Int,Int>(capacity:n%7-1)
        for j in 0..<8 { _=c.insert(j,j%5,j%2) }
        _=c.use(n%5,n%2)
        return "c"+c.newestFirst.map{String($0.state)}.joined()
    case 11:
        let z=[Double.nan, -0.0, .infinity, -.infinity, 0.5, 0.51, Double.greatestFiniteMagnitude][n%7]
        let a=HTMLBubbleLayoutPolicy.contentSafeArea(timestampWidth:z,timestampHeight:z,overlays:true,rightToLeft:b)
        return "\(a.bottom.bitPattern)"
    case 14:
        let wheel=HTMLBubbleWheel<Int>(), target=NSObject()
        var out="w"
        for j in 0..<7 {
            let route=["wait","continue","horizontal","vertical"][(n>>(j*2))%4]
            wheel.route(j,single:b,starts:j==0,enabled:true,inside:j==0 || j%2==1,decide:{route},horizontalTarget:{target},deliver:{out+=String($0)+($1==nil ? "a":"b")})
        }
        return out
    default:
        typealias R=HTMLTwidgetFeedWindow.Rect
        let r=R(x:0,y:x,width:1,height: -x*2)
        var inset=0.0
        let rows=HTMLTwidgetFeedWindow.rows(in:r,viewport:R(x:0,y:0,width:1,height:100),count:50){
            inset=$0
            return NSRange(location:n%65,length:b ? Int.max:n%60)
        }
        return "\(inset.bitPattern) \(rows.lowerBound) \(rows.upperBound)"
    }
}
for i in 0..<200000 {print(answer(i))}
'''
with TemporaryDirectory() as tmp:
    main = Path(tmp) / "main.swift"
    main.write_text(swift)
    files = sorted(str(f) for f in sources.glob("*.swift") if f.name not in ("HTMLBubbleHeights.swift", "HTMLPreview.swift", "HTMLWidgetRecovery.swift"))
    exe = Path(tmp) / "reference"
    check_call(["swiftc", "-O", "-package-name", "Bubbles", *files, main, "-o", exe])
    reference = check_output([exe]).splitlines()
    actual = check_output(["cargo", "run", "--release", "--example", "compare"], cwd=here).splitlines()
    if len(reference) != 200000 or len(actual) != 200000:
        raise SystemExit(f"expected 200000 replies each, got Swift {len(reference)} and Rust {len(actual)}")
    errors = [i for i in range(len(actual)) if i % 18 not in (1, 5, 6, 12, 13, 15) and reference[i] != actual[i]]
    print(len(actual), "cases,", len(errors), "differences")
    if errors:
        i = errors[0]
        raise SystemExit((i, reference[i], actual[i]))
