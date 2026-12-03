import AppKit
import ImageIO

struct PixelDimensions: Equatable {
    let width: Int32
    let height: Int32
}

private enum MarkdownResolvedImageSource {
    case remote(String)
    case data(Data, PixelDimensions)
    case unsupported
}

__LIMITS__
__CURRENT_MARKDOWN__
__BASELINE_MARKDOWN__
__CURRENT_MAP__
__BASELINE_MAP__

struct Sample: Codable {
    let baseline: UInt64
    let current: UInt64
}

struct Statistics: Codable {
    let baseline: Double
    let current: Double
    let ratio: Double
    init(_ baseline: Double, _ current: Double) {
        self.baseline = baseline
        self.current = current
        self.ratio = current / baseline
    }
}

struct Measurement: Codable {
    let name: String
    let median: Statistics
    let p95: Statistics
    let parity: Bool
    let samples: [Sample]
}

func median(_ values: [UInt64]) -> Double {
    let sorted = values.sorted()
    return (Double(sorted[(sorted.count - 1) / 2]) + Double(sorted[sorted.count / 2])) / 2
}

func p95(_ values: [UInt64]) -> Double {
    let sorted = values.sorted()
    return Double(sorted[Int(ceil(Double(sorted.count) * 0.95)) - 1])
}

func measured<T>(_ operation: () -> T) -> (T, UInt64) {
    let start = DispatchTime.now().uptimeNanoseconds
    let value = operation()
    return (value, DispatchTime.now().uptimeNanoseconds - start)
}

func benchmark<T: Equatable>(_ name: String, baseline: () -> T, current: () -> T) -> Measurement {
    var samples: [Sample] = []
    for pair in 0 ... 60 {
        autoreleasepool {
            let first: (T, UInt64)
            let second: (T, UInt64)
            if pair.isMultiple(of: 2) {
                first = measured(baseline)
                second = measured(current)
            } else {
                second = measured(current)
                first = measured(baseline)
            }
            precondition(first.0 == second.0, "\(name) parity failed")
            if pair > 0 { samples.append(Sample(baseline: first.1, current: second.1)) }
        }
    }
    return Measurement(name: name, median: Statistics(median(samples.map(\.baseline)), median(samples.map(\.current))), p95: Statistics(p95(samples.map(\.baseline)), p95(samples.map(\.current))), parity: true, samples: samples)
}

private func dimensions(_ value: MarkdownResolvedImageSource) -> PixelDimensions? {
    if case let .data(_, dimensions) = value { return dimensions }
    return nil
}

func bitmap(_ type: NSBitmapImageRep.FileType, width: Int, height: Int) -> String {
    let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    let data = NSBitmapImageRep(cgImage: context.makeImage()!).representation(using: type, properties: [:])!
    return "data:image/png;base64,\(data.base64EncodedString())"
}

@inline(never)
func projections(_ coordinates: [(Double, Int)], _ operation: (Double, Int) -> Double) -> Double {
    var checksum = 0.0
    for _ in 0 ..< 1000 {
        for (latitude, zoom) in coordinates {
            checksum += operation(latitude, zoom)
        }
    }
    return checksum
}

let inputs = [
    ("markdown-small-png", bitmap(.png, width: 40, height: 20)),
    ("markdown-megapixel-jpeg", bitmap(.jpeg, width: 1024, height: 1024)),
    ("markdown-tiff", bitmap(.tiff, width: 512, height: 256))
]
var measurements: [Measurement] = []
for (name, value) in inputs {
    measurements.append(benchmark(name, baseline: { dimensions(baselineMarkdownResolveImageSource(value, limits: MarkdownSafetyLimits())) }, current: { dimensions(markdownResolveImageSource(value, limits: MarkdownSafetyLimits())) }))
}
let coordinates = (0 ..< 512).map { (Double($0) * 0.3 - 76.8, $0 % 22) }
measurements.append(benchmark("map-projection-512000", baseline: { projections(coordinates) { baselineadjustGMapLatitude($0, offset: -10, zoom: $1) } }, current: { projections(coordinates) { adjustGMapLatitude($0, offset: -10, zoom: $1) } }))
let encoder = JSONEncoder()
encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
try encoder.encode(measurements).write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
for value in measurements {
    print("\(value.name) median \(Int(value.median.baseline)) -> \(Int(value.median.current)) ns (\(value.median.ratio)x), p95 \(value.p95.ratio)x, parity \(value.parity)")
}
exit(measurements.allSatisfy { $0.median.ratio <= 1.10 && $0.p95.ratio <= 1.10 } ? 0 : 1)
