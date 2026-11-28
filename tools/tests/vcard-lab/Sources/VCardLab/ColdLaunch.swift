import Foundation

let coldLaunchHelpers = 20

func coldLaunchServiceName(_ index: Int) -> String {
    "org.telegram.vcard-lab.DocumentFastServiceCold\(index)"
}

struct ColdLaunchSample {
    let total: UInt64
    let opening: UInt64?
    let handshake: UInt64?
    let value: [String]?
    let helperStarted: Bool
}

func percentile95(_ values: [UInt64]) -> UInt64 {
    let sorted = values.sorted()
    guard !sorted.isEmpty else { return 0 }
    return sorted[Int((Double(sorted.count) * 0.95).rounded(.up)) - 1]
}
