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

    init?(duration: Double, leftTrim: Double, rightTrim: Double, keyFrame: Double?) {
        let trim = TelegramAvatarTrim(duration: duration, start: leftTrim, end: rightTrim, cover: keyFrame ?? 0)
        guard let range = askAvatarVideo(telegram_avatar_video_range, trim, TelegramAvatarRange(), id: keyFrame == nil ? 0 : 1) else { return nil }
        (startTicks, endTicks, thumbnailTicks) = (range.start, range.end, range.thumbnail)
        self.keyFrame = keyFrame.map { _ in range.key_frame }
    }
}
