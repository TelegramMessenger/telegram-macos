import argparse
import hashlib
from pathlib import Path
import random
import subprocess
import tempfile

EXPECTED_CASES = "42bd54c7b6c5a05ae37c0691eddf708f56ac41b4bd793fe9f8ee3b274416b8da"
EXPECTED_ANSWERS = "aa7ceb80744d14c224c91c30a237140318ead525e3ca841536435ce842190f0c"
FORMULA = "f57b11b08f6de27bfa5b53e5eed8e5e292c9d9e55802784af6b7f7b16858244b"
COVERAGE = "4961febf91302e20e35eef3ec5d1d2693b35036b5d445c4e0f7b1c14a43dce67"

def sha(blob):
    return hashlib.sha256(blob).hexdigest()

def corpus(path):
    r = random.Random(4493)
    with path.open("w", newline="\n", encoding="ascii") as f:
        for i in range(5000):
            w = r.randint(1,48); h = r.randint(1,48)
            work = (1<<23) if i%7 else r.randrange(0,2000)
            t = [w,h,*(r.randrange(256) for _ in range(4)),work]
            n = r.randrange(0,16); t.append(n)
            for _ in range(n):
                x = r.randint(-20,w*8+20); y = r.randint(-20,h*8+20)
                xx = x+r.randint(0,100); yy = y+r.randint(0,100)
                pts = [(x,y),(xx,y+r.randint(-8,8)),(xx+r.randint(-4,4),yy),(x+r.randint(-4,4),yy+r.randint(-4,4))]
                if r.random()<.25: pts=pts[:3]
                if r.random()<.5: pts.reverse()
                t.append(len(pts))
                for q in pts: t.extend(q)
            m = r.randrange(0,6); t.append(m)
            for _ in range(m):
                x = r.randrange(-9,w+8); y = r.randrange(-9,h+8); mw = r.randrange(1,12); mh = r.randrange(1,12); rgba = r.randrange(2)
                t += [x,y,mw,mh,rgba]
                for _ in range(mw*mh):
                    a = r.randrange(256)
                    t.extend([r.randrange(a+1),r.randrange(a+1),r.randrange(a+1),a] if rgba else [a])
            f.write(" ".join(map(str,t))+"\n")

def run(args, **kw):
    subprocess.run([str(x) for x in args], check=True, **kw)

def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--reference", type=Path)
    parser.add_argument("--path-raster", type=Path, default=Path(__file__).resolve().parent.parent/"path-raster")
    parser.add_argument("--swiftc", default="swiftc")
    parser.add_argument("--rustc", default="rustc")
    a=parser.parse_args()
    root=Path(__file__).resolve().parents[2]
    revision="3e1b50169ec15662c1c4951030ade8192da9988b"
    def reference(path):
        if a.reference is not None:
            return (a.reference/path).read_bytes()
        return subprocess.check_output(["git","show",revision+":"+path],cwd=root)
    source=reference("packages/PlatformServices/Sources/PlatformServices/PlatformFormulaRaster.swift")
    coverage=reference("packages/PlatformServices/Sources/PathRaster/PathRaster.swift")
    if sha(source) != FORMULA or sha(coverage) != COVERAGE:
        raise SystemExit("Swift reference does not match the recorded hashes")
    original=source.decode("utf-8")
    body=original[original.index("    func pixels()"):original.index("    mutating func draw(")]
    crate=Path(__file__).resolve().parent
    with tempfile.TemporaryDirectory() as d:
        d=Path(d)
        (d/"Canvas.swift").write_text('import Foundation\nstruct PlatformColor {\n let components: [Double]\n let space = 0\n}\nstruct PlatformTextMask {\n let x:Int,y:Int,width:Int,height:Int\n let isRGBA:Bool\n let bytes:[UInt8]\n}\nstruct PlatformPixels {\n let premultipliedRGBA: Data\n let colorSpace: Int\n}\nstruct FormulaCanvas {\n let height:Int,width:Int\n let color:PlatformColor\n let shapes:[[PathPoint]]\n let letters:[PlatformTextMask]\n let remainingWork:Int\n'+body+"}\n")
        (d/"main.swift").write_text('import Foundation\nwhile let line=readLine() {\n var tokens=line.split(separator:" ").makeIterator()\n func value()->Int { Int(tokens.next()!)! }\n let w=value(),h=value(),colors=(0..<4).map {_ in Double(value())/255},work=value()\n let count=value()\n var shapes:[[PathPoint]]=[]\n for _ in 0..<count {\n   let n=value(); var p:[PathPoint]=[]\n   for _ in 0..<n {p.append(PathPoint(Double(value())/8,Double(value())/8))}\n   shapes.append(p)\n }\n var masks:[PlatformTextMask]=[]\n let m=value()\n for _ in 0..<m {\n  let x=value(),y=value(),mw=value(),mh=value(),rgba=value()==1\n  let bytes=(0..<mw*mh*(rgba ? 4 : 1)).map{_ in UInt8(value())}\n  masks.append(PlatformTextMask(x:x,y:y,width:mw,height:mh,isRGBA:rgba,bytes:bytes))\n }\n let c=FormulaCanvas(height:h,width:w,color:PlatformColor(components:colors),shapes:shapes,letters:masks,remainingWork:work)\n guard let result=c.pixels() else {print("none");continue}\n let hex=Array("0123456789abcdef".utf8)\n var out=[UInt8]();out.reserveCapacity(result.premultipliedRGBA.count*2)\n for b in result.premultipliedRGBA {out.append(hex[Int(b>>4)]);out.append(hex[Int(b&15)])}\n print(String(decoding:out,as:UTF8.self))\n}\n')
        (d/"PathRaster.swift").write_bytes(coverage)
        corpus(d/"cases.txt")
        if sha((d/"cases.txt").read_bytes()) != EXPECTED_CASES:
            raise SystemExit("Generated corpus does not match the recorded hash")
        suffix=".exe" if __import__("os").name=="nt" else ""
        sw=d/("reference"+suffix);ru=d/("candidate"+suffix)
        run([a.swiftc,"-O","-whole-module-optimization","-module-cache-path",d/"swift-cache",d/"PathRaster.swift",d/"Canvas.swift",d/"main.swift","-o",sw])
        path_lib=d/"libpath_raster.rlib"; lib=d/"libtelegram_formula_raster.rlib"
        run([a.rustc,"--edition=2024","-O","--crate-type=rlib","--crate-name","path_raster",a.path_raster/"src/lib.rs","-o",path_lib])
        run([a.rustc,"--edition=2024","-O","--crate-type=rlib","--crate-name","telegram_formula_raster",crate/"src/lib.rs","--extern",f"path_raster={path_lib}","-o",lib])
        run([a.rustc,"--edition=2024","-O","--test",crate/"tests/raster.rs","--extern",f"path_raster={path_lib}","--extern",f"telegram_formula_raster={lib}","-L",f"dependency={d}","-o",d/("tests"+suffix)])
        run([d/("tests"+suffix)])
        run([a.rustc,"--edition=2024","-O",crate/"examples/compare.rs","--extern",f"path_raster={path_lib}","--extern",f"telegram_formula_raster={lib}","-L",f"dependency={d}","-o",ru])
        for binary,name in [(sw,"old"),(ru,"new")]:
            with (d/"cases.txt").open("rb") as input, (d/name).open("wb") as output:
                run([binary],stdin=input,stdout=output)
        old=(d/"old").read_bytes().replace(b"\r\n",b"\n")
        new=(d/"new").read_bytes().replace(b"\r\n",b"\n")
        if old != new or sha(old) != EXPECTED_ANSWERS or len(old.splitlines()) != 5000:
            raise SystemExit("Swift/Rust comparison or recorded reference answers differ")
        print("5000 cases, original refusals",old.count(b"none\n"),"0 mismatches, SHA256",sha(old))

if __name__=="__main__":
    main()
