import os
import subprocess as sp
import sys
import tempfile
from pathlib import Path

here = Path(__file__).resolve().parent
os.chdir(here)
packages = here.parents[1] / "packages"
core = packages / "Loom/Sources/LoomCore"
contract = packages / "LoomCompilerXPC/Sources/LoomCompilerContract"


def source(folder, name, start="", end=""):
    text = (folder / (name + ".swift")).read_text()
    if start:
        text = text[text.index(start):]
    if end:
        text = text[:text.index(end)]
    return text.replace("import LoomCore", "").replace("import PlatformServices", "") + "\n"


swift = source(packages / "PlatformServices/Sources/PlatformServices", "IsolatedPayload")
swift += source(core, "Library", "public enum LoomTrust", "    public func allows") + "}\n"
swift += source(core, "ModuleSource", end="public typealias")
swift += source(core, "SourceFix")
swift += source(core, "Document", "public enum NodeKind", "    static let byName") + "}\n"
swift += source(contract, "LoomCompilerInterface", end="    public static func encodeSourceMap") + "}\n"
swift += source(contract, "LoomCompileMessages", end="public extension IsolatedOperationID")
swift += source(contract, "LoomSandboxViews")
swift += source(contract, "LoomWidgetProfile", end="    public static let libraries")
swift += "    public static func violation(_ document: Document) -> String? {\n"
swift += source(contract, "LoomWidgetProfile", "        guard LoomRuntimeLimits")
swift += r"""
enum IsolatedFailureCode: Error { case malformedInput }
typealias LoomRecord = [String: Value]
enum Value {
    case string(String), double(Double), int(Int), bool(Bool), record(LoomRecord), list([Value]), spans
"""
swift += source(core, "Value", "    public var asDouble:", "    @inlinable\n    public var asFiniteDouble")
swift += source(core, "Value", "    public var asInt:", "    public var text:") + "}\n"
swift += "enum LoomRuntimeLimits {\n" + source(core, "Limits", "    public static func fitsValueBudget", "    static func externalSize") + "}\n"
swift += r"""
enum Op { case push(Value), makeRecord(Shape) }
struct Shape { var keys: [String] }
struct Expr { var code: [Op] }
enum PropValue { case constant(Value), expr(Int32), other }
struct Prop { var key: PropKey; var value: PropValue }
struct Node {
    var kind: NodeKind; var props: [Prop]; var children: [Int32] = []
    func prop(_ k: PropKey) -> PropValue? { props.first { $0.key == k }?.value }
}
enum ActionOp { case animate(Int,[ActionOp]), timer(Int,Int,Int,Int,[ActionOp]), ifElse(Int,[ActionOp],[ActionOp]), other }
struct Action { var ops: [ActionOp] }
struct Slot { var initial: Value }
public struct Document {
    var nodes: [Node]; var state: [Slot] = []; var exprs: [Expr] = []; var actions: [Action] = []
    var sources: [Int] = []; var vectors: [Int] = []
    func encoded() -> Data { Data() }
}
func request(_ size: Int) -> Data {
    var r = LoomCompileRequest(Data(repeating: 97, count: size), profile: .screen)
    r.sourceID = "main.loom"
    r.modules = [.init(path:"lib", importer:r.sourceID):.source(.init(id:"lib", text:"Text(1)"))]
    return r.encode()
}
@inline(never) func roundTrip(_ data: Data) -> Int { LoomCompileRequest(data)!.encode().count }
if CommandLine.arguments.count > 1 {
    for size in [1024, 524288] {
        let data = request(size), n = size == 1024 ? 5000 : 100
        var times = [Double](), total = 0
        for _ in 0..<9 {
            let start = DispatchTime.now().uptimeNanoseconds
            for _ in 0..<n { total &+= roundTrip(data) }
            times.append(Double(DispatchTime.now().uptimeNanoseconds - start) / Double(n))
        }
        print("Swift", size, times.sorted()[4], "ns", total)
    }
} else {
    var request = LoomCompileRequest(Data(), profile: .widget)
    request.modules = [:]
    let texts = ["", "abc", "👩‍💻", "عربي", "e\u{301}", "é", "a\r\nb", "\u{feff}x", "\u{0}", "中文"]
    var seed: UInt64 = 12345
    func next(_ n: Int) -> Int { seed = seed &* 6364136223846793005 &+ 1; return Int(seed >> 32) % n }
    for i in 0..<200000 {
        let tag = i % 8, s = texts[next(texts.count)], t = texts[next(texts.count)]
        let data = Data(s.utf8), row = LoomCompileDiagnostic(isError:i%3==0,file:s,line:i,column:i%6,message:t,
            fix:LoomSourceFix([.init(offset:i,old:s,new:t)]))
        var d: Data
        switch tag {
        case 0:
            var r = LoomCompileRequest(data, profile:LoomCompileProfile(rawValue:UInt8(i%3+1))!)
            r.checks = next(2)==1; r.includesTelegramReads = next(2)==1; r.sourceID = s
            if r.profile == .screen { r.prelude = data }
            r.modules = [.init(path:s,importer:nil):next(2)==1 ? .source(.init(id:t,text:s)) : .refused(t)]
            d = r.encode()
        case 1: d = LoomCompileReply.compiled(document:data,sourceMap:Data(t.utf8),warnings:[row]).encode()
        case 2: d = LoomCompileReply.failed(row).encode()
        case 3: d = LoomCompileReply.imports([.init(path:s,importer:nil),.init(path:t,importer:nil)]).encode()
        case 4: d = LoomEditRequest(source:data,fields:Data(t.utf8),maximum:1024)!.encode()
        case 5: d = LoomEditReply.encode(next(2)==1 ? .success(data) : .failure(LoomCompileRefusal(t)))
        case 6: d = LoomSkinRequest(build:i-100000,source:data).encode()
        default: d = LoomDeveloperCall(id:s,method:t,token:i%3==0 ? nil : s,params:[t:s]).encode()
        }
        switch next(6) {
        case 0: d = d.prefix(next(d.count))
        case 1: d.append(0)
        case 2,3: d[next(d.count)] ^= UInt8(next(255)+1)
        default: break
        }
        let answer: Data?
        switch tag {
        case 0: answer = LoomCompileRequest(d)?.encode()
        case 1...3: answer = LoomCompileReply(d,to:request)?.encode()
        case 4: answer = LoomEditRequest(d,maximum:1024)?.encode()
        case 5: answer = LoomEditReply.decode(d,maximum:1024).map { LoomEditReply.encode($0.mapError { $0 as Error }) }
        case 6: answer = LoomSkinRequest(d)?.encode()
        default: answer = LoomDeveloperCall(d)?.encode()
        }
        print(tag, d.base64EncodedString(), answer?.base64EncodedString() ?? "-")
    }
    for n in [65536, 65537, 524288, 524289] {
        for profile in [LoomCompileProfile.widget, .screen] {
            let d = LoomCompileRequest(Data(count:n),profile:profile).encode()
            print(0,d.base64EncodedString(),LoomCompileRequest(d)?.encode().base64EncodedString() ?? "-")
        }
    }
    for p in [LoomSandboxViews.Profile.plugin,.pluginBackground,.widget,.overlay].indices {
        let profile = [LoomSandboxViews.Profile.plugin,.pluginBackground,.widget,.overlay][p]
        for kind in NodeKind.allCases {
            for key in PropKey.allCases {
                let doc = Document(nodes:[Node(kind:kind, props:[Prop(key:key,value:.other)])])
                let error = profile == .widget ? LoomWidgetProfile.violation(doc) : LoomSandboxViews.viewViolation(doc,profile:profile) ?? LoomSandboxViews.surfaceViolation(doc,profile:profile)
                print("v",p,kind.rawValue,key.rawValue,error ?? "-")
            }
        }
    }
    for width in [0,1,4096,4097,8192,Int.max] {
        let map: Value = .record(["w":.int(width),"h":.int(2),"tw":.int(16),"th":.int(16),"layers":.list([]),"tilesets":.list([.record(["pixels":.record([:])])])])
        let game = Prop(key:.game,value:.constant(.record(["kind":.string("tilemap"),"map":map])))
        let doc = Document(nodes:[Node(kind:.rect,props:[game])])
        print("m",width,LoomWidgetProfile.violation(doc) ?? "-")
    }
    for x in [Double.nan,-0.0,Double.infinity,-Double.infinity,32,32.nextUp,-32,1e100] {
        let doc = Document(nodes:[Node(kind:.particles, props:[Prop(key:.particles,value:.constant(.record(["size":.double(x)])))])])
        print("p",x.bitPattern,LoomWidgetProfile.violation(doc) ?? "-")
    }
}
"""


if __name__ == "__main__":
    with tempfile.TemporaryDirectory() as folder:
        main = Path(folder) / "main.swift"
        main.write_text(swift)
        binary = Path(folder) / "swift"
        sp.run(["swiftc", "-O", main, "-o", binary], check=True)
        if "--bench" in sys.argv:
            sp.run([binary, "bench"], check=True)
            sp.run(["cargo", "run", "--release", "--example", "compare", "--", "bench"], check=True)
        else:
            answers = sp.check_output([binary])
            sp.run(["cargo", "run", "--release", "--example", "compare"], input=answers, check=True)
            if "--record" in sys.argv:
                Path("tests/swift.txt").write_bytes(b"".join(answers.splitlines(True)[:400]))
