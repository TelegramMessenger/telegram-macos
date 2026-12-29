from pathlib import Path
import hashlib, os, random, struct, subprocess, sys, tempfile

here = Path(__file__).resolve().parent
os.chdir(here)
if "WIDGET_RENDER_SWIFT_REFERENCE" not in os.environ:
    raise SystemExit("Set WIDGET_RENDER_SWIFT_REFERENCE to the pinned packages directory")
packages = Path(os.environ["WIDGET_RENDER_SWIFT_REFERENCE"]).resolve()
if hashlib.sha256((packages / "WidgetRenderXPC/Sources/WidgetRenderContract/WidgetRenderMessages.swift").read_bytes()).hexdigest() != "90ed3e39713f1346b33dcb997e477afc7a2ec8dc6c933ff80d6a3946f4b7b447":
    raise SystemExit("Swift reference does not match the recorded hash")
platform = packages / "PlatformServices/Sources/PlatformServices"
contract = packages / "WidgetRenderXPC/Sources/WidgetRenderContract"

def source(folder, name, stop=None):
    text = (folder / (name + ".swift")).read_text().replace("import PlatformServices", "")
    return text if not stop else text[:text.index(stop)]

swift = source(platform, "IsolatedPayload") + source(platform, "PlatformRemoteWidget", "public protocol")
swift += source(platform, "IsolatedMessage", "public struct IsolatedMessage")
swift += source(contract, "WidgetFrameGeometry") + source(contract, "WidgetSurfaceLayout")
swift += source(contract, "WidgetRenderMessages").replace("import Foundation", "public typealias WidgetRemoteInput = PlatformRemoteWidgetInput")
swift += source(contract, "WidgetRenderChannel") + source(contract, "WidgetInputTrust")
remote = source(contract, "WidgetRemoteMessages", "public struct WidgetRemoteMenu")
swift += remote[remote.index("public struct WidgetRemoteResizeDiff"):]
swift += source(platform, "PlatformGeometry", "    public func covers") + "}\n"
swift += r"""
enum IsolatedFailureCode: Error { case malformedInput }
enum WidgetServiceHelper { static let maximumMessageBytes = 33 << 20 }
public class PlatformFrameSurface {}
public class IsolatedChannel {
    public struct Message {
        let kind: UInt16, body: Data, attachments: IsolatedAttachments, reply: ((Data) -> Void)?
    }
    var sent: (UInt16,Data)?
    func send(_ k: UInt16, _ b: Data, attachments: IsolatedAttachments = .init()) { sent = (k,b) }
    func call(_ k: UInt16, _ b: Data, _ reply: (Data?) -> Void) { sent = (k,b) }
}
@inline(never) func roundTrip(_ data: Data) -> Int {
    let pair = WidgetRenderRequest.decodePayload(payload: data, gzipOnly: false).encode()!
    guard case let .decodePayload(bytes, _)? = WidgetRenderRequest(pair.operation, body: pair.body) else { fatalError() }
    return bytes.count
}
if CommandLine.arguments.last == "speed" {
    for (size, repeats) in [(4096,10000),(4 << 20,30)] {
        let data = Data(repeating: 65, count: size)
        var times = [Double](), total = 0
        for _ in 0..<7 {
            let start = DispatchTime.now().uptimeNanoseconds
            for _ in 0..<repeats { total += roundTrip(data) }
            times.append(Double(DispatchTime.now().uptimeNanoseconds - start) / Double(repeats) / 1000)
        }
        print(size, times.sorted()[3], total)
    }
    exit(0)
}
let channel = IsolatedChannel(), service = WidgetRenderServiceChannel(channel), client = WidgetRenderClientChannel(channel)
func answer(_ line: String) -> (UInt16,Data)? {
    let p = line.split(separator:" ", omittingEmptySubsequences:false)
    let k = UInt16(p[1])!, f = Int(p[2])!, hex = Array(p[3].utf8)
    let data = Data(stride(from:0,to:hex.count,by:2).map { UInt8(String(decoding:hex[$0..<$0+2],as:UTF8.self),radix:16)! })
    if p[0] == "t" {
        var trust = WidgetInputTrust(), result = Data()
        let names = ["pointerdown","mousedown","pointerup","mouseup","click","dblclick","contextmenu","keydown"]
        for (i,b) in data.enumerated() {
            let time = Double(i) / 4
            switch b & 15 {
            case 0...3: trust.receive([.down,.drag,.up,.move][Int(b & 3)],now:time)
            case 4: trust.receiveKeys(now:time)
            case 5: trust.grantMenu(now:time)
            case 6: trust.revokeMenuGrant()
            default:
                let verdict = trust.admit(type:b & 15 == 7 ? "gesture" : "event",eventType:names[Int(b & 7)],trusted:b >= 128,now:time)
                result.append(verdict == .deliver ? 0 : verdict == .deliverUntrusted ? 1 : 2)
            }
        }
        return (k,result)
    }
    if p[0] == "d" {
        let v = stride(from:0,to:data.count,by:8).map { start in Double(bitPattern:data[start..<start+8].reduce(UInt64(0)) { $0 << 8 | UInt64($1) }) }
        let diff = WidgetRemoteResizeDiff(oldHeight:v[0],newHeight:v[1],unchangedTop:v[2],unchangedBottom:v[3],pointerFrom:v[4],pointerTo:v[5],keepsBottom:false)
        let d = WidgetRenderState(resizeDiff:diff).bounded.resizeDiff!
        return (k,IsolatedWriter.write { w in for x in [d.oldHeight,d.newHeight,d.unchangedTop,d.unchangedBottom,d.pointerFrom!,d.pointerTo!] { w.put(x) } })
    }
    if p[0] == "q" {
        guard let op = WidgetRenderOperation(rawValue:k), let pair = WidgetRenderRequest(op,body:data)?.encode() else { return nil }
        return (pair.operation.rawValue,pair.body)
    }
    if p[0] == "r" {
        let req = WidgetRenderRequest.decodePayload(payload:Data([1]),gzipOnly:false)
        return req.decodeReply(data)?.encode().map { (k,$0) }
    }
    let surface: AnyObject = f & 16 == 0 ? PlatformFrameSurface() : NSObject()
    let a = IsolatedAttachments(files:f & 2 == 0 ? [] : [.standardInput],surfaces:Array(repeating:surface,count:f >> 2 & 3))
    let message = IsolatedChannel.Message(kind:k,body:data,attachments:a,reply:f & 1 == 0 ? nil : { _ in })
    channel.sent = nil
    let ok = p[0] == "s" ? WidgetRenderChannel.receive(message,for:service) : WidgetRenderChannel.receive(message,for:client)
    return ok ? channel.sent : nil
}
let digits = Array("0123456789abcdef".utf8)
while let line = readLine() {
    if let (k,data) = answer(line) {
        print("\(k)=" + String(decoding:data.flatMap { [digits[Int($0 >> 4)],digits[Int($0 & 15)]] },as:UTF8.self))
    } else { print("-") }
}
"""

def cases():
    rng = random.Random(4493)
    for i in range(200000):
        text = rng.choice(["", "a", "שלום", "👩‍💻", "é\r\n", "\ufeffx", "𐀀"]).encode()
        field = struct.pack(">I", len(text)) + text
        n = rng.choice([0., -0., float("nan"), float("inf"), -float("inf"), rng.uniform(-1e9,1e9)])
        d, q = struct.pack(">d", n), rng.randbytes(8)
        event = struct.pack(">BBddi", rng.randint(1,6), i%2, n, -0., rng.choice([0,1,2147483647,-1])) + q + d*2 + q*2
        service = [field+d*2+field,d*2,b"",field,field,bytes([i%2]),d*3,d*2,field,field,text,q,b""]
        client = [q+field,field*2,b"",q[:4],q+q[:4]+d*3+q,field,field,text]
        mode, k, f, body = rng.choice([("q",4,0,event),("q",1,0,bytes([i%2])+field),("r",1,0,field)] +
            [("s",j,int(j in (1,11)),b) for j,b in enumerate(service,1)] +
            [("c",j,4 if j==4 else int(j==8),b) for j,b in enumerate(client,1)])
        change = rng.randrange(12)
        if change == 0: body += b"\0"
        if change == 1: body = body[:rng.randrange(len(body)+1)]
        if change == 2: f ^= rng.choice([1,2,4,8,16])
        if change == 3: k = rng.choice([0,14,65535])
        if change == 4: body = b"\xff"*4 + body[4:]
        if change == 5 and body:
            j = rng.randrange(len(body))
            body = body[:j] + rng.randbytes(1) + body[j+1:]
        if i % 10 == 0:
            yield f"t 0 0 {rng.randbytes(32).hex()}"
            yield f"d 0 0 {(d + q + d + rng.randbytes(24)).hex()}"
        yield f"{mode} {k} {f} {body.hex()}"

with tempfile.TemporaryDirectory() as tmp:
    path = Path(tmp) / "main.swift"
    path.write_text(swift)
    subprocess.run(["swiftc","-O",path,"-o",path.with_suffix("")],check=True)
    subprocess.run(["cargo","build","--release","--example","compare"],check=True)
    programs = [path.with_suffix(""), Path(os.environ.get("CARGO_TARGET_DIR","../target"))/"release/examples/compare"]
    if "speed" in sys.argv:
        for program in programs:
            subprocess.run([*sys.argv[2:],program.resolve(),"speed"],check=True)
    else:
        inputs = list(cases())
        data = "\n".join(inputs) + "\n"
        answers = []
        for program in programs:
            output = subprocess.check_output([program], input=data, text=True)
            if not output.endswith("\n"):
                raise SystemExit(f"{program}: missing final reply terminator")
            lines = output.splitlines()
            if len(lines) != len(inputs):
                raise SystemExit(f"{program}: expected {len(inputs)} replies, got {len(lines)}")
            answers.append(lines)
        a, b = answers
        differences = [i for i in range(len(a)) if a[i] != b[i]]
        print(len(inputs), "cases,", len(differences), "differences")
        for i in differences[:3]: print(inputs[i],a[i],b[i])
        if differences: sys.exit(1)
        if "record" in sys.argv:
            Path("tests/swift.txt").write_text("".join(f"{x}|{y}\n" for x,y in zip(inputs[:400],a)))
