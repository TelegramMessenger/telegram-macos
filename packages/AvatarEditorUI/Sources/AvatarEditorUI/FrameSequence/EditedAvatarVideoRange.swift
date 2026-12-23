import Foundation

struct EditedAvatarVideoRange {
    let start: Double
    let end: Double
    let thumbnailTime: Double
    let keyFrame: Double?

    init?(duration: Double, leftTrim: Double, rightTrim: Double, keyFrame: Double?) {
        guard duration.isFinite, duration > 0, duration < Double(Int64.max) / 1000, leftTrim.isFinite, rightTrim.isFinite, leftTrim >= 0, rightTrim <= 1, leftTrim < rightTrim, keyFrame?.isFinite != false else { return nil }
        let start = (leftTrim * duration * 1000).rounded() / 1000
        let end = (rightTrim * duration * 1000).rounded() / 1000
        guard end > start else { return nil }
        self.start = start
        self.end = end
        let thumbnail = min(max(start, (keyFrame ?? leftTrim) * duration), max(start, end - 0.05))
        guard thumbnail.isFinite else { return nil }
        let thumbnailTime = (thumbnail * 1000).rounded() / 1000
        self.thumbnailTime = thumbnailTime
        self.keyFrame = keyFrame.map { _ in max(0, thumbnailTime - start) }
    }
}
