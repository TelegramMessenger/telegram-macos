public enum VideoAvatarGeneratorState: Equatable {
    case start(thumb: String)
    case progress(Float)
    case complete(thumb: String, video: String, keyFrame: Double?)
    case error

    func thumbnailPath(includeCompleted: Bool) -> String? {
        switch self {
        case let .start(thumb): return thumb
        case let .complete(thumb, _, _): return includeCompleted ? thumb : nil
        case .progress, .error: return nil
        }
    }
}
