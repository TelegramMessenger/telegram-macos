from pathlib import Path
from subprocess import check_call, check_output
from tempfile import TemporaryDirectory

here = Path(__file__).resolve().parent
sources = here.parents[1] / "packages/HTMLBubbles/Sources/HTMLBubblePolicy"
swift = r'''
import Foundation
typealias WrappedBytes = (incoming: Int, outgoing: Int)
let recordedMarkup: [(text: String, body: Bool, light: WrappedBytes, dark: WrappedBytes)] = [
    ("", false, (49, 50), (48, 49)),
    ("abc", false, (52, 53), (51, 52)),
    ("<ScRipt>", false, (57, 58), (56, 57)),
    ("a onclick =", false, (60, 61), (59, 60)),
    ("<bodyguard", true, (25, 25), (25, 25)),
    (" <!doctype html><BODY>", true, (22, 22), (22, 22)),
    ("&<>\r\n", false, (54, 55), (53, 54)),
    ("עברית", false, (59, 60), (58, 59)),
    ("👨‍👩‍👧‍👦", false, (74, 75), (73, 74)),
    ("e\u{301}", false, (52, 53), (51, 52)),
    ("<scripture", false, (59, 60), (58, 59)),
    (" onx=", false, (54, 55), (53, 54)),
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
    case 1:
        var h=HTMLBubbleHeights()
        h.liveKey="1|a"
        h.prepare(x,key:"2|b")
        let changed=h.show(x/2)
        return "\(changed) \(h.expected(width:Double(n%4),hint:50,webKit:b).bitPattern)"
    case 2:
        let lengths = b ? markup.dark : markup.light
        let wrapped = n%5 == 1 ? lengths.outgoing : lengths.incoming
        return "\(markup.body) \(wrapped) \(HTMLBubbleMarkup.escape(t).utf8.count)"
    case 3:
        let text=b ? " onabc =":(n%2==0 ? "<SCRIPT/>":"<scripters")
        let p=HTMLBubbleLinks.parseChatLink("chat:/action/\(n)?k=x&k=a%20b&v")!
        return "\(HTMLWidgetStops.needsScript(text)) \(p.0) \(p.1["k"]!)"
    case 4:
        var g=HTMLBubbleUserActionGate()
        return (0..<6).map{g.allow(now:Double($0)*Double(n%11)/10,sinceInput:Double(n%6)/2) ? "1":"0"}.joined()
    case 5:
        var r=HTMLWidgetRecovery(hostStops:["gone"])
        return (0..<7).map{ j in
            let step=r.step(after:b ? "gone":"the widget engine process ended",restarting:j==n%8,at:Double(j*(n%24)))
            return String(describing:step)
        }.joined()
    case 6:
        let s="__-\(n)_0__\(i)_.json"
        let m=HTMLWidgetMessage(fileName:s)!
        return HTMLWidgetKey(basePath:"x",accountPeerId:2,message:m,isProfile:b).path
    case 7:
        let c=HTMLDemoConversation.parse(id:"a",text:"@participant b|Bob\r\n--- b delay=0.25 on=k,y\n"+t+"\n@on k\n--- me bare\nhello")
        let m=c.messages[0]
        return "\(c.participants.count) \(m.html.utf8.count) \(m.delay.bitPattern) \(m.activeKeys.count) \(c.actions["k"]!.count)"
    case 8:
        var c=HTMLWidgetCache<Int,Int,Int>(capacity:n%7-1)
        for j in 0..<8 { _=c.insert(j,j%5,j%2) }
        _=c.use(n%5,n%2)
        return "c"+c.newestFirst.map{String($0.state)}.joined()
    case 9:
        let link=HTMLMultiplayerLink("https://x/play/g-1?key="+String(repeating:"k",count:n%110),host:"x",forceWatch:b)
        return link?.path ?? "-"
    case 10:
        var c=HTMLMultiplayerConnection()
        _=c.receive(["type":"state"])
        let p=c.takePing(at:x)
        for _ in 0...n%7 {c.readFailed(at:0)}
        return "\(p) \(c.canRetry(at:Double(n%150)/10))"
    case 11:
        let z=[Double.nan, -0.0, .infinity, -.infinity, 0.5, 0.51, Double.greatestFiniteMagnitude][n%7]
        let a=HTMLBubbleLayoutPolicy.contentSafeArea(timestampWidth:z,timestampHeight:z,overlays:true,rightToLeft:b)
        return "\(a.bottom.bitPattern) \(HTMLBubbleLayoutPolicy.heightChanged(from:0,to:z))"
    case 12:
        var v=HTMLWidgetValues()
        let key=HTMLWidgetKey(basePath:"x",accountPeerId:2,message:HTMLWidgetMessage(peerId:3,namespace:0,id:1),isProfile:b)
        let first=v.setLocal(["k":t],for:key)
        let one=v.takePending(key)?["k"]==t
        let again=v.setLocal([:],for:key)
        if b {v.forget(.peer(3),basePath:"x")}
        return "\(first) \(one) \(again) \(v.takePending().count)"
    case 13:
        var pause=HTMLServicePause()
        for j in 0...n%9 {pause.trip(at:Double(j*(n%800)))}
        return "\(pause.length.bitPattern) \(pause.isActive(at:x))"
    case 14:
        let wheel=HTMLBubbleWheel<Int>(), target=NSObject()
        var out="w"
        for j in 0..<7 {
            let route=["wait","continue","horizontal","vertical"][(n>>(j*2))%4]
            wheel.route(j,single:b,starts:j==0,enabled:true,inside:j==0 || j%2==1,decide:{route},horizontalTarget:{target},deliver:{out+=String($0)+($1==nil ? "a":"b")})
        }
        return out
    case 15:
        let c=HTMLWidgetCrashes()
        for j in 0...n%5 {if j==2 && b {c.reset(t)}; _=c.record(t)}
        return String(c.reachedLimit(t))
    case 16:
        var c=HTMLMultiplayerConnection()
        _=c.receive(["type":"state"])
        for j in 0...n%12 {_=c.send(["type":"raid"],id:String(j))}
        c.writeFailed(at:x)
        _=c.receive(["type":"ack","requestId":String(n%9)])
        return c.receive(["type":"state"]).compactMap{$0["requestId"] as? String}.sorted().joined(separator:",")+"!"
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
if CommandLine.arguments.count==1 {
    for i in 0..<200000 {print(answer(i))}
} else {
    let count=Int(CommandLine.arguments[1])!, text=String(repeating:"abc<&>\n",count:count)
    var sum=0
    let start=DispatchTime.now().uptimeNanoseconds
    for _ in 0..<(262144/count){sum+=HTMLBubbleMarkup.escape(text).utf8.count}
    print(sum,Double(DispatchTime.now().uptimeNanoseconds-start)/Double(262144/count))
}
'''
with TemporaryDirectory() as tmp:
    main = Path(tmp) / "main.swift"
    main.write_text(swift)
    files = sorted(str(f) for f in sources.glob("*.swift") if f.name != "HTMLPreview.swift")
    exe = Path(tmp) / "reference"
    check_call(["swiftc", "-O", "-package-name", "Bubbles", *files, main, "-o", exe])
    reference = check_output([exe]).splitlines()
    actual = check_output(["cargo", "run", "--release", "--example", "compare"], cwd=here).splitlines()
    if len(reference) != 200000 or len(actual) != 200000:
        raise SystemExit(f"expected 200000 replies each, got Swift {len(reference)} and Rust {len(actual)}")
    errors = [i for i in range(len(actual)) if reference[i] != actual[i]]
    print(len(actual), "cases,", len(errors), "differences")
    if errors:
        i = errors[0]
        raise SystemExit((i, reference[i], actual[i]))
