import AppKit
import DocumentXPC
import DocumentServer

struct BenchmarkFailure: Error, CustomStringConvertible {
    let message: String
    init(_ message: String) { self.message = message }
    var description: String { message }
}

func required<T>(_ value: T?, _ name: String) throws -> T {
    guard let value else { throw BenchmarkFailure(name) }
    return value
}

func median(_ values: [Double]) -> Double {
    let sorted = values.sorted()
    return (sorted[14] + sorted[15]) / 2
}

func timed(_ action: () throws -> NSAttributedString) throws -> Double {
    let start = DispatchTime.now().uptimeNanoseconds
    for _ in 0 ..< 500 { _ = try autoreleasepool { try action() } }
    return Double(DispatchTime.now().uptimeNanoseconds - start) / 500
}

func signature(_ value: NSAttributedString) -> String {
    var parts = [value.string]
    for index in 0 ..< value.length {
        let attributes = value.attributes(at: index, effectiveRange: nil)
        let traits = (attributes[.font] as? NSFont)?.fontDescriptor.symbolicTraits ?? []
        let link = (attributes[.link] as? URL)?.absoluteString ?? (attributes[.link] as? String) ?? ""
        parts.append("\(traits.contains(.bold)):\(traits.contains(.italic)):\(traits.contains(.monoSpace)):\(link)")
    }
    return parts.joined(separator: "\n")
}

func pair(_ name: String, baseline: () throws -> NSAttributedString, current: () throws -> NSAttributedString, exact: Bool = true) throws -> [String: Any] {
    var baselineSamples: [Double] = []
    var currentSamples: [Double] = []
    for _ in 0 ..< 3 { _ = try baseline(); _ = try current() }
    for index in 0 ..< 30 {
        let left = try baseline()
        let right = try current()
        guard exact ? left.isEqual(to: right) : signature(left) == signature(right) else { throw BenchmarkFailure(name + " parity") }
        if index.isMultiple(of: 2) {
            baselineSamples.append(try timed(baseline))
            currentSamples.append(try timed(current))
        } else {
            currentSamples.append(try timed(current))
            baselineSamples.append(try timed(baseline))
        }
    }
    return ["case": name, "baseline_ns": baselineSamples, "current_ns": currentSamples, "baseline_median_ns": median(baselineSamples), "current_median_ns": median(currentSamples), "ratio": median(currentSamples) / median(baselineSamples), "parity_pairs": 30]
}

func run() throws -> Bool {
    _ = NSApplication.shared
    let rich = NSMutableAttributedString(string: "A bold message with emoji 🦆 and Telegram\n", attributes: [.font: NSFont.systemFont(ofSize: 13)])
    rich.addAttribute(.font, value: NSFont.boldSystemFont(ofSize: 13), range: NSRange(location: 2, length: 4))
    rich.addAttribute(.link, value: "https://telegram.org/", range: (rich.string as NSString).range(of: "Telegram"))
    let rtf = try rich.data(from: NSRange(location: 0, length: rich.length), documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf])
    let parsed = try required(DocumentParser.importText(data: rtf, format: .rtf), "safe parse")
    let wire = try required(DocumentWire.encode(parsed), "wire")
    let value = try required(DocumentWire.decode(DocumentAttributedText.self, data: wire), "safe reply")
    let stage = try pair("rtf-rebuild", baseline: { try required(value.previousAttributedString(), "previous rebuild") }, current: { try required(value.makeAttributedString(), "current rebuild") })
    let unchanged = try pair("unchanged-native-rtf-versus-local-isolation", baseline: { try required(originalRichText(rtf), "unchanged RTF") }, current: {
        let parsed = try required(DocumentParser.importText(data: rtf, format: .rtf), "safe parse")
        let wire = try required(DocumentWire.encode(parsed), "wire")
        let decoded = try required(DocumentWire.decode(DocumentAttributedText.self, data: wire), "decode")
        return try required(decoded.makeAttributedString(), "rebuild")
    }, exact: false)
    let ratio = stage["ratio"] as! Double
    let passed = ratio <= 0.9
    let report: [String: Any] = ["mode": "unsigned same-process release -O; 30 alternating paired samples, 500 operations per sample after three warmups", "limitation": "CPU reconstruction optimization only. Full local isolation is also compared to the unchanged native importer in this run. No XPC, launch, admission, sandbox or IOSurface costs; not signed acceptance.", "reconstruction_ratio_limit": 0.9, "passed": passed, "measurements": [stage, unchanged]]
    let data = try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys])
    try data.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
    print("Reconstruction ratio \(ratio), limit 0.90: \(passed ? "PASS" : "FAIL")")
    print("Unchanged native/local safe ratio \(unchanged["ratio"]!)")
    return passed
}

do { exit(try run() ? 0 : 1) } catch { print(error); exit(1) }
