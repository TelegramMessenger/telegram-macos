from pathlib import Path
import argparse, filecmp, hashlib, os, random, statistics, struct, subprocess, tempfile

here = Path(__file__).resolve().parent
pin = "5f7f03e174acc41f8f3717112ecab2926c630e07"
refs = {
    "CallParts.swift": ("packages/CallsMediaIsolation/Sources/CallParts/CallParts.swift", "5d7462445c2b7a3bb462884fb48c60f33a61fdaed3f06f945d79ecb222d37a91"),
    "IsolatedPayload.swift": ("packages/PlatformServices/Sources/PlatformServices/IsolatedPayload.swift", "7d950b255cbcb5434c2f2bb6526f3dd73c766467eb094eabed198a5ded85964f"),
}

def reference(name):
    path, digest = refs[name]
    if os.environ.get("CALL_PARTS_SWIFT_REFERENCE"):
        data = (Path(os.environ["CALL_PARTS_SWIFT_REFERENCE"]) / name).read_bytes()
    else:
        data = subprocess.check_output(["git", "-C", str(here.parents[1]), "show", f"{pin}:{path}"])
    if hashlib.sha256(data).hexdigest() != digest:
        raise ValueError(f"{name}: not the pinned Swift reference")
    return data.decode()

swift_driver = r'''import Foundation
let input = FileHandle.standardInput
let output = FileHandle.standardOutput
func exact(_ count: Int) throws -> Data? {
    var result = Data()
    while result.count < count {
        guard let part = try input.read(upToCount: count-result.count), !part.isEmpty else { return result.isEmpty ? nil : result }
        result.append(part)
    }
    return result
}
func answer(_ kind: UInt8, _ body: Data) -> Data {
    if kind == 0, let film = CallFilm(body) {
        return IsolatedWriter.write { w in
            w.put(UInt8(1)); w.put(film.codec.rawValue); w.put(UInt16(film.width)); w.put(UInt16(film.height)); w.put(film.rotation)
            w.put(UInt32(film.frames.count))
            for f in film.frames { w.put(f.microseconds); w.put(f.isKey); w.put(f.bytes) }
        }
    }
    if kind == 1, let header = CallPartHeader(body) {
        return IsolatedWriter.write { w in
            w.put(UInt8(1)); w.put(header.container); w.put(header.rotation); w.put(header.slice)
        }
    }
    return Data([0])
}
while let head = try exact(5) {
    precondition(head.count == 5)
    let n = head.dropFirst().reduce(0) { $0 * 256 + Int($1) }
    guard let body = try exact(n) else { fatalError("truncated corpus") }
    precondition(body.count == n)
    let kind = head[0] & 1
    let value = (head[0] & 2) != 0 ? (Data([0xaa,0xbb,0x33])+body).dropFirst(3) : body
    let result = answer(kind,value)
    try output.write(contentsOf: IsolatedWriter.write { $0.put(UInt32(result.count)) })
    try output.write(contentsOf: result)
}
'''

speed_driver = r'''import Foundation
func film(_ count: Int, _ frame: Int) -> Data {
    IsolatedWriter.write(capacity: 9 + count * (9 + frame)) { w in
        w.put(UInt8(1)); w.put(UInt16(1280)); w.put(UInt16(720))
        w.put(UInt32(count))
        let bytes = Data(repeating: 0x41, count: frame)
        for i in 0..<count { w.put(UInt32(i * 1000)); w.put(i == 0); w.put(bytes) }
    }
}
func header(_ textCount: Int, _ payloadCount: Int) -> Data {
    var b = Data()
    func le(_ n: Int32) { let x=UInt32(bitPattern:n); for i in 0..<4 { b.append(UInt8(truncatingIfNeeded:x >> (8*i))) } }
    func tl(_ d: Data) {
        let n=d.count
        let head: Int
        if n>=254 { b.append(254); for i in 0..<3 { b.append(UInt8(truncatingIfNeeded:n >> (8*i))) }; head=4 }
        else { b.append(UInt8(n));head=1 }
        b.append(d);b.append(Data(count:(4-(head+n)%4)%4))
    }
    le(Int32(bitPattern:0xa12e810d));tl(Data("mp4".utf8));le(1);le(1);le(0)
    tl(Data(repeating:0x61,count:textCount));le(90);le(1);b.append(Data(repeating:0x41,count:payloadCount))
    return b
}
let kind = CommandLine.arguments[1], n = Int(CommandLine.arguments[2])!, z = Int(CommandLine.arguments[3])!, rounds = Int(CommandLine.arguments[4])!
let body = kind == "film" ? film(n,z) : header(n,z)
let start=DispatchTime.now().uptimeNanoseconds; var sum=0
for _ in 0..<rounds {
    if kind == "film" { if let f=CallFilm(body) {sum += f.frames.count} }
    else { if let h=CallPartHeader(body) {sum += h.slice.count} }
}
print(Double(DispatchTime.now().uptimeNanoseconds-start)/1e6,sum,body.count)
'''

def corpus(path, cases, seed):
    rng=random.Random(seed)
    f=open(path,"wb");counts=[0,0]
    def add(k,body,offset=None):
        if offset is None: offset=rng.randrange(2)
        f.write(bytes([k|(offset<<1)])+struct.pack(">I",len(body))+body); counts[k]+=1
    def be(n): return struct.pack('>I',n)
    def le(n): return struct.pack('<i',n)
    def film(codec,w,h,frames,count=None):
        return struct.pack(">BHHI",codec,w,h,len(frames) if count is None else count)+b''.join(be(t)+bytes([key])+be(len(b) if n is None else n)+b for t,key,b,n in frames)
    def tl(b,mode=0,pad=0):
        if mode==1 or len(b)>=254: prefix=bytes([254])+len(b).to_bytes(3,'little')
        else: prefix=bytes([len(b)])
        return prefix+b+bytes([pad])*((4-(len(prefix)+len(b))%4)%4)
    def header(c=b'mp4',events=2,offset=0,t=b'one',rotation=90,data=b'frame',padding=0,mode=0,marker=0xa12e810d):
        return struct.pack('<I',marker&0xffffffff)+tl(c,mode,padding)+le(1)+le(events)+le(offset)+tl(t,mode,padding)+le(rotation)+le(1)+data
    goodfilm=film(1,640,480,[(0,1,b'',None),(60_000_000,0,b'abc',None)])
    goodheader=header(marker=0xa12e810d)
    for k,b in [(0,goodfilm),(1,goodheader)]:
        for n in range(len(b)+1): add(k,b[:n],0);add(k,b[:n],1)
    for n in [0,1,2,511,512,513]:
        add(0,film(5,4096,4096,[(0,0,b'',None)]*n))
    for c in [0,1,5,6,255]:
        for w in [0,1,4096,4097,65535]:
            for h in [0,1,4096,4097]:
                add(0,film(c,w,h,[(0,0,b'',None)]))
    for t in [0,1,59_999_999,60_000_000,60_000_001,0xffffffff]:
        for flag in [0,1,2,255]:
            for n in [0,1,0xffffffff,8<<20,(8<<20)+1]:
                add(0,film(1,1,1,[(t,flag,b'a',n)]))
    for count in [0,1,2,512,513,0xffffffff]:
        add(0,film(1,1,1,[(0,0,b'a',None)],count=count))
    for c in [b'',b'a',b'a'*32,b'a'*33,b'\xef\xbb\xbf'+b'a'*32,b'\xef\xbb\xbf'*2+b'a'*29,b'\xef\xbb\xbf',b'\xff',b'\xc0\xaf','фильм🎞'.encode(),b'\xed\xa0\x80',b'a'*255]:
        for t in [b'',b'a',b'\xff',b'\xef\xbb\xbf',b'x'*254,b'z'*255]:
            for mode in [0,1]:
                add(1,header(c=c,t=t,mode=mode,marker=0xa12e810d))
    prefix=struct.pack('<I',0xa12e810d)+tl(b'mp4')+le(1)+le(1)+le(0)
    add(1,prefix+bytes([255])+b'x'*255+le(90)+le(1)+b'z')
    for events in [-2147483648,-1,0,1,2147483647]:
        for offset in [-1,0,1,4,5,6,2147483647]:
            for r in [-2147483648,-90,0,360,2147483647]:
                add(1,header(events=events,offset=offset,rotation=r,data=b'frame',padding=255,marker=0xa12e810d))
    for i in range(cases):
        k=i%2; typ=rng.randrange(7)
        if typ==0: b=rng.randbytes(rng.randrange(128))
        elif k==0:
            n=rng.randrange(1,8)
            frames=[(rng.choice([0,60_000_000,rng.randrange(60_000_001)]),rng.randrange(2),rng.randbytes(rng.randrange(0,80)),None) for _ in range(n)]
            b=film(rng.randrange(1,6),rng.randrange(1,4097),rng.randrange(1,4097),frames)
        else:
            c=rng.choice([b'mp4',b'webm',b'',b'\xef\xbb\xbf'+b'x'*32,'видео🎥'.encode(),b'a'*32,b'\xef\xbb\xbf'*2])
            t=rng.choice([b'',b'one',b'\xef\xbb\xbf',b'abc'*90,'元'.encode()])
            data=rng.randbytes(rng.randrange(1,128)); b=header(c=c,t=t,events=rng.randrange(1,5),offset=rng.randrange(len(data)),rotation=rng.randrange(-2147483648,2147483648),data=data,padding=rng.randrange(256),mode=rng.randrange(2),marker=0xa12e810d)
        if typ==2 and b: b=b[:rng.randrange(len(b))]
        if typ==3: b=b+rng.randbytes(rng.randrange(1,8))
        if typ in [4,5] and b:
            b=bytearray(b)
            for _ in range(rng.randrange(1,5)): b[rng.randrange(len(b))]=rng.randrange(256)
            b=bytes(b)
        add(k,b)
    for size in [8<<20,(8<<20)+1]:
        add(0,film(1,1,1,[(1,1,b'a'*size,None)]),1)
    add(0,film(1,1280,720,[(0,1,b'A'*(8<<20),None)]*4),0)
    add(0,film(1,1280,720,[(i*1000,int(i==0),bytes([i%255])*65536,None) for i in range(120)]),1)
    add(1,header(data=b'Z'*(32<<20),marker=0xa12e810d),1)
    f.close();return counts

def run(args, **kw):
    subprocess.run(args, check=True, **kw)

def digest(path):
    h = hashlib.sha256()
    with path.open("rb") as f:
        for chunk in iter(lambda: f.read(1 << 20), b""):
            h.update(chunk)
    return h.hexdigest()

def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--cases", type=int, default=100000)
    parser.add_argument("--seed", type=int, default=4493)
    parser.add_argument("--benchmark", action="store_true")
    args = parser.parse_args()
    if args.cases < 0:
        parser.error("--cases must be nonnegative")
    swiftc = os.environ.get("SWIFTC", "swiftc")
    rustc = os.environ.get("RUSTC", "rustc")
    with tempfile.TemporaryDirectory() as work:
        d = Path(work)
        source = reference("CallParts.swift")
        source = "import Foundation\n" + source[source.index("public struct CallFilm:"):source.index("public extension IsolatedOperationID")]
        (d / "Film.swift").write_text(source)
        (d / "IsolatedPayload.swift").write_text(reference("IsolatedPayload.swift"))
        (d / "Failure.swift").write_text("public enum IsolatedFailureCode: Error { case malformedInput }\n")
        (d / "main.swift").write_text(swift_driver)
        run([swiftc, "-O", "-wmo", "-module-cache-path", str(d / "cache"), str(d / "main.swift"), str(d / "Film.swift"), str(d / "Failure.swift"), str(d / "IsolatedPayload.swift"), "-o", str(d / "swift")])
        iso = d / "libtelegram_isolated_payload.rlib"
        lib = d / "libtelegram_call_parts.rlib"
        run([rustc, "--edition=2024", "-O", "--crate-type", "rlib", "--crate-name", "telegram_isolated_payload", str(here.parent / "isolated-payload/src/lib.rs"), "-o", str(iso)])
        run([rustc, "--edition=2024", "-O", "--crate-type", "rlib", "--crate-name", "telegram_call_parts", str(here / "src/lib.rs"), "--extern", f"telegram_isolated_payload={iso}", "-L", str(d), "-o", str(lib)])
        run([rustc, "--edition=2024", "-O", str(here / "examples/compare.rs"), "--extern", f"telegram_call_parts={lib}", "-L", str(d), "-o", str(d / "rust")])
        counts = corpus(d / "corpus", args.cases, args.seed)
        for name in ("swift", "rust"):
            with (d / "corpus").open("rb") as inp, (d / (name + ".out")).open("wb") as out:
                run([str(d / name)], stdin=inp, stdout=out)
        a, b = d / "swift.out", d / "rust.out"
        if not filecmp.cmp(a, b, shallow=False):
            raise SystemExit(f"mismatch: Swift {digest(a)} Rust {digest(b)}")
        print(f"{sum(counts)} cases ({counts[0]} film, {counts[1]} header) exactly equal: {digest(a)}")
        if args.benchmark:
            (d / "main.swift").write_text(speed_driver)
            run([swiftc, "-O", "-wmo", "-module-cache-path", str(d / "cache"), str(d / "main.swift"), str(d / "Film.swift"), str(d / "Failure.swift"), str(d / "IsolatedPayload.swift"), "-o", str(d / "swift")])
            run([rustc, "--edition=2024", "-O", str(here / "examples/speed.rs"), "--extern", f"telegram_call_parts={lib}", "-L", str(d), "-o", str(d / "rust")])
            inputs = [("film",1,64,100000), ("film",10,10000,10000), ("film",32,32768,1000), ("film",120,65536,80), ("film",4,8<<20,30), ("header",3,64,100000), ("header",20,8<<20,100000), ("header",4096,8<<20,10000), ("header",1<<20,8<<20,100)]
            for kind, n, size, rounds in inputs:
                times = [[], []]
                totals = set()
                for pair in range(7):
                    for j in (pair % 2, (pair + 1) % 2):
                        elapsed, count, length = subprocess.check_output([str(d / ("swift", "rust")[j]), kind, str(n), str(size), str(rounds)], text=True).split()
                        times[j].append(1000 * float(elapsed) / rounds)
                        totals.add((count, length))
                if len(totals) != 1:
                    raise SystemExit(f"benchmark result mismatch: {kind}, {n}, {size}")
                print(kind, n, size, *(round(statistics.median(t), 4) for t in times), "µs Swift/Rust")

if __name__ == "__main__":
    main()
