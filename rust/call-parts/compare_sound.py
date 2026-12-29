from pathlib import Path
import argparse, filecmp, hashlib, os, random, re, statistics, struct, subprocess, tempfile, unicodedata

here = Path(__file__).resolve().parent
pin = "a4d5a242a128c8dc4f6309de0ab14ff968e264d2"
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
let input = FileHandle.standardInput, output = FileHandle.standardOutput
func exact(_ count: Int) throws -> Data? {
    var result = Data()
    while result.count < count {
        guard let part = try input.read(upToCount: count-result.count), !part.isEmpty else { return result.isEmpty ? nil : result }
        result.append(part)
    }
    return result
}
func answer(_ body: Data) -> Data {
    guard let sound = CallSound(body) else { return Data([0]) }
    let channels = sound.videoChannels.sorted { $0.key.utf8.lexicographicallyPrecedes($1.key.utf8) }
    return IsolatedWriter.write { w in
        w.put(UInt8(1)); w.put(UInt32(sound.milliseconds)); w.put(UInt32(channels.count))
        for (name,channel) in channels { w.put(name); w.put(channel) }
        w.put(UInt32(sound.voices.count))
        for voice in sound.voices { w.put(voice.source); w.put(UInt32(voice.start)); w.put(voice.samples) }
    }
}
while let head = try exact(5) {
    precondition(head.count == 5)
    let n = head.dropFirst().reduce(0) { $0*256+Int($1) }
    guard let body = try exact(n) else { fatalError("truncated corpus") }
    precondition(body.count == n)
    let value = head[0] == 1 ? (Data([0xfa,0x33])+body).dropFirst(2) : body
    let result = answer(value)
    try output.write(contentsOf: IsolatedWriter.write { $0.put(UInt32(result.count)) })
    try output.write(contentsOf: result)
}
'''
speed_driver = r'''import Foundation
let n=Int(CommandLine.arguments[1])!, size=Int(CommandLine.arguments[2])!, rounds=Int(CommandLine.arguments[3])!
let samples=Data(repeating:0x41,count:size)
let body=IsolatedWriter.write(capacity: 9+n*(12+size)) { w in
 w.put(UInt32(1000)); w.put(UInt32(4))
 for i in 0..<4 { w.put("endpoint\(i)"); w.put(Int32(i+1)) }
 w.put(UInt32(n))
 for i in 0..<n { w.put(UInt32(i)); w.put(UInt32(0)); w.put(samples) }
}
let now=DispatchTime.now().uptimeNanoseconds;var sum=0
for _ in 0..<rounds { if let sound=CallSound(body) {sum += sound.voices.count + sound.videoChannels.count} }
print(Double(DispatchTime.now().uptimeNanoseconds-now)/1e6,sum,body.count)
'''

def corpus(path, cases, seed):
    rng=random.Random(seed)
    f=open(path,'wb');n=0
    def add(b):
     nonlocal n
     f.write(bytes([n%2])+struct.pack('>I',len(b))+b);n+=1
    def u(n):return struct.pack('>I',n)
    def i(n):return struct.pack('>i',n)
    def sound(ms,channels,voices,cn=None,vn=None):
     return u(ms)+u(len(channels) if cn is None else cn)+b''.join(u(len(name))+name+i(channel) for name,channel in channels)+u(len(voices) if vn is None else vn)+b''.join(u(src)+u(start)+u(len(s) if length is None else length)+s for src,start,s,length in voices)
    names=[b'',b'abc',b'\xef\xbb\xbf',b'\xef\xbb\xbfabc',b'\xff','é'.encode(),'e\u0301'.encode(),'\u212b'.encode(),'A\u030a'.encode(),'\uac00'.encode(),'\u1100\u1161'.encode(),'\u0344'.encode(),'\u0308\u0301'.encode(),b'x'*255,b'x'*256,b'\x00',b'\xed\xa0\x80']
    for a in names:
     for b in names:
      add(sound(1000,[(a,1),(b,2)],[(1,0,b'ab',None)]))
    for cp in range(0x110000):
     if 0xd800<=cp<=0xdfff:continue
     a=chr(cp);b=unicodedata.normalize('NFD',a)
     if a!=b:
      add(sound(0,[(a.encode(),1),(b.encode(),2)],[]))
      add(sound(0,[(b.encode(),1),(a.encode(),2)],[]))
    table=(here.parent/"characters/src/decompositions.rs").read_text()
    pairs=[]
    for code,esc in re.findall(r'\(0x([0-9A-Fa-f]+), "((?:\\u\{[0-9A-Fa-f]+\})+)"\)',table):
        a=chr(int(code,16))
        b="".join(chr(int(x,16)) for x in re.findall(r"\\u\{([0-9A-Fa-f]+)\}",esc))
        pairs.extend([(a,b),(b,a)])
    marks=[chr(i) for i in range(0x300,0x370) if unicodedata.combining(chr(i))]
    for _ in range(2000):
        a="a"+"".join(rng.choices(marks,k=rng.randrange(1,8)))
        pairs.append((a,unicodedata.normalize("NFD",a)))
    for a,b in pairs:
        add(sound(0,[(a.encode(),1),(b.encode(),2),(("\ufeff"+a).encode(),3),(("\ufeff"+b).encode(),4)],[]))
    for ms in [0,1,59999,60000,60001,0xffffffff]:
     for cn in [0,1,32,33,0xffffffff]:
      for vn in [0,1,256,257,0xffffffff]:
       add(sound(ms,[(b'a',1)],[(0,0,b'aa',None)],cn,vn))
    for start in [0,1,47999,48000,48001,0xffffffff]:
     for size in [0,1,2,96000,96001]:
      add(sound(1,[],[(0,start,b'a'*size,None)]))
    for r in range(cases):
     typ=rng.randrange(7)
     channels=[(rng.choice(names[:-1]),rng.randrange(1,33)) for _ in range(rng.randrange(0,10))]
     voices=[(rng.randrange(0xffffffff),rng.randrange(48001),rng.randbytes(rng.randrange(0,20)*2),None) for _ in range(rng.randrange(0,5))]
     b=sound(rng.randrange(60001),channels,voices)
     if typ==0:b=rng.randbytes(rng.randrange(100))
     elif typ==1:b=b[:rng.randrange(len(b))]
     elif typ==2:b+=rng.randbytes(rng.randrange(1,5))
     elif typ in [3,4]:
      b=bytearray(b);b[rng.randrange(len(b))]=rng.randrange(256);b=bytes(b)
     add(b)
    add(sound(60000,[(b'x'*255,32)]*32,[(j,0,b'A'*96000,None) for j in range(80)]))
    f.close();return n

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
    parser.add_argument("--cases", type=int, default=50000)
    parser.add_argument("--seed", type=int, default=4493)
    parser.add_argument("--benchmark", action="store_true")
    args = parser.parse_args()
    if args.cases < 0:
        parser.error("--cases must be nonnegative")
    swiftc = os.environ.get("SWIFTC", "swiftc")
    rustc = os.environ.get("RUSTC", "rustc")
    with tempfile.TemporaryDirectory() as work:
        d=Path(work)
        source=reference("CallParts.swift")
        (d/"Sound.swift").write_text("import Foundation\n"+source[source.index("public struct CallSound:"):source.index("public struct CallFilm:")])
        (d/"IsolatedPayload.swift").write_text(reference("IsolatedPayload.swift"))
        (d/"Failure.swift").write_text("public enum IsolatedFailureCode: Error { case malformedInput }\n")
        (d/"main.swift").write_text(swift_driver)
        swift=[swiftc,"-swift-version","5","-O","-wmo","-module-cache-path",str(d/"cache"),str(d/"main.swift"),str(d/"Sound.swift"),str(d/"Failure.swift"),str(d/"IsolatedPayload.swift"),"-o",str(d/"swift")]
        run(swift)
        iso=d/"libtelegram_isolated_payload.rlib";chars=d/"libtelegram_characters.rlib";lib=d/"libtelegram_call_parts.rlib"
        run([rustc,"--edition=2024","-O","--crate-type","rlib","--crate-name","telegram_isolated_payload",str(here.parent/"isolated-payload/src/lib.rs"),"-o",str(iso)])
        run([rustc,"--edition=2024","-O","--crate-type","rlib","--crate-name","telegram_characters",str(here.parent/"characters/src/lib.rs"),"-o",str(chars)])
        run([rustc,"--edition=2024","-O","--crate-type","rlib","--crate-name","telegram_call_parts",str(here/"src/lib.rs"),"--extern",f"telegram_isolated_payload={iso}","--extern",f"telegram_characters={chars}","-L",str(d),"-o",str(lib)])
        def build_example(name):
            run([rustc,"--edition=2024","-O",str(here/f"examples/{name}.rs"),"--extern",f"telegram_call_parts={lib}","-L",str(d),"-o",str(d/"rust")])
        build_example("compare_sound")
        count=corpus(d/"corpus",args.cases,args.seed)
        for name in ("swift","rust"):
            with (d/"corpus").open("rb") as inp, (d/(name+".out")).open("wb") as out:
                run([str(d/name)],stdin=inp,stdout=out)
        a,b=d/"swift.out",d/"rust.out"
        if not filecmp.cmp(a,b,shallow=False):
            raise SystemExit(f"mismatch: Swift {digest(a)} Rust {digest(b)}")
        print(f"{count} exact cases, Unicode {unicodedata.unidata_version}: {digest(a)}")
        if args.benchmark:
            (d/"main.swift").write_text(speed_driver)
            run(swift)
            build_example("speed_sound")
            for n,size,rounds in [(1,64,100000),(4,16000,10000),(10,96000,1000),(80,96000,100)]:
                times=[[],[]];totals=set()
                for pair in range(7):
                    for j in (pair%2,(pair+1)%2):
                        elapsed,count,length=subprocess.check_output([str(d/("swift","rust")[j]),str(n),str(size),str(rounds)],text=True).split()
                        times[j].append(1000*float(elapsed)/rounds);totals.add((count,length))
                if len(totals)!=1: raise SystemExit("benchmark mismatch")
                print(n,size,*(round(statistics.median(t),4) for t in times),"µs Swift/Rust")

if __name__=="__main__":
    main()
