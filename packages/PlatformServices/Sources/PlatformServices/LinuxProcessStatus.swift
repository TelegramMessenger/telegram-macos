import Foundation

public struct LinuxProcessStatus {
    public let name: String
    public let startTime: UInt64

    public init?(_ processIdentifier: Int32, readFile: (String) -> Data? = { try? Data(contentsOf: URL(fileURLWithPath: $0)) }) {
        guard let data = readFile("/proc/\(processIdentifier)/stat") else { return nil }
        let stat = String(decoding: data, as: UTF8.self)
        let prefix = "\(processIdentifier) ("
        guard stat.hasPrefix(prefix), let end = stat.lastIndex(of: ")") else { return nil }
        let fields = stat[stat.index(after: end)...].split(whereSeparator: \.isWhitespace)
        guard fields.count >= 20, fields[0].count == 1, "RSDTtWPI".contains(fields[0]), let start = UInt64(fields[19]) else { return nil }
        (name, startTime) = (String(stat[..<end].dropFirst(prefix.count)), start)
    }
}
