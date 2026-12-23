import Foundation

struct EditedAvatarVideoRange {
    static let timescale: Int32 = 1000
    let startTicks: Int64
    let endTicks: Int64
    let thumbnailTicks: Int64
    let keyFrame: Double?

    var start: Double { Double(startTicks) / Double(Self.timescale) }
    var end: Double { Double(endTicks) / Double(Self.timescale) }
    var thumbnailTime: Double { Double(thumbnailTicks) / Double(Self.timescale) }

    init?(duration: Double, leftTrim: Double, rightTrim: Double, keyFrame: Double?) {
        guard duration.isFinite, duration > 0, duration < Double(Int64.max) / Double(Self.timescale), leftTrim.isFinite, rightTrim.isFinite, leftTrim >= 0, rightTrim <= 1, leftTrim < rightTrim, keyFrame?.isFinite != false else { return nil }
        guard let startTicks = Self.ticks(leftTrim * duration),
              let endTicks = Self.ticks(rightTrim * duration), endTicks > startTicks else { return nil }
        self.startTicks = startTicks
        self.endTicks = endTicks
        let start = Double(startTicks) / Double(Self.timescale)
        let end = Double(endTicks) / Double(Self.timescale)
        let thumbnail = min(max(start, (keyFrame ?? leftTrim) * duration), max(start, end - 0.05))
        guard let thumbnailTicks = Self.ticks(thumbnail) else { return nil }
        self.thumbnailTicks = thumbnailTicks
        self.keyFrame = keyFrame.map { _ in max(0, Double(thumbnailTicks) / Double(Self.timescale) - start) }
    }

    private static func ticks(_ seconds: Double) -> Int64? {
        Int64(exactly: (seconds * Double(timescale)).rounded(.towardZero))
    }
}
