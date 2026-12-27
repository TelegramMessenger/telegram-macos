import Foundation

@inline(never) func keep<T>(_ value: T) { _fixLifetime(value) }

func line(_ count: Int) -> [(x: Double, y: Double)] {
    (0 ..< count).map { i in
        let t = Double(i)
        return (x: 20.0 + 4.0 * t, y: 300.0 + 16.0 * sin(t * 0.7))
    }
}

func time(_ name: String, _ run: () -> Void) {
    var times: [Double] = []
    for _ in 0 ..< 15 {
        let start = DispatchTime.now().uptimeNanoseconds
        for _ in 0 ..< 200 { run() }
        times.append(Double(DispatchTime.now().uptimeNanoseconds - start) / 200.0 / 1000.0)
    }
    times.sort()
    print("\(name)\t\(String(format: "%.3f", times[7]))")
}

let arguments = CommandLine.arguments
if arguments[1] == "bench" {
    let angle = Double(arguments.count) * 15.0
    for count in [8, 100, 4096] {
        let points = line(count)
        time("dense \(count)") { keep(CanvasVectorGeometry.densePoints(points)) }
        time("transform \(count)") {
            let t = CanvasTransform(width: 4032, height: 3024, angle: angle, flipped: true)
            for p in points { keep(t.apply(x: p.x, y: p.y)) }
        }
    }
    time("mid") { keep(CanvasVectorGeometry.midPoint(start: (10, angle - 10), end: (400, 90), mid: (0.5, 0.25))) }
} else {
    var out = ""
    for line in try String(contentsOfFile: arguments[1], encoding: .utf8).split(separator: "\n") {
        var words = line.split(separator: " ")
        let op = words.removeFirst()
        let n = words.map { Double(bitPattern: UInt64($0, radix: 16)!) }
        func point(_ i: Int) -> (x: Double, y: Double) { (n[i], n[i + 1]) }
        let result: [Double]
        switch op {
        case "transform":
            let t = CanvasTransform(width: n[0], height: n[1], angle: n[2], flipped: n[3] != 0)
            let p = t.apply(x: n[4], y: n[5])
            result = [t.width, t.height, t.radians, p.x, p.y]
        case "mid":
            let p = CanvasVectorGeometry.midPoint(start: point(0), end: point(2), mid: point(4))
            result = [p.x, p.y]
        case "normalized":
            let p = CanvasVectorGeometry.normalizedMid(start: point(0), end: point(2), midPoint: point(4))
            result = [p.x, p.y]
        default:
            let points = stride(from: 0, to: n.count, by: 2).map { point($0) }
            result = CanvasVectorGeometry.densePoints(points).flatMap { [$0.x, $0.y] }
        }
        out += result.map { $0.isNaN ? "nan" : String($0.bitPattern, radix: 16) }.joined(separator: " ") + "\n"
    }
    print(out, terminator: "")
}
