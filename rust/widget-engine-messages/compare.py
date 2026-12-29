from pathlib import Path
import subprocess
from collections import Counter
import re
import sys
import tempfile

here = Path(__file__).resolve().parent
packages = here.parents[1] / "packages"
platform = packages / "PlatformServices/Sources/PlatformServices"
engine = packages / "TelegramXPC/Sources/WidgetEngineContract"

driver = r'''import Foundation
var seed: UInt64 = 471126
func rnd(_ n: Int) -> Int {
    seed = seed &* 6364136223846793005 &+ 1442695040888963407
    return Int(seed >> 28) % n
}
func pick<T>(_ values: [T]) -> T { values[rnd(values.count)] }
let alphabet = ["", "x", "abc", "\r\n", "\u{feff}", "é", "e\u{301}", "z","ä", "🙂", "\u{200d}", "💚", "İ", "й", "한", "한", "K", "K", "\u{0}", "\u{301}", "ß", "क", "שלום", "👩‍🚀", "字", "/", ":", "@", ".", "\""]
func string() -> String { (0..<rnd(9)).map { _ in pick(alphabet) }.joined() }
func dict(_ n: Int) -> [String:String] {
    var values: [String:String] = [:]
    for _ in 0..<n { values[string()] = string() }
    return values
}
func canonical(_ k: Int, _ data: Data) -> Data? {
    switch k {
    case 0:
        switch WidgetEngineWire.input(data) {
        case .message(let value): return WidgetEngineWire.encode(value)
        case .open(let features, let backend): return WidgetEngineWire.encodeOpen(features:features,backend:backend)
        case .call(let call): return WidgetEngineWire.encode(call)
        case nil: return nil
        }
    case 21: return WidgetEngineWire.flag(data).map { WidgetEngineWire.encode(flag:$0) }
    case 22: return WidgetEngineWire.text(data).map { WidgetEngineWire.encode(text:$0) }
    case 23: return WidgetEngineWire.answer(data).map { WidgetEngineWire.encode(answer:$0.json,binary:$0.binary) }
    default: return WidgetEngineEvent(kind:UInt16(k),body:data)?.encoded.body
    }
}
func make(_ i: Int) -> (Int,Data) {
    let a = string(), b = string(), raw = Data((0..<rnd(33)).map { _ in UInt8(rnd(256)) })
    let on = rnd(2)==0, id = Int(truncatingIfNeeded:seed)
    let binary = on ? raw : nil
    if i < 18 {
        let v: WidgetEngineInput
        switch i {
        case 0: v = .open(features:a,backend:b)
        case 1: v = .message(.prewarm)
        case 2:
            var c = WidgetEngineConfiguration(width:320,height:240,scale:2,theme:a)
            c.features = Set((0..<rnd(12)).map { _ in string() })
            c.themeParameters = dict(rnd(8))
            c.localStorage = dict(rnd(10))
            c.sessionStorage = dict(rnd(6))
            c.isCopy = on; c.canQuery = !on; c.viewerID = Int64(id)
            c.chatType = pick(["private","group","supergroup","channel",nil])
            c.viewerLastName = b; c.chatData = a
            c.contentSafeArea = [-0.0,0,1.25,2.5,-3,Double(id)]
            v = .message(.start(html:b,config:c))
        case 3: v = .message(.event(a))
        case 4: v = .message(.activationEvent(a,gesture:id & Int.max))
        case 5: v = .message(.frame(Double(bitPattern:seed)))
        case 6: v = .message(.viewport(width:Double(rnd(4200)),height:Double(rnd(17000)),dpr:Double(rnd(6))))
        case 7: v = .message(.resize(a))
        case 8: v = .message(.theme(a, params:dict(rnd(18))))
        case 9: v = .message(.contentSafeArea([0,-0.0,1,-1,2.25,Double(bitPattern:seed)]))
        case 10: v = .message(.data(chat:on ? a:nil,public:b))
        case 11: v = .message(.visible(on))
        case 12: v = .message(.press(began:on))
        case 13: v = .message(.stop(a))
        case 14: v = .message(.answer(request:id & Int.max,answered:on,result:on ? a:nil,failure:on ? nil:b))
        case 15: v = .message(.collectGarbage)
        case 16: v = .call(.morph(a))
        default: v = .call(.evaluate(b))
        }
        return (0,IsolatedWriter.payload([v]))
    }
    if i==38 { return (21,WidgetEngineWire.encode(flag:on)) }
    if i==39 { return (22,WidgetEngineWire.encode(text:on ? a:nil)) }
    if i==40 { return (23,WidgetEngineWire.encode(answer:a,binary:binary)) }
    let event: WidgetEngineEvent
    switch i {
    case 18: event = .taskStarted
    case 19: event = .taskCompleted
    case 20: event = .ops(a,canvas:binary)
    case 21: event = .binaryOps(words:raw,strings:Data(a.utf8),canvas:binary)
    case 22: event = .listen(a)
    case 23: event = .preventDefault(a)
    case 24: event = .anim(a)
    case 25: event = .requestsFrame
    case 26: event = .log(a,text:b)
    case 27: event = .diag(a,detail:b)
    case 28: event = .bridge(a,args:raw)
    case 29: event = .copyText(a)
    case 30: event = .request(id,data:a,wallet:on)
    case 31: event = .wallet(id,payload:raw)
    case 32: event = .storage(raw)
    case 33: event = .resizeAnchor(a)
    case 34: event = .watchesPublicData(on)
    case 35: event = .loaded
    case 36: event = .stats(raw)
    default: event = .died(a)
    }
    return (Int(event.encoded.kind),event.encoded.body)
}
let digits = Array("0123456789abcdef".utf8)
func hex(_ bytes:Data) -> String {
 var out = [UInt8]()
 for b in bytes {out.append(digits[Int(b >> 4)]);out.append(digits[Int(b & 15)])}
 return String(decoding:out,as:UTF8.self)
}
for index in 0..<410 {
    let i = index % 41
    var (k,data) = make(i)
    while canonical(k,data) == nil { (k,data) = make(i) }
    print(k,hex(data),separator:"|")
}
var corpus = Data()
var valid = 0
for i in 0..<200000 {
    var (k,data) = make(pick([rnd(41),rnd(41),rnd(41),2,8]))
    switch rnd(10) {
    case 0: data = data.prefix(rnd(data.count+1))
    case 1: data.append(UInt8(rnd(256)))
    case 2,3: if !data.isEmpty {data[rnd(data.count)] ^= UInt8(rnd(255)+1)}
    case 4: data = Data((0..<rnd(50)).map { _ in UInt8(rnd(256)) })
    default: break
    }
    if i < 6 {
        let values = [Double.infinity, -.infinity, .nan, -0.0, 0.0, .leastNonzeroMagnitude]
        k = 0
        data = WidgetEngineWire.encode(.frame(values[i]))
    } else if i < 8 {
        k = 0
        data = WidgetEngineWire.encode(WidgetEngineCall.morph(String(repeating:"x",count:(4<<20)+i-6)))
    }
    let result = canonical(k,data)
    if result != nil {valid += 1}
    corpus.append(UInt8(k))
    corpus.append(contentsOf:(0..<4).map { UInt8(truncatingIfNeeded: data.count >> (8*$0)) })
    corpus.append(data)
    let n = result?.count ?? -1
    corpus.append(contentsOf:(0..<4).map { UInt8(truncatingIfNeeded:n >> (8*$0)) })
    if let result {corpus.append(result)}
}
try! corpus.write(to: URL(fileURLWithPath:CommandLine.arguments[1]))
FileHandle.standardError.write(Data("Swift valid \(valid), refused \(200000-valid)\n".utf8))
'''

def validate_records(records):
    if not records.endswith(b"\n"):
        raise SystemExit("Swift recording has no complete final line")
    lines = records.splitlines()
    if len(lines) != 410:
        raise SystemExit(f"Swift recording has {len(lines)} lines, expected 410")
    counts = Counter()
    for index, line in enumerate(lines, 1):
        match = re.fullmatch(rb"(0|[1-9][0-9]*)\|((?:[0-9a-f]{2})*)", line)
        if match is None:
            raise SystemExit(f"malformed Swift recording line {index}")
        counts[int(match[1])] += 1
    expected = Counter({0: 180, **{kind: 10 for kind in range(1, 24)}})
    if counts != expected:
        raise SystemExit(f"unexpected Swift recording kind counts: {counts}")


with tempfile.TemporaryDirectory() as folder:
    tmp = Path(folder)
    service = (platform / "IsolatedService.swift").read_text()
    failure = service[service.index("public enum IsolatedFailureCode:"):].split("\n}", 1)[0] + "\n}"
    parts = [failure, (platform / "IsolatedPayload.swift").read_text()]
    for name in ("WidgetEngineLimits", "WidgetEngineConfiguration", "WidgetEngineInput",
                 "WidgetEngineMessages", "WidgetEngineWire", "WidgetWireValue"):
        part = (engine / (name + ".swift")).read_text().replace("import PlatformServices", "").replace("import LoomWireBytes", "")
        if name == "WidgetEngineMessages":
            part = part[:part.index("    public static func encode(doubles:")] + "}\n" + part[part.index("package enum WidgetEngineMessage<"):]
        parts.append(part)
    (tmp / "main.swift").write_text("\n".join(parts + [driver]))
    subprocess.run(["swiftc", "-O", "-whole-module-optimization", "-package-name", "Widget",
                    tmp / "main.swift", "-o", tmp / "reference"], check=True)
    records = subprocess.check_output([tmp / "reference", tmp / "cases"])
    validate_records(records)
    subprocess.run(["cargo", "run", "--release", "--quiet", "--example", "compare", "--", tmp / "cases"],
                   cwd=here, check=True)
    if "--record" in sys.argv:
        (here / "tests/swift.txt").write_bytes(records)
