import Foundation
import SwiftSignalKit
import TelegramCore

public struct MediaPart {
    public let startTime, endTime: Double
    public let file: EngineTempBoxFile
    public let codecName: String?
    public let offsetTime: Double

    public init(startTime: Double, endTime: Double, file: EngineTempBoxFile, codecName: String?, offsetTime: Double) {
        (self.startTime, self.endTime, self.file, self.codecName, self.offsetTime) = (startTime, endTime, file, codecName, offsetTime)
    }
}

public protocol MediaPartsPlayer: AnyObject {
    typealias PartInfo = (audioDuration: Double?, videoCodecName: String?)

    static func info(path: String) -> PartInfo?

    var status: Signal<MediaPlayerStatus, NoError> { get }
    var onVideoFrameDimensions: ((CGSize) -> Void)? { get set }

    init(view: MediaPlayerView)
    func setParts(_ parts: [MediaPart])
    func seek(timestamp: Double, play: Bool)
    func pause()
}
