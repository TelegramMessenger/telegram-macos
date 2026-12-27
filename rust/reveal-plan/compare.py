import argparse
from pathlib import Path
import subprocess
import tempfile

here = Path(__file__).resolve().parent
root = here.parents[1]
reference = "39d3075436e160921a56ac3a19d1b96c4910052e"


def original(path):
    return subprocess.check_output(["git", "show", f"{reference}:packages/{path}"], cwd=root, text=True)


src = original("InstantPageRendering/Sources/InstantPageRendering/InstantPageV2RevealCost.swift")
host = original("ChatUI/Sources/ChatUI/ChatLoomRichDocumentHost.swift")
compact = (root / "packages/ChatUI/Sources/ChatUI/Compact/ChatLoomDrawnRichText.swift").read_text()
frames = (root / "packages/ChatCompactRows/Sources/RichMessageLayout/RichMessageReveal.swift").read_text()


def part(source, start, end):
    i = source.index(start)
    return source[i:source.index(end, i)]


layout = r"""import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif
struct Row {
    var frame:CGRect
    var range:NSRange
    var characterRects:[CGRect]?
    var line:Row { self }
    func offset(at i:Int)->CGFloat { characterRects![i-range.location].minX }
}
struct InstantPageTextItem {
    var lines:[Row]
    var text:NSString = ""
    func visualLineFrame(_ l:Row)->CGRect { l.frame }
}
struct Block {
    var frame:CGRect
    var textItem:InstantPageTextItem
    var isThinking=false
    var titleTextItem:InstantPageTextItem { textItem }
    var titleFrame:CGRect { textItem.lines.first!.frame }
    var innerLayout:InstantPageV2Layout?=nil
    var isExpanded:Bool { innerLayout != nil }
}
struct Cell { var frame:CGRect; var subLayout:InstantPageV2Layout?=nil }
struct Table { var frame:CGRect; var cells:[Cell]; var titleFrame:CGRect?=nil; var titleSubLayout:InstantPageV2Layout?=nil }
enum InstantPageV2LaidOutItem {
    case text(Block), codeBlock(Block), details(Block), table(Table), divider(CGRect)
    case formula,mediaImage,mediaVideo,mediaMap,mediaPlaceholder,listMarker,blockQuoteBar,blockQuoteDecoration,shape,pullQuoteMark,anchor,buttonRow,unsupported
    var frame:CGRect {
        switch self {case let .text(b),let .codeBlock(b),let .details(b):return b.frame
        case let .table(t):return t.frame
        case let .divider(f):return f
        default:return .zero}
    }
}
struct Group { let id:String?; let noAnimate:Bool }
struct InstantPageV2Layout {
    var contentSize:CGSize
    var items:[InstantPageV2LaidOutItem]
    var draftGroupItems:[(Group,Range<Int>)] = []
}
enum Piece { case text(String), element(String), group(String), anchor }
func pieceId(_ p:Piece)->String? { switch p { case .text(let s),.group(let s),.element(let s):return s; case .anchor:return nil } }
"""

planner = r"""typealias Key=RichRevealKey<InstantPageV2RevealCostMap.DraftSegmentKey>
struct Plan { let pieces:[Piece]; let keyframes:[String:[Keyframe]] }
@inline(never) static func make(_ layout: InstantPageV2Layout,_ costMap:InstantPageV2RevealCostMap,_ runs:[Key:Track],_ pieces:[Piece],_ delay:inout Double?)->Plan? {"""

driver = r"""}
typealias R=ChatLoomDrawnRichTextReveal
struct Track { var samples:[R.Keyframe] }
var seed:UInt64=5823893
func pick(_ n:Int)->Int {
    seed = seed &* 6364136223846793005 &+ 1442695040888963407
    return Int(seed >> 32) % n
}
func sample(_ trial:Int) {
    let n=trial==9999 ? 4096:pick(10), main=trial==9999 || pick(2)==0, plain=trial%3==0
    var l=InstantPageV2Layout(contentSize:CGSize(width:50,height:n*30+6),items:[])
    var codes=[Int]()
    var pieces=[Piece]()
    var first=0
    for i in 0..<n {
        let k=plain ? [0,6][pick(2)] : pick(7)
        let w=pick(45), f=CGRect(x:pick(12)-3,y:i*30,width:w,height:26)
        codes += [k,Int(f.minX),w]
        var line=Row(frame:CGRect(x:0,y:0,width:w,height:14),range:NSRange(location:0,length:8))
        if k==6 {
            line.characterRects=[3,0,4,8].enumerated().map { CGRect(x:12-$0.offset*3,y:0,width:$0.element,height:2) }
        }
        let b=Block(frame:f,textItem:InstantPageTextItem(lines:[line]))
        switch k {
        case 0,6:l.items.append(.text(b))
        case 1:var a=b;a.isThinking=true;l.items.append(.text(a))
        case 2:l.items.append(.codeBlock(b))
        case 3:l.items.append(.divider(f))
        case 4:l.items.append(.table(Table(frame:f,cells:[Cell(frame:CGRect(x:0,y:0,width:5,height:7)),Cell(frame:CGRect(x:0,y:7,width:11,height:19))])))
        default:
            var a=b
            a.innerLayout=InstantPageV2Layout(contentSize:f.size,items:[.divider(CGRect(x:0,y:0,width:16,height:12))])
            l.items.append(.details(a))
        }
        if !main && (pick(3)==0 || i==n-1) {
            let g=Group(id:[nil,"e\u{301}","é","אב👩\u{200D}💻\r\n"][pick(4)],noAnimate:pick(4)==0)
            l.draftGroupItems.append((g,first..<(i+1)))
            first=i+1
        }
    }
    let map=l.computeRevealCostMap()
    var spec=[n]+codes+[map.draftSegments.count]
    var runs=[R.Key:Track]()
    for j in 0..<max(1,map.draftSegments.count) {
        let s=map.draftSegments.isEmpty ? nil : map.draftSegments[j]
        let cost=s?.cost ?? map.total
        if let s { spec += [l.draftGroupItems[j].1.upperBound,s.noAnimate ? 1:0] }
        let count=pick(7)
        spec.append(count)
        var frames=[R.Keyframe]()
        var tick=0
        for _ in 0..<count {
            tick+=pick(4)
            let v=[0,cost,cost+1,pick(cost+3),pick(cost+3)][pick(5)]
            spec += [tick,v]
            frames.append(.init(time:tick == 0 ? -0.0:Double(tick)/20,count:v))
        }
        runs[s.map { .segment($0.key) } ?? .main]=Track(samples:frames)
    }
    let m=plain ? n:pick(n+5)
    spec.append(m)
    for i in 0..<m {
        let j=plain ? i:pick(n+2)
        let id="rt\(j).\(i)"
        let k=plain ? 0:pick(5)
        spec += [k,j]
        pieces.append([.text(id),.element(id),.group(id),.text("x.\(i)"),.element(id)][k])
    }
    var delay:Double?
    let answer=R.make(l,map,runs,pieces,&delay)
    var out=[String]()
    if let answer {
        out.append(delay.map { String($0.bitPattern,radix:16) } ?? "-")
        let kept=Set(answer.pieces.compactMap(pieceId))
        for p in pieces {
            let id=pieceId(p)!
            if !kept.contains(id) { out.append("x"); continue }
            let frames=answer.keyframes[id] ?? []
            out.append(String(frames.count))
            for f in frames {out += [String(f.time.bitPattern,radix:16),String(f.count)]}
        }
    } else if runs.values.contains(where: { !$0.samples.isEmpty }) {
        out = ["refresh", delay.map { String($0.bitPattern, radix:16) } ?? "-"]
    } else {out=["nil"]}
    print(spec.map(String.init).joined(separator:" "),"=>",out.joined(separator:" "))
}
func large(_ n: Int, _ steps: Int, repeated: Bool = false) {
    var l = InstantPageV2Layout(contentSize: CGSize(width:50,height:n*30+6),items:[])
    var spec = [n]
    for i in 0..<n {
        l.items.append(.divider(CGRect(x:0,y:i*30,width:1,height:26)))
        spec += [3,0,1]
    }
    spec += [0,steps]
    var frames = [R.Keyframe]()
    for i in 0..<steps {
        let tick = repeated ? 1 : i
        spec += [tick,i]
        frames.append(.init(time:tick == 0 ? -0.0:Double(tick)/20,count:i))
    }
    spec.append(0)
    var delay: Double?
    let answer = R.make(l,l.computeRevealCostMap(),[.main:Track(samples:frames)],[],&delay)
    precondition(answer != nil)
    print(spec.map(String.init).joined(separator:" "),"=>",delay.map { String($0.bitPattern,radix:16) } ?? "-")
}
for i in 0..<Int(CommandLine.arguments[1])! { sample(i) }
large(65537,2)
large(1,1048577,repeated:true)
large(4097,4096)
"""

source = "\n".join([
    layout,
    src.replace("import LoomCore", "").replace("public ", ""),
    part(frames, "public enum RichRevealKey", "    public struct Track").replace("public ", ""),
    "static let fullCount=Int(Int32.max)",
    part(frames, "    public static func topIndex", "    public static func observed").replace("public ", ""),
    part(compact, "    static func characters(", "\n}"),
    planner,
    part(host, "        var times = Set<Double>()", "        let layout = item.richDocumentLayout"),
    part(host, "        var reveals:", "        let current = counts("),
    part(host, "        var change: Double?", "        schedule(item"),
    "delay = change",
    part(host, "        var keyframes:", "    static func schedule(").replace("ChatLoomDrawnRichTextContent.Piece", "Piece"),
    driver,
])

parser = argparse.ArgumentParser()
parser.add_argument("--cases", type=int, default=200000)
parser.add_argument("--record", action="store_true")
args = parser.parse_args()
if args.cases < 400:
    parser.error("at least 400 cases")
with tempfile.TemporaryDirectory() as folder:
    tmp = Path(folder)
    (tmp / "main.swift").write_text(source)
    subprocess.run(["swiftc", "-O", "-whole-module-optimization", "main.swift", "-o", "record"], cwd=tmp, check=True)
    with (tmp / "cases").open("w") as records:
        subprocess.run(["./record", str(args.cases)], cwd=tmp, stdout=records, check=True)
    with (tmp / "input").open("w") as inputs, (tmp / "cases").open() as records:
        for record in records:
            print(record.split(" => ")[0], file=inputs)
    with (tmp / "input").open() as inputs, (tmp / "rust").open("w") as actual:
        subprocess.run(["cargo", "run", "--quiet", "--release", "--locked", "--example", "compare"],
                       cwd=here, stdin=inputs, stdout=actual, check=True)
    differences = count = 0
    fixtures = []
    with (tmp / "rust").open() as actual, (tmp / "cases").open() as records:
        for record, answer in zip(records, actual, strict=True):
            count += 1
            if count <= 400:
                fixtures.append(record)
            if record.split(" => ")[1] != answer:
                differences += 1
                if differences <= 3:
                    print(record.strip(), "Rust:", answer.strip())
    print(f"{count} cases, {differences} differences")
    if differences or count != args.cases + 3:
        raise SystemExit(1)
    if args.record:
        (here / "tests/swift.txt").write_text("".join(fixtures))
