import TelegramRust

struct EditedAvatarVideoRange {
    static let timescale: Int32 = 1000
    let startTicks: Int64
    let endTicks: Int64
    let thumbnailTicks: Int64
    let keyFrame: Double?

    var start: Double { Double(startTicks) / Double(Self.timescale) }
    var end: Double { Double(endTicks) / Double(Self.timescale) }
    var thumbnailTime: Double { Double(thumbnailTicks) / Double(Self.timescale) }

    init?(duration: Double, leftTrim: Double = 0, rightTrim: Double = 1, keyFrame: Double? = nil) {
        var trim = TelegramAvatarTrim(duration: duration, start: leftTrim, end: rightTrim, cover: keyFrame ?? 0)
        var range = TelegramAvatarRange()
        let status = telegram_avatar_video_range(keyFrame == nil ? 0 : 1, &trim, MemoryLayout<TelegramAvatarTrim>.size, &range, MemoryLayout<TelegramAvatarRange>.size)
        guard status == TELEGRAM_RUST_DONE else { return nil }
        startTicks = range.start
        endTicks = range.end
        thumbnailTicks = range.thumbnail
        self.keyFrame = keyFrame.map { _ in range.key_frame }
    }
}
