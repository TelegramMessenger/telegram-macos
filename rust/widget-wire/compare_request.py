from pathlib import Path
import hashlib, os, random, re, struct, subprocess, sys, tempfile

here = Path(__file__).resolve().parent
pin = "0fa31a8b00da149bf036be21d846c6b123fb3b56"
references = {'WidgetValidatorMessages.swift': ('packages/TelegramXPC/Sources/WidgetEngineContract/WidgetValidatorMessages.swift', '6d919363700136bbbd42485535c1d20532a2a1cdcfb0cd0ec47da077f85ebca0'), 'WidgetWireValue.swift': ('packages/TelegramXPC/Sources/WidgetEngineContract/WidgetWireValue.swift', '08bcd8dcabf8141d4f89a26dea6d49f3d32914c7e8d9f4a3537f50558103e9eb'), 'WidgetEngineLimits.swift': ('packages/TelegramXPC/Sources/WidgetEngineContract/WidgetEngineLimits.swift', '77bea5cccbef9d0bb03bfb8a026773e69e681fdaa5b2fcc5ab237459d3f1d2a9'), 'WidgetEngineMessages.swift': ('packages/TelegramXPC/Sources/WidgetEngineContract/WidgetEngineMessages.swift', '51465df8102a40cb9bcf66b6cfe95ecc72a84cec924bccb3e6d502bfd40cc58f'), 'IsolatedPayload.swift': ('packages/PlatformServices/Sources/PlatformServices/IsolatedPayload.swift', '7d950b255cbcb5434c2f2bb6526f3dd73c766467eb094eabed198a5ded85964f')}

def reference(name):
    path, digest = references[name]
    if os.environ.get("WIDGET_REQUEST_SWIFT_REFERENCE"):
        data = (Path(os.environ["WIDGET_REQUEST_SWIFT_REFERENCE"]) / name).read_bytes()
    else:
        data = subprocess.check_output(["git", "-C", str(here.parents[1]), "show", f"{pin}:{path}"])
    if hashlib.sha256(data).hexdigest() != digest:
        raise ValueError(f"{name}: not the pinned Swift reference")
    return data.decode().replace("import PlatformServices\n", "")

swift_driver = 'import Foundation\nlet bytes = try Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[1]))\nlet out = FileHandle(forWritingAtPath: CommandLine.arguments[2])!\nvar cursor = 0\nfunc take(_ n: Int) -> Data { defer { cursor += n }; return bytes[cursor..<cursor+n] }\nfunc integer(_ n: Int) -> UInt64 { take(n).reduce(0) { ($0 << 8) | UInt64($1) } }\nvar ok = 0, rejected = 0\nwhile cursor < bytes.count {\n    let offset = Int(integer(1))\n    let max = Int64(bitPattern: integer(8))\n    let len = Int(integer(4))\n    let original = take(len)\n    let data: Data\n    if offset > 0 {\n        var padded = Data(repeating: 0x55, count: offset)\n        padded.append(original)\n        data = padded[offset...]\n    } else { data = Data(original) }\n    if let request = WidgetValidatorXPCInterface.decode(WidgetValidatorRequest.self, from: data, max: Int(max)) {\n        out.write(Data([1, request.call.needsAnswer ? 1 : 0]))\n        let result = WidgetValidatorXPCInterface.encode(request)\n        out.write(Data([24, 16, 8, 0].map { UInt8(truncatingIfNeeded: result.count >> $0) }))\n        out.write(result)\n        ok += 1\n    } else { out.write(Data([0])); rejected += 1 }\n}\nprint("accepted", ok, "rejected", rejected)\n'

def generate(input_path):
    r=random.Random(4493)
    calls="reset setTheme ops binary query queryForRenderer rewriteMediaQuery listen preventDefault anim markLoaded warm policy nativeScrolling nativeModel collectGarbage icons".split()
    def u32(v):return struct.pack('>I',v)
    def field(v):return u32(len(v))+v
    def opt(v):return b'\0' if v is None else b'\1'+v
    def msg(call,fields):return field(call)+b''.join(opt(x) for x in fields)
    def record(b,m=None,offset=None):
        if m is None:m=len(b)
        if offset is None:offset=r.choice([0,0,0,1,7,13])
        f.write(struct.pack('>BqI',offset,m,len(b))+b)
    def choice(v):return r.choice([None,v])
    def txt():
        return r.choice([b'',b'\x00',b'\xef\xbb\xbf',b'e\xcc\x81','é'.encode(),'😀中文العربية'.encode(),('abc'+str(r.random())).encode()])
    def packet(i):
        call=r.choice(calls).encode()
        return msg(call,[choice(field(txt())),choice(u32(i%17)+b''.join(field(txt()) for _ in range(i%17))),choice(bytes([i%2])),*[choice(field(r.randbytes(i%47))) for _ in range(3)]])
    with open(input_path,'wb') as f:
        for call in calls:
            for mask in range(64):
                fields=[field(b''),u32(0),b'\0',field(b''),field(b''),field(b'')]
                b=msg(call.encode(),[x if mask&(1<<i) else None for i,x in enumerate(fields)])
                record(b);record(b,len(b)-1);record(b,-1)
        for i in range(16000):
            b=packet(i);record(b)
            record(b[:r.randrange(len(b))])
            p=r.randrange(len(b));record(b[:p]+bytes([r.randrange(256)])+b[p+1:])
            record(b+r.randbytes(r.randint(1,8)))
            record(r.randbytes(r.randrange(96)))
        for n in [4095,4096,4097]:
            record(msg(b'ops',[None,u32(n)+field(b'')*n,None,None,None,None]))
        for bad in (b'\xc0\x80',b'\xed\xa0\x80',b'\xf4\x90\x80\x80',b'\x80',b'\xef\xbb',b'\xff'):
            record(msg(b'query',[field(bad),None,None,None,None,None]))
            record(msg(b'query',[None,u32(1)+field(bad),None,None,None,None]))
        for name in (b'unknown',b'Reset',b'reset\0',b'\xef\xbb\xbfreset',b'a'*64,b'a'*65):
            record(msg(name,[None]*6))
        for n in [(32<<20)-1,32<<20,(32<<20)+1]:
            for pos in (0,3,4,5):
                fields=[None]*6; fields[pos]=field(b'x'*n)
                b=msg(b'binary',fields)
                record(b,len(b),0)
        record(msg(b'ops',[None,u32(0xffffffff),None,None,None,None]))
        record(msg(b'binary',[None,None,None,field(b'Z')+u32(0xffffffff),None,None]))


def run():
    with tempfile.TemporaryDirectory() as tmp:
        tmp = Path(tmp)
        payload = reference("IsolatedPayload.swift")
        wire = reference("WidgetWireValue.swift")
        limits = reference("WidgetEngineLimits.swift")
        engine = reference("WidgetEngineMessages.swift")
        source = reference("WidgetValidatorMessages.swift")
        request = source[:source.index("    public static func encode(_ reply:")] + "}\n" + source[source.index("public struct WidgetValidatorRequest:"):source.index("public struct WidgetValidatorReply:")]
        max_params = re.search(r"package static let maxParams = [0-9_]+", engine).group(0)
        constants = limits + "\npublic enum WidgetEngineXPCInterface { " + max_params + " }\n"
        files = {"Payload.swift": payload, "Wire.swift": wire, "Constants.swift": constants,
                 "Request.swift": request, "Failure.swift": "public enum IsolatedFailureCode: Error { case malformedInput }\n",
                 "main.swift": swift_driver}
        for name, body in files.items():
            (tmp / name).write_text(body)
        swiftc = os.environ.get("SWIFTC", "swiftc")
        subprocess.run([swiftc, "-O", "-swift-version", "5", "-package-name", "Telegram", "-module-cache-path", str(tmp/"cache"),
                        *[str(tmp / n) for n in files], "-o", str(tmp / "swift")], check=True)
        cargo = os.environ.get("CARGO", "cargo")
        subprocess.run([cargo,"build","--manifest-path",str(here/"Cargo.toml"),"--example","compare_request","--release","--offline",
                        "--target-dir",str(tmp/"target")],check=True)
        corpus, swift_out, rust_out = [tmp/n for n in ("input", "swift.out", "rust.out")]
        generate(corpus)
        swift_out.touch()
        subprocess.run([str(tmp/"swift"), str(corpus),str(swift_out)],check=True)
        subprocess.run([str(tmp/"target/release/examples/compare_request"),str(corpus),str(rust_out)],check=True)
        def digest(path):
            checksum = hashlib.sha256()
            with path.open("rb") as stream:
                while block := stream.read(1024 * 1024):
                    checksum.update(block)
            return checksum.hexdigest()
        expected = "293edca26c9da15ca8121937165d2b35e4e713646689e0e8dbacb2dbb825ebe5"
        if digest(swift_out) != expected or digest(rust_out) != expected:
            raise SystemExit("Widget request comparison failed")
        print("83299-case differential SHA-256:", expected)

if __name__ == "__main__":
    run()
