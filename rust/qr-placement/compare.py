import random
import struct
import subprocess
import sys
import tempfile
from pathlib import Path

HERE = Path(__file__).resolve().parent
QR = HERE.parents[1] / "packages/QrStudioUI/Sources/QrStudioModel"
motion = (QR / "QrStudioMotion.swift").read_text()
source = "".join((QR / f"QrStudio{name}.swift").read_text() + "\n" for name in ["CardMetrics", "ExportLayout", "Pointer"])
source += motion[motion.index("package final class QrStudioPan"):motion.index("package struct QrStudioEdgeSqueeze")]
source += motion[motion.index("package final class QrStudioDrift"):motion.index("package struct QrStudioLattice")]
source = source.replace("import LoomGeometry", "#if canImport(CoreGraphics)\nimport CoreGraphics\n#endif")
source += r'''
func bits(_ v:Double)->String { v.isNaN ? "nan" : String(v.bitPattern, radix:16) }
func answer(_ line:String) {
    let a = line.split(separator:" ").map { Double(bitPattern:UInt64($0,radix:16)!) }
    let screen = CGSize(width:a[0],height:a[1]), size = CGSize(width:a[2],height:a[3])
    let canvas = QrStudioExportCanvas.screen(size:CGSize(width:a[4],height:a[5]),scale:a[6])
    let p = CGPoint(x:a[7],y:a[8]), t = a[9]
    let r = QrStudioCardMetrics.cardRect(screen:screen,cardSize:size,showsUsername:a[6]>1)
    let c = QrStudioExportLayout.cardRect(canvas:canvas.size,cardSize:size,screenSize:screen,screenCard:r)
    let q = QrStudioExportLayout.map(p,screenCard:r,card:c)
    var tilt = QrStudioTilt(), drag = QrStudioDrag()
    let pan = QrStudioPan(), d = QrStudioDrift()
    tilt.point(at:p,in:screen)
    tilt.step()
    drag.move(dx:0,dy:0,ended:false,at:0,pan:pan)
    drag.move(dx:a[7],dy:a[8],ended:false,at:0.02,pan:pan)
    drag.move(dx:a[7],dy:a[8],ended:true,at:a[10],pan:pan)
    let o = pan.offset(at:t), s = pan.stretch(at:t)
    d.record(0,d.path(at:0),d.flow(at:0,tilt:tilt.value))
    d.record(a[10],d.path(at:a[10]),d.flow(at:a[10],tilt:tilt.value))
    let sample = d.sample(at:t)
    let values:[Double] = [r.origin.x,r.origin.y,c.origin.x,c.origin.y,c.size.width,c.size.height,q.x,q.y,
        canvas.pixelSize.width,canvas.pixelSize.height,tilt.value.x,tilt.value.y,o.width,o.height,s.width,s.height,
        pan.isActive(at:t) ? 1:0,sample.t,sample.w.x,sample.w.y,sample.flow.x,sample.flow.y]
    print(values.map(bits).joined(separator:" "))
}
if CommandLine.arguments.count > 1 {
    for n in [1,120] {
        let loops = 120000 / n
        var times = [Double](), sum = 0.0
        for _ in 0..<11 {
            let d = QrStudioDrift()
            let start = DispatchTime.now().uptimeNanoseconds
            for i in 0..<loops { sum += d.path(at:Double(i%2)*Double(n)/60).x }
            times.append(Double(DispatchTime.now().uptimeNanoseconds-start)/Double(loops))
        }
        print(n,times.sorted()[5],sum)
    }
} else { while let line = readLine(){ answer(line) } }
'''


def cases():
    rng = random.Random(4493)
    odd = [0., -0., 1., -1., 5e-324, 1e300, -1e300, float("inf"), -float("inf"), float("nan")]
    for i in range(200000):
        a = [rng.choice(odd) if rng.random() < 0.14 else rng.uniform(-20, 800) for _ in range(9)]
        if i % 4 == 0:
            a[4:6] = a[:2]
        a += [rng.uniform(-0.2, 1.9), rng.uniform(-0.1, 0.7)] if i % 500 else [0., 0.]
        if i % 500 == 0:
            a[:6] = [400., 800., 300., 319., 360., 640.]
        yield " ".join(struct.pack(">d", x).hex() for x in a) + "\n"


def main(folder):
    swift = folder / "swift"
    (folder / "main.swift").write_text(source)
    subprocess.run(["swiftc", "-package-name", "QR", "-O", folder / "main.swift", "-o", swift], check=True)
    subprocess.run(["cargo", "build", "--release", "-p", "telegram-qr-placement", "--example", "placement"], cwd=HERE, check=True)
    rust = HERE.parent / "target/release/examples/placement"
    if "--bench" in sys.argv:
        for program in [swift, rust]:
            subprocess.run([program, "bench"], check=True)
        return
    inputs = folder / "inputs"
    with inputs.open("w") as f:
        f.writelines(cases())
    for program in [swift, rust]:
        with inputs.open() as f, (folder / (program.name + ".txt")).open("w") as out:
            subprocess.run([program], stdin=f, stdout=out, check=True)
    differences = 0
    recorded = []
    with inputs.open() as f, (folder / "swift.txt").open() as s, (folder / (rust.name + ".txt")).open() as r:
        for i, (case, expected, actual) in enumerate(zip(f, s, r, strict=True)):
            if expected != actual:
                differences += 1
                if differences <= 3:
                    print(i, case, [(j,x,y) for j,(x,y) in enumerate(zip(expected.split(),actual.split())) if x!=y][:4])
            if i % 500 == 0:
                recorded.append(case.strip() + " => " + expected)
    print(i + 1, "cases,", differences, "differences")
    if differences:
        sys.exit(1)
    if "--record" in sys.argv:
        (HERE / "tests/swift.txt").write_text("".join(recorded))


if __name__ == "__main__":
    with tempfile.TemporaryDirectory() as tmp:
        main(Path(tmp))
