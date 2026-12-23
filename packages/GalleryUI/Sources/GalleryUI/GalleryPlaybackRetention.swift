
enum GalleryPlaybackReleaseDecision: Equatable {
    case release
    case releaseWhenHidden
    case keep
}

func galleryPlaybackReleaseDecision(isLoaded: Bool, isReleased: Bool, isAppeared: Bool, isPictureInPicture: Bool, isFullscreen: Bool) -> GalleryPlaybackReleaseDecision {
    guard isLoaded, !isReleased, !isPictureInPicture, !isFullscreen else {
        return .keep
    }
    return isAppeared ? .releaseWhenHidden : .release
}

func galleryPlaybackResumeTimestamp(timestamp: Double, duration: Double) -> Double {
    guard timestamp.isFinite, duration.isFinite, timestamp > 0 else {
        return 0
    }
    if duration > 0, timestamp >= duration - galleryPlaybackEndTolerance {
        return 0
    }
    return timestamp
}

let galleryPlaybackEndTolerance: Double = 0.5

enum GalleryPlaybackStoredPosition: Equatable {
    case keep
    case clear
    case save(Double)
}

func galleryPlaybackStoredPosition(timestamp: Double, duration: Double, isPlaying: Bool) -> GalleryPlaybackStoredPosition {
    guard duration >= 10 else {
        return .keep
    }
    if timestamp >= duration - 5 {
        return .clear
    }
    return isPlaying ? .save(timestamp) : .keep
}

final class GalleryPlaybackRetention {
    private(set) var resumeTimestamp: Double?
    private(set) var isAppeared: Bool = false
    private var releaseWhenHidden: Bool = false

    var isReleased: Bool {
        return resumeTimestamp != nil
    }

    func requestRelease(isLoaded: Bool, isPictureInPicture: Bool, isFullscreen: Bool, position: () -> (timestamp: Double, duration: Double), release: () -> Void) {
        switch galleryPlaybackReleaseDecision(isLoaded: isLoaded, isReleased: isReleased, isAppeared: isAppeared, isPictureInPicture: isPictureInPicture, isFullscreen: isFullscreen) {
        case .release:
            let current = position()
            resumeTimestamp = galleryPlaybackResumeTimestamp(timestamp: current.timestamp, duration: current.duration)
            releaseWhenHidden = false
            release()
        case .releaseWhenHidden:
            releaseWhenHidden = true
        case .keep:
            break
        }
    }

    func appeared() {
        isAppeared = true
        releaseWhenHidden = false
    }

    func disappeared() -> Bool {
        isAppeared = false
        let pending = releaseWhenHidden
        releaseWhenHidden = false
        return pending
    }

    func cancelPendingRelease() {
        releaseWhenHidden = false
    }

    func restore() -> Double? {
        guard let resumeTimestamp else {
            return nil
        }
        self.resumeTimestamp = nil
        return resumeTimestamp
    }
}
