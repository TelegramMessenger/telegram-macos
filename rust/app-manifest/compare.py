import json
import os
from pathlib import Path
import random
import shlex
import struct
import subprocess
import sys
import tempfile

root = Path(__file__).resolve().parent
packages = root.parents[1] / "packages"
core = packages / "LoomApps/Sources/LoomAppsCore"
store = packages / "LoomStore/Sources/LoomStore"
limits = (store / "LoomStoreLimits.swift").read_text()
files = [core / "LoomAppManifest.swift", core / "LoomAppWire.swift", store / "LoomStoreCodec.swift"]
swift = r'''
import Foundation
enum TelegramReadLibrary { static let allPermissions: Set<String> = ["chats.read","messages.read","profile.read"] }
public struct Spans: Equatable { let string: String }
public enum Value: Equatable {
    case null, bool(Bool), int(Int), double(Double), string(String), list([Value]), record(LoomRecord), spans(Spans)
    var asInt: Int? { if case let .int(n) = self { return n }; return nil }
    var asString: String? { if case let .string(s) = self { return s }; return nil }
    var asList: [Value]? { if case let .list(a) = self { return a }; return nil }
}
enum LoomShape { static func of(sorted: [String]) -> [String] { sorted } }
public struct LoomRecord: Equatable, ExpressibleByDictionaryLiteral {
    let dictionary: [String: Value]
    init(_ data: [String:Value]) { dictionary = data }
    public init(dictionaryLiteral pairs: (String,Value)...) { dictionary = Dictionary(uniqueKeysWithValues:pairs) }
    init(shape: [String], values: [Value]) { dictionary = Dictionary(uniqueKeysWithValues: zip(shape,values)) }
    var keys: [String] { dictionary.keys.sorted() }
    var values: [Value] { keys.map { dictionary[$0]! } }
    var count: Int { dictionary.count }
    subscript(key: String) -> Value? { dictionary[key] }
}
let digits = Array("0123456789abcdef".utf8)
func hex(_ data: Data) -> String {
    String(decoding: data.flatMap{[digits[Int($0/16)],digits[Int($0%16)]]}, as: UTF8.self)
}
func answer(_ line: String) throws -> String {
    var bytes = line.utf8.dropFirst(2).makeIterator(), data = Data()
    func digit(_ b: UInt8) -> UInt8 { b >= 97 ? b - 87 : b - 48 }
    while let b = bytes.next() { data.append(digit(b)*16 + digit(bytes.next()!)) }
    switch line.first! {
    case "M": return hex(try LoomAppManifest(json:data).json())
    case "I": return LoomAppManifest.iconSize(data).map { "\($0.width) \($0.height)" } ?? "nil"
    case "S": return String(LoomAppManifest.validSource(String(decoding:data,as:UTF8.self)))
    case "E":
        guard case let .record(r)? = LoomStoreCodec.decode(data.dropFirst()) else { fatalError() }
        return LoomAppWire.encode(LoomAppFrame(LoomAppMessage.allCases[Int(data[0])],r.dictionary,blob:Data("blob".utf8))).map(hex) ?? "nil"
    default:
        var reader = LoomAppFrameReader(), result = ""
        let chunk = Int(data[0])
        for i in stride(from:1,to:data.count,by:chunk) {
            for frame in try reader.append(data[i..<min(i+chunk,data.count)]) {
                result += "\(frame.message.rawValue)/\(frame.message.fromTelegram)/\(frame.int("n") ?? -1)/\(hex(frame.blob));"
            }
        }
        return result
    }
}
func measure(_ label: String, _ runs: Int, _ run: () -> Int) {
    var times = [UInt64](), sink = 0
    for _ in 0..<11 {
        let start = DispatchTime.now().uptimeNanoseconds
        for _ in 0..<runs { sink += run() }
        times.append((DispatchTime.now().uptimeNanoseconds - start)/UInt64(runs))
    }
    precondition(sink > 0)
    print("\(label) \(times.sorted()[5]) ns")
}
if CommandLine.arguments.count > 1 {
    for n in [0,900] {
        let data = Data((#"{"id":"org.chat","title":"Chats","permissions":["messages.read","chats.read""# + String(repeating:#","chats.read""#,count:n) + "]}").utf8)
        measure("manifest \(data.count)",500) { try! LoomAppManifest(json:data).permissions.count }
    }
    for n in [1024,3<<20] {
        let data = LoomAppWire.encode(LoomAppFrame(.document,blob:Data(repeating:1,count:n)))!
        measure("frame \(n)",n==1024 ? 1000 : 8) { var r = LoomAppFrameReader(); return try! r.append(data)[0].blob.count }
    }
} else {
    while let line = readLine() {
        do { print(try answer(line)) }
        catch LoomAppManifest.Failure.unknownPermission(let text) { print("unknown " + hex(Data(text.utf8))) }
        catch { print(error) }
    }
}
'''
swift += limits[:limits.index("public struct LoomStoreConfiguration")] + limits[limits.index("public enum LoomStoreError"):]
for path in files:
    if path.name in ("LoomAppManifest.swift", "LoomAppWire.swift"):
        reference = "0afd1f9b01:" + str(path.relative_to(packages.parent))
        text = subprocess.check_output(["git", "show", reference], cwd=root, text=True)
    else:
        text = path.read_text()
    swift += "\n".join(line for line in text.splitlines() if not line.startswith("import ")) + "\n"


def cases():
    rng = random.Random(4493)
    names = "hello document diagnostic emit complete reply theme probe tap quit ready subscribe unsubscribe call cancel probeResult log".split()
    titles = ["A", "A/B", "שלום", "👩‍💻", "e\u0301", "🇲🇽", "a\r\nb", "", " X", "a"*48, "a"*49, "🌕", "x\u200by"]
    for i in range(50000):
        manifest = dict(id="app-"+str(i), title=rng.choice(titles), width=rng.choice([240, 1600, 360.0, False, 6.2, 240+i%1500]))
        if i%7 == 0:
            manifest["permissions"] = rng.choice([["messages.read", "chats.read", "chats.read"], ["x"*66], list(map(str, range(17))), None])
        if i%13 == 0:
            manifest["id"] = rng.choice(["a", "App", "a..b", "x--y", "ab.", "a"*49])
        yield "M", json.dumps(manifest, ensure_ascii=False).encode()
        number = rng.randrange(64)*2
        fields = b"\x07\x02\x01d\x04"+struct.pack("<d", rng.choice([-0.0, rng.random()]))+b"\x01n\x03"+bytes([number])
        yield "E", bytes([i%17])+fields
        name = rng.choice(names).encode()
        header = b"\x07\x02\x01f"+fields+b"\x01m\x05"+bytes([len(name)])+name
        blob = rng.randbytes(i%36)
        frame = bytearray(struct.pack("<II",len(header),len(blob))+header+blob)
        if i%4 == 0:
            frame[rng.randrange(len(frame))] ^= 128
        if i%4 == 1:
            frame = frame[:rng.randrange(len(frame))]
        yield "W", bytes([1+i%80])+frame*(1+i%3)
        if i%2:
            yield "I", b"\x89PNG\r\n\x1a\n"+rng.randbytes(4)+b"IHDR"+struct.pack(">II",rng.randrange(1300),rng.randrange(1300))
        else:
            yield "S", (titles[i%len(titles)]+("\0" if i%6 == 0 else "")+str(i)).encode()
    for payload in [b"",b"true",b"[]",b"{",b" "*16385,b'{"id":"abc","title":"T","extra":0}']:
        yield "M", payload
    for cp in [0x85, 0xad, 0x61c, 0x200d, 0x2066, 0xfeff, 0xe0001, 0xe0101, 0xe0120, 0xe017f, 0xe0180]:
        yield "M", json.dumps(dict(id="abc", title="A"+chr(cp)+"B")).encode()
    for width in ["false", "2.4e2", "239.999999999999999999", "3.59999999999999999999e2", "99999", "100000", "-0.0", "1.5", "1e309", "null"]:
        yield "M", ('{"id":"abc","title":"T","width":'+width+'}').encode()
    for raw in ['{"id":"abc","title":"ok"}', '{"id":"abc","title":"test","width":280,"width":370}']:
        for encoding in ["utf-8-sig","utf-16","utf-32"]:
            yield "M", raw.encode(encoding)
    for count in [16,17]:
        yield "E", bytes([0,7,count])+b"".join(bytes([1,65+j,0]) for j in range(count))
    for n in [0, 4<<20, (4<<20)+1]:
        yield "W", bytes([3])+struct.pack("<II",n,0)
        yield "W", bytes([3])+struct.pack("<II",1,n)
    for value in [float("nan"),float("inf"),-float("inf")]:
        yield "W", bytes([3])+struct.pack("<II",25,0)+b"\x07\x02\x01f\x07\x01\x01n\x04"+struct.pack("<d",value)+b"\x01m\x05\x04quit"
    for n in [0,262144,262145]:
        yield "S", b"x"*n


runner = shlex.split(os.environ.get("RUNNER", ""))
with tempfile.TemporaryDirectory() as tmp:
    path = Path(tmp)
    (path / "main.swift").write_text(swift)
    reference = path / "reference"
    subprocess.run(["swiftc", "-O", path / "main.swift", "-o", reference], check=True)
    subprocess.run(["cargo", "build", "--release", "--locked", "-j3", "--example", "compare"], cwd=root, check=True)
    target = json.loads(subprocess.check_output(["cargo","metadata","--no-deps","--format-version=1"], cwd=root))["target_directory"]
    rust = Path(target) / "release/examples/compare"
    if "--bench" in sys.argv:
        for tool in [reference,rust]:
            subprocess.run([*runner, tool, "bench"], check=True)
    else:
        inputs = [kind+" "+data.hex() for kind,data in cases()]
        raw = ("\n".join(inputs)+"\n").encode()
        expected, actual = [subprocess.check_output([*runner,tool],input=raw).decode().splitlines() for tool in [reference,rust]]
        if len(expected) != len(inputs) or len(actual) != len(inputs):
            sys.exit(f"expected {len(inputs)} replies each, got Swift {len(expected)} and Rust {len(actual)}")
        errors = [i for i,(a,b) in enumerate(zip(expected,actual)) if a!=b]
        print(len(inputs), "cases,", len(errors), "differences")
        for i in errors[:3]:
            print(inputs[i][:240],expected[i][:360],actual[i][:360])
        if errors:
            sys.exit(1)
        if "--record" in sys.argv:
            (root / "tests/swift.txt").write_text("".join(f"{line} => {output or '-'}\n" for line,output in zip(inputs[:400],expected)))
