import AppKit
import DocumentXPC
import DocumentServer
import Foundation

struct BenchmarkFailure: Error {
    let message: String
    init(_ message: String) { self.message = message }
}

struct Sample: Encodable {
    let pair: Int
    let baselineFirst: Bool
    let baselineNs: UInt64
    let currentNs: UInt64
}

struct Statistics: Encodable {
    let baselineNs: Double
    let currentNs: Double
    var ratio: Double { currentNs / baselineNs }

    enum CodingKeys: String, CodingKey { case baselineNs, currentNs, ratio }

    func encode(to encoder: Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(baselineNs, forKey: .baselineNs)
        try values.encode(currentNs, forKey: .currentNs)
        try values.encode(ratio, forKey: .ratio)
    }
}

struct Measurement: Encodable {
    let name: String
    let baseline: String
    let current: String
    let cold: Statistics
    let median: Statistics
    let p95: Statistics
    let samples: [Sample]
    let parity: Bool
}

struct Report: Encodable {
    let generated: Date
    let operatingSystem: String
    let mode: String
    let limitation: String
    let attachmentBytes: Int
    let rtfdBytes: Int
    let oldWireBytes: Int
    let currentWireBytes: Int
    let warmSampleCount: Int
    let measurements: [Measurement]
}

func measured<T>(_ operation: () throws -> T) rethrows -> (T, UInt64) {
    let start = DispatchTime.now().uptimeNanoseconds
    let value = try operation()
    return (value, DispatchTime.now().uptimeNanoseconds - start)
}

func median(_ values: [UInt64]) -> Double {
    let sorted = values.sorted()
    return (Double(sorted[(sorted.count - 1) / 2]) + Double(sorted[sorted.count / 2])) / 2
}

func p95(_ values: [UInt64]) -> Double {
    let sorted = values.sorted()
    return Double(sorted[Int(ceil(Double(sorted.count) * 0.95)) - 1])
}

func benchmark<T>(name: String, baselineName: String, currentName: String, baseline: () throws -> T, current: () throws -> T, equivalent: (T, T) -> Bool) throws -> Measurement {
    var samples: [Sample] = []
    for pair in 0 ... 30 {
        try autoreleasepool {
            let first: (T, UInt64)
            let second: (T, UInt64)
            if pair.isMultiple(of: 2) {
                first = try measured(baseline)
                second = try measured(current)
            } else {
                second = try measured(current)
                first = try measured(baseline)
            }
            guard equivalent(first.0, second.0) else { throw BenchmarkFailure("\(name) output parity pair \(pair)") }
            samples.append(Sample(pair: pair, baselineFirst: pair.isMultiple(of: 2), baselineNs: first.1, currentNs: second.1))
        }
    }
    let warm = samples.dropFirst()
    let baselineValues = warm.map(\.baselineNs)
    let currentValues = warm.map(\.currentNs)
    return Measurement(name: name, baseline: baselineName, current: currentName, cold: Statistics(baselineNs: Double(samples[0].baselineNs), currentNs: Double(samples[0].currentNs)), median: Statistics(baselineNs: median(baselineValues), currentNs: median(currentValues)), p95: Statistics(baselineNs: p95(baselineValues), currentNs: p95(currentValues)), samples: samples, parity: true)
}

func attachmentBytes(_ value: NSAttributedString) -> Data? {
    (value.attribute(.attachment, at: 8, effectiveRange: nil) as? NSTextAttachment)?.fileWrapper?.regularFileContents
}

func attachmentName(_ value: NSAttributedString) -> String? {
    (value.attribute(.attachment, at: 8, effectiveRange: nil) as? NSTextAttachment)?.fileWrapper?.filename
}

func wireRoundTrip(_ value: DocumentAttributedText) throws -> DocumentAttributedText {
    guard let encoded = DocumentWire.encode(value), let decoded = DocumentWire.decode(DocumentAttributedText.self, data: encoded) else { throw BenchmarkFailure("current wire round trip") }
    return decoded
}

func oldWireRoundTrip(_ value: DocumentAttributedText) throws -> DocumentAttributedText {
    let encoded = try JSONEncoder().encode(value)
    guard encoded.count <= DocumentLimits.maximumReplyBytes else { throw BenchmarkFailure("old wire bound") }
    return try JSONDecoder().decode(DocumentAttributedText.self, from: encoded)
}

func run(_ output: URL) throws {
    let pdf = NSMutableData()
    var box = CGRect(x: 0, y: 0, width: 100, height: 100)
    guard let consumer = CGDataConsumer(data: pdf), let context = CGContext(consumer: consumer, mediaBox: &box, nil) else { throw BenchmarkFailure("PDF fixture") }
    context.beginPDFPage(nil)
    context.endPDFPage()
    context.closePDF()
    var bytes = pdf as Data
    bytes.append(Data(repeating: 32, count: 10 * 1024 * 1024 - bytes.count))
    let attachment = NSTextAttachment()
    attachment.fileWrapper = FileWrapper(regularFileWithContents: bytes)
    attachment.fileWrapper?.preferredFilename = "scan.pdf"
    let rich = NSMutableAttributedString(string: "caption ")
    rich.append(NSAttributedString(attachment: attachment))
    let rtfd = try rich.data(from: NSRange(location: 0, length: rich.length), documentAttributes: [.documentType: NSAttributedString.DocumentType.rtfd])
    let plain = DocumentAttributedText(text: rich.string, runs: [DocumentTextRun(location: 8, length: 1, attachment: DocumentTextAttachment(data: bytes, filename: "scan.pdf"))])
    let wireParity: (DocumentAttributedText, DocumentAttributedText) -> Bool = { lhs, rhs in
        guard lhs.text == rhs.text, lhs.runs.count == rhs.runs.count else { return false }
        guard let left = lhs.runs.first?.attachment, let right = rhs.runs.first?.attachment else { return false }
        return left.filename == right.filename && left.data == bytes && right.data == bytes
    }
    let wire = try benchmark(name: "ten-mib-attachment-wire", baselineName: "unchanged JSONEncoder + JSONDecoder with base64 Data", currentName: "DocumentWire.encode + DocumentWire.decode with binary attachment payloads", baseline: { try oldWireRoundTrip(plain) }, current: { try wireRoundTrip(plain) }, equivalent: wireParity)
    let pipeline = try benchmark(name: "ten-mib-rtfd-import-local", baselineName: "unchanged NSAttributedString(data:options:documentAttributes:) RTFD import", currentName: "DocumentParser.importText + DocumentWire encode/decode + makeAttributedString", baseline: {
        try NSAttributedString(data: rtfd, options: [.documentType: NSAttributedString.DocumentType.rtfd], documentAttributes: nil)
    }, current: {
        guard let parsed = DocumentParser.importText(data: rtfd, format: .rtfd), let rebuilt = try wireRoundTrip(parsed).makeAttributedString() else { throw BenchmarkFailure("current RTFD pipeline") }
        return rebuilt
    }, equivalent: { lhs, rhs in
        lhs.string == rhs.string && attachmentName(lhs) == attachmentName(rhs) && attachmentBytes(lhs) == bytes && attachmentBytes(rhs) == bytes
    })
    let report = Report(generated: Date(), operatingSystem: ProcessInfo.processInfo.operatingSystemVersionString, mode: "unsigned same-process release -O; 1 cold pair then 30 alternating warm pairs; parity comparisons excluded from timings", limitation: "Measures local serialization and reconstruction only. Excludes XPC, sandbox, signing, service startup, IPC scheduling, and client hashing; cannot establish the signed 1.10x acceptance gate.", attachmentBytes: bytes.count, rtfdBytes: rtfd.count, oldWireBytes: try JSONEncoder().encode(plain).count, currentWireBytes: DocumentWire.encode(plain)!.count, warmSampleCount: 30, measurements: [wire, pipeline])
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    encoder.dateEncodingStrategy = .iso8601
    try encoder.encode(report).write(to: output.appendingPathComponent("metrics.json"), options: .atomic)
    for value in report.measurements {
        print("\(value.name): median \(value.median.baselineNs / 1_000_000) ms -> \(value.median.currentNs / 1_000_000) ms (\(value.median.ratio)x); p95 \(value.p95.baselineNs / 1_000_000) ms -> \(value.p95.currentNs / 1_000_000) ms (\(value.p95.ratio)x)")
    }
}

guard CommandLine.arguments.count == 2 else {
    fputs("usage: DocsWireBenchmark OUTPUT_DIRECTORY\n", stderr)
    exit(2)
}
do {
    let output = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
    try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
    try run(output)
} catch {
    fputs("\(error)\n", stderr)
    exit(1)
}
