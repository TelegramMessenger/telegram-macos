import Foundation

public struct PlatformAudioFile: Equatable {
    public var duration: Double
    public var title: String
    public var performer: String

    public init(duration: Double = 0, title: String = "", performer: String = "") {
        (self.duration, self.title, self.performer) = (duration, title, performer)
    }
}

public struct PlatformVideoFile {
    public var duration: Double
    public var size: CGSize
    public var hasAudio: Bool

    public init(duration: Double, size: CGSize, hasAudio: Bool) {
        (self.duration, self.size, self.hasAudio) = (duration, size, hasAudio)
    }
}

public protocol PlatformMediaFiles {
    func audio(path: String) -> PlatformAudioFile
    func artwork(path: String) -> Data?
    func video(path: String) -> PlatformVideoFile?
    func firstFrame(path: String, maximumSize: CGSize) -> PlatformImage?
}

struct UnavailableMediaFiles: PlatformMediaFiles {
    func audio(path: String) -> PlatformAudioFile { PlatformAudioFile() }
    func artwork(path: String) -> Data? { nil }
    func video(path: String) -> PlatformVideoFile? { nil }
    func firstFrame(path: String, maximumSize: CGSize) -> PlatformImage? { nil }
}
