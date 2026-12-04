import Foundation

func canStartAvatarVideo(duration: Double) -> Bool {
    guard duration.isFinite, duration > 0 else { return false }
    return EditedAvatarVideoRange(duration: min(duration, 10), leftTrim: 0, rightTrim: 1, keyFrame: nil) != nil
}
