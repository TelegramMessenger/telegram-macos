#!/usr/bin/env python3
import math, pathlib, random, struct, subprocess, sys, tempfile

here = pathlib.Path(__file__).resolve().parent
source = here.parent.parent / "packages/ChatCore/Sources/AlbumGeometry/ChatAlbumGrid.swift"

driver = r'''
var rounds = 0
if CommandLine.arguments.count > 1 { rounds = Int(CommandLine.arguments[1])! }
var sink = 0.0
while let line = readLine() {
    var words = line.split(separator: " ").makeIterator()
    func next() -> Double { Double(bitPattern: UInt64(words.next()!, radix: 16)!) }
    let maxSize = CGSize(width: next(), height: next())
    let spacing = CGFloat(next()), minWidth = CGFloat(next()), preview = next() != 0, scale = CGFloat(next())
    let count = Int(next())
    let sizes = (0 ..< count).map { _ in CGSize(width: next(), height: next()) }
    func grid() -> ChatAlbumGrid {
        ChatAlbumGrid(sizes: sizes, maxSize: maxSize, spacing: spacing, minWidth: minWidth, preview: preview, scale: scale)
    }
    if rounds > 0 {
        var times: [Double] = []
        for _ in 0 ..< 15 {
            let start = DispatchTime.now().uptimeNanoseconds
            for _ in 0 ..< rounds { sink += Double(grid().size.width) }
            times.append(Double(DispatchTime.now().uptimeNanoseconds - start) / 1000 / Double(rounds))
        }
        print(count, String(format: "%.3f", times.sorted()[7]))
        continue
    }
    let result = grid()
    var output: [String] = []
    func word(_ value: CGFloat) { output.append(String(value.isNaN ? UInt64.max : Double(value).bitPattern, radix: 16)) }
    word(result.size.width); word(result.size.height)
    for cell in result.cells {
        let image = cell.imageFrame
        word(cell.aspectRatio); word(CGFloat(cell.corners.rawValue))
        for f in [cell.layoutFrame, image] { word(f.origin.x); word(f.origin.y); word(f.size.width); word(f.size.height) }
    }
    for range in ChatAlbumGrid.batches(Array(0 ..< count), joined: { sizes[$0].width <= sizes[$1].width }) {
        word(CGFloat(range.lowerBound)); word(CGFloat(range.upperBound))
    }
    print(output.joined(separator: " "))
}
if sink.isNaN { print(sink) }
'''

def line(maximum, spacing, minimum, preview, scale, sizes):
    values = [*maximum, spacing, minimum, preview, scale, len(sizes)]
    for size in sizes:
        values += size
    return " ".join(struct.pack(">d", float(v)).hex() for v in values)

def side(r):
    k = r.random()
    if k < 0.45: return r.randint(1, 4000)
    if k < 0.8: return r.uniform(1, 2000)
    if k < 0.9: return r.choice([80, 100, 120, 160, 200, 320, 640, 1280])
    return r.choice([0.0, -0.0, -1, -100.5, 1e-300, 1e300, 5e-324, math.inf, -math.inf, math.nan])

def cases(count):
    r = random.Random(7)
    for _ in range(count):
        odd = r.random() < 0.15
        pick = lambda normal: side(r) if odd and r.random() < 0.4 else normal
        n = r.choice([0, 1, 2, 2, 3, 3, 4, 4, 5, 6, 7, 8, 9, 10, 10, 11, 13, 25])
        base = r.choice([(100, 100), (200, 100), (100, 200), None])
        sizes = [list(base) if base and r.random() < 0.5 else [side(r), side(r)] for _ in range(n)]
        maximum = (pick(r.choice([320, 303, 400, 500.5])), pick(r.choice([320, 302, 430, 180])))
        yield line(maximum, pick(r.choice([0, 1, 2, 4])), pick(r.choice([0, 0, 200, 320, 600])),
                   int(r.random() < 0.1), pick(r.choice([1, 2, 3, 1.5])), sizes)

def build(folder):
    folder = pathlib.Path(folder)
    text = source.read_text() + driver
    (folder / "main.swift").write_text(text)
    subprocess.run(["swiftc", "-O", "main.swift", "-o", "swift-grid"], cwd=folder, check=True)
    return folder / "swift-grid"

if __name__ == "__main__":
    rust = sys.argv[1]
    total = int(sys.argv[2]) if len(sys.argv) > 2 and sys.argv[2].isdigit() else 200000
    with tempfile.TemporaryDirectory() as folder:
        swift = build(folder)
        data = "\n".join(cases(total)) + "\n"
        answers = [subprocess.run([str(p)], input=data, capture_output=True, text=True, check=True).stdout.splitlines()
                   for p in (swift, rust)]
        differ = sum(a != b for a, b in zip(*answers))
        if "--record" in sys.argv:
            lines = data.splitlines()
            keep = [i for i in range(len(lines)) if len(lines[i]) + len(answers[0][i]) < 2600][:250]
            (here / "tests/swift.txt").write_text("".join(f"{lines[i]}\n{answers[0][i]}\n" for i in keep))
        print(f"{total} inputs, {len(answers[0])} and {len(answers[1])} answers, {differ} differences")
        sys.stdout.flush()
        bench = []
        r = random.Random(3)
        for n in (1, 2, 3, 4, 10):
            bench.append(line((320, 320), 2, 0, 0, 2, [[r.randint(600, 1600), r.randint(600, 1600)] for _ in range(n)]))
        for name, program in (("Swift", swift), ("Rust", rust)):
            print(name)
            print(subprocess.run([str(program), "2000"], input="\n".join(bench) + "\n", capture_output=True, text=True, check=True).stdout, end="")
        sys.exit(1 if differ or len(answers[0]) != total else 0)
