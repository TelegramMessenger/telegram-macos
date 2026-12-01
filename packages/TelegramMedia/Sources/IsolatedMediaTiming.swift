import Foundation
import MediaDecodeXPC

public struct IsolatedMediaTiming {
    public let audio: (start: Double, duration: Double)?
    public let video: (start: Double, duration: Double)?
    public let videoCodecName: String?
}

public func isolatedMediaTiming(path: String, fragment: Bool = false, completion: @escaping (IsolatedMediaTiming?) -> Void) {
    MediaDecodeClient.shared.timing(path: path, fragment: fragment) { result in
        if case let .success(value) = result {
            completion(IsolatedMediaTiming(audio: value.audio.map { ($0.start, $0.duration) }, video: value.video.map { ($0.start, $0.duration) }, videoCodecName: value.videoCodecName))
        } else {
            completion(nil)
        }
    }
}
