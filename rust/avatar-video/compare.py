import random
import struct
import subprocess
import sys
import tempfile
from pathlib import Path

HERE = Path(__file__).resolve().parent
REFERENCE = "9a78ae7ebb7eb28caa8c996df5b13d43ae87a197"

def swift(path):
    return subprocess.check_output(["git", "show", f"{REFERENCE}:packages/AvatarEditorUI/{path}.swift"], cwd=HERE, text=True)

def sources():
    files = ("AvatarVideoFrameSequence", "EditedAvatarVideoRange", "EditedAvatarVideoComposition", "VideoAvatarCommand", "VideoAvatarRequests")
    return "\n".join(swift("Sources/AvatarEditorUI/FrameSequence/"+f) for f in files) + "\n"

DRIVER = r'''
#if canImport(CoreGraphics)
import CoreGraphics
#endif
func bits(_ v: Double?) -> String { v.map { $0.isNaN ? "n" : String($0.bitPattern, radix:16) } ?? "-" }
func geometry(_ g: EditedAvatarVideoGeometry?) -> String {
    guard let g else { return "-" }
    let m = g.transform
    return [g.size.width,g.size.height,m.m11,m.m12,m.m21,m.m22,m.tX,m.tY].map { bits(Double($0)) }.joined(separator:",")
}
func command(_ i: Int, _ a: [Double]) -> String {
    let square: Argument = .fields(["x":.number(a[0]),"y":.number(a[1]),"side":.number(a[2])])
    let view: Argument = .fields(["width":.number(a[3]),"height":.number(a[4])])
    let start = Argument.number(a[5]), end = Argument.number(a[6]), flag = Argument.flag((i/6)%2==0)
    let id = Argument.number(Double(i%11-1)), tile = Argument.number(a[7]), frame: Argument = (i/6)%3==0 ? nil : .number(a[8])
    let names = ["playback","thumbnails","preview","export","stop","other"]
    var args: [Argument] = [[start,end,frame,flag],[square,view,id,tile],[id,frame,square,view,start,end,tile,flag],[id,square,view,start,end,frame],[],[]][i%6]
    if i%7==0 && !args.isEmpty { args.removeLast() }
    if i%13==0 && !args.isEmpty { args[i%args.count] = nil }
    func crop(_ c:VideoAvatarCrop) -> String {
        var requests = VideoAvatarRequests()
        let old = requests.beginThumbnails(for:c), play = requests.begin(.playback)
        if i%5==0 { requests.stop() }
        return [c.rect.origin.x,c.rect.origin.y,c.rect.width,c.size.width,c.size.height].map { bits(Double($0)) }.joined(separator:",") + ":\(requests.needsThumbnails(for:c)),\(requests.isLatest(old,.thumbnails)),\(requests.isLatest(play,.playback)),\(requests.begin(.preview)),\(requests.nextRevision())"
    }
    func trim(_ t:VideoAvatarTrim) -> String { [bits(t.start),bits(t.end),bits(t.playhead(at:a[8], duration:a[9]))].joined(separator:",") }
    switch VideoAvatarCommand(names[i%6], args:args) {
    case let .playback(t,p,b): return "p \(trim(t)) \(bits(p)) \(b)"
    case let .thumbnails(c,n,s): return "t \(crop(c)) \(n) \(bits(s))"
    case let .preview(r,f,c,t,s,b): return "v \(r) \(bits(f)) \(crop(c)) \(trim(t)) \(bits(s)) \(b)"
    case let .export(r,c,t,f): return "e \(r) \(crop(c)) \(trim(t)) \(bits(f))"
    case .stop: return "s"
    case nil: return "-"
    }
}
while let line = readLine() {
    let p = line.split(separator:" "), i = Int(p[1])!
    if p[0]=="F" {
        guard var seq = AvatarVideoFrameSequence(startFrame:Int32(p[2])!,endFrame:Int32(p[3])!,fps:Int(p[4])!) else { print("-");continue }
        var result = "\(seq.duration.ticks),\(seq.duration.timescale)"
        for _ in 0..<4 {
            guard let f = seq.next() else { break }
            result += " \(f.frame),\(f.time.ticks),\(f.time.timescale),\(f.progress.bitPattern)"
        }
        print(result);continue
    }
    let a = p.dropFirst(2).map { Double(bitPattern:UInt64($0,radix:16)!) }
    switch p[0] {
    case "R":
        guard let r = EditedAvatarVideoRange(duration:a[0],leftTrim:a[1],rightTrim:a[2],keyFrame:i%3==0 ? nil : a[3]) else { print("-");continue }
        print(r.startTicks,r.endTicks,r.thumbnailTicks,bits(r.keyFrame),bits(r.start),bits(r.end),bits(r.thumbnailTime))
    case "G":
        let g = EditedAvatarVideoGeometry(naturalSize:CGSize(width:a[0],height:a[1]),transform:AffineTransform(m11:a[2],m12:a[3],m21:a[4],m22:a[5],tX:a[6],tY:a[7]))
        print(geometry(g),geometry(g?.cropped(selection:CGRect(x:a[8],y:a[9],width:a[10],height:a[11]),viewSize:CGSize(width:a[12],height:a[13]))))
    default:
        let replies = VideoAvatarPreviewReply.received(images:i%3 != 1,animated:i%2==0).map { "\($0.event.name)=\($0.event.flag)" }.joined(separator:",")
        let name = ["videoAvatar:cover","videoAvatar:coverSmall","a:::thumb:+1","videoAvatar:thumb:-1","a:",":a:x","videoAvatar:thumb:2:more","videoAvatar:thumb:90000000000000000000"][i%8]
        let image = VideoAvatarImages(thumbnails:[0,1,2],cover:3,coverSmall:4).image(named:name)
        print(command(i,a), replies, VideoAvatarImages<Int>.handles(name), image?.image ?? -1, image?.animated.description ?? "-")
    }
}
'''

def inputs():
    r = random.Random(4493)
    edge = [0., -0., 0.00001, 0.5, 1., -1., 2**63/1000, 1e-300, 1e300, float("inf"), -float("inf"), float("nan")]
    for j in range(50010):
        start = r.randrange(2**31 - 1024)
        yield f"F {j} {start} {start+r.randint(-1,1024)} {r.choice([1, 24, 30, 59, 60, 120, r.randint(1,1000), 2**31-1, 2**31, 0])}"
        matrix = r.choice([[1,0,0,1],[0,1,-1,0],[-1,0,0,1],[0,-1,1,0],[r.uniform(-1,1) for _ in range(4)]])
        for kind, a in [
            ("R",[r.choice([r.uniform(0,120),r.random()/10]),r.random()/2,0.5+r.random()/2,r.uniform(-1,2)]),
            ("G",[640,480,*matrix,r.uniform(-600,600),r.uniform(-500,500),r.uniform(-40,230),r.uniform(-40,220),r.uniform(1,240),r.uniform(1,240),240,320]),
            ("C",[r.random(),r.random(),r.random()*320,320,240,r.random(),r.random(),r.random()*80,r.random(),r.random()*5])]:
            if j%5==0:
                a[r.randrange(len(a))] = r.choice(edge)
            yield f"{kind} {j} " + " ".join(struct.pack(">d", x).hex() for x in a)

def main():
    cases = list(inputs())
    def run(cmd):
        return subprocess.check_output(cmd,cwd=HERE,input="\n".join(cases)+"\n",text=True).splitlines()
    with tempfile.TemporaryDirectory() as folder:
        path = Path(folder) / "main.swift"
        tests = swift("Tests/AvatarEditorUITests/FrameSequence/VideoAvatarCommandTests")
        path.write_text(sources() + "private enum Argument" + tests.split("private enum Argument")[1].split("final class")[0] + DRIVER)
        program = path.with_suffix("")
        subprocess.run(["swiftc","-O",path,"-o",program],check=True)
        expected = run([program])
    actual = run(["cargo","run","--quiet","--release","--example","compare"])
    if len(cases) != len(expected) or len(cases) != len(actual):
        sys.exit("Missing answers")
    diff = [i for i in range(len(cases)) if actual[i] != expected[i]]
    for i in diff[:3]:
        print(cases[i], expected[i], actual[i])
    print(f"{len(cases)} cases, {len(diff)} differences")
    if diff:
        sys.exit(1)
    if "--record" in sys.argv:
        (HERE / "tests/swift.txt").write_text("".join(f"{c} => {a}\n" for c,a in zip(cases[:400],expected)))

if __name__ == "__main__":
    main()
