import Foundation

struct EditedAvatarVideoRange {
    static let timescale: Int32 = 1000
    private static let coverEndPaddingTicks: Int64 = 50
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
        let requestedFrame = min(rightTrim, max(leftTrim, keyFrame ?? leftTrim))
        guard let requestedTicks = Self.ticks(requestedFrame * duration) else { return nil }
        let lastCoverTick = max(startTicks, endTicks - Self.coverEndPaddingTicks)
        let thumbnailTicks = min(max(startTicks, requestedTicks), lastCoverTick)
        self.thumbnailTicks = thumbnailTicks
        self.keyFrame = keyFrame.map { _ in Double(thumbnailTicks - startTicks) / Double(Self.timescale) }
    }

    private static func ticks(_ seconds: Double) -> Int64? {
        Int64(exactly: (seconds * Double(timescale)).rounded(.towardZero))
    }
}
