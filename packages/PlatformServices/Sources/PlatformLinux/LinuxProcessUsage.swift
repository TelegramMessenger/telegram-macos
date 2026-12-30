import Foundation
import PlatformServices
#if canImport(Glibc)
import Glibc
#endif

public final class LinuxProcessUsage: PlatformProcessUsage {
    private static let defaultTicksPerSecond: Double = {
        #if os(Linux)
        let value = sysconf(Int32(_SC_CLK_TCK))
        return value > 0 ? Double(value) : 100.0
        #else
        return 100.0
        #endif
    }()

    private let readFile: (String) -> Data?
    private let ticksPerSecond: Double

    public init(readFile: @escaping (String) -> Data? = { try? Data(contentsOf: URL(fileURLWithPath: $0)) }, ticksPerSecond: Double? = nil) {
        self.readFile = readFile
        let value = ticksPerSecond ?? Self.defaultTicksPerSecond
        self.ticksPerSecond = value.isFinite && value > 0 ? value : Self.defaultTicksPerSecond
    }

    public var cpuSeconds: Double? {
        guard let text = text("/proc/self/stat"), let name = text.lastIndex(of: ")") else { return nil }
        let fields = text[text.index(after: name)...].split(whereSeparator: \.isWhitespace)
        guard fields.count > 12, let user = UInt64(fields[11]), let system = UInt64(fields[12]) else { return nil }
        return (Double(user) + Double(system)) / ticksPerSecond
    }

    public var memoryBytes: Int? {
        guard let text = text("/proc/self/status") else { return nil }
        var kilobytes: [Substring: Int] = [:]
        for line in text.split(separator: "\n") {
            let words = line.split(whereSeparator: \.isWhitespace)
            guard words.count == 3, words[2] == "kB", let value = Int(words[1]), value >= 0 else { continue }
            kilobytes[words[0]] = value
        }
        guard let resident = kilobytes["RssAnon:"] ?? kilobytes["VmRSS:"] else { return nil }
        let (total, overflow) = resident.addingReportingOverflow(kilobytes["VmSwap:"] ?? 0)
        let bytes = total.multipliedReportingOverflow(by: 1024)
        return overflow || bytes.overflow ? nil : bytes.partialValue
    }

    private func text(_ path: String) -> String? {
        readFile(path).map { String(decoding: $0, as: UTF8.self) }
    }
}
