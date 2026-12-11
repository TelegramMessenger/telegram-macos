import Foundation
import SwiftSignalKit
import Postbox
import TelegramCore

public enum VideoPrefixPreload {
    public static let maximumBytes: Int64 = 2 * 1024 * 1024 + 128 * 1024
    public static let minimumBytes: Int64 = 256 * 1024
    public static let headerBytes: Int64 = 128 * 1024

    public static func length(size: Int64?, mediaDuration: Double?, preloadDuration: Double) -> Int64 {
        guard let size, size > 0 else {
            return maximumBytes
        }
        var length = min(size, maximumBytes)
        if let mediaDuration, mediaDuration > 0, preloadDuration > 0, preloadDuration < mediaDuration {
            let share = Double(size) * (preloadDuration / mediaDuration) * 1.5
            if share.isFinite {
                length = min(length, max(minimumBytes, Int64(share) + headerBytes))
            }
        }
        return min(size, length)
    }

    static func mediaDuration(_ reference: MediaResourceReference) -> Double? {
        guard case let .media(media, _) = reference, let file = media.media as? TelegramMediaFile, let duration = file.duration, duration > 0 else {
            return nil
        }
        return Double(duration)
    }
}

public func preloadVideoPrefix(postbox: Postbox, userLocation: MediaResourceUserLocation, userContentType: MediaResourceUserContentType, resourceReference: MediaResourceReference, duration: Double) -> Signal<Never, NoError> {
    let length = VideoPrefixPreload.length(size: resourceReference.resource.size, mediaDuration: VideoPrefixPreload.mediaDuration(resourceReference), preloadDuration: duration)
    guard length > 0 else {
        return .complete()
    }
    return fetchedMediaResource(mediaBox: postbox.mediaBox, userLocation: userLocation, userContentType: userContentType, reference: resourceReference, range: (0 ..< length, .elevated), statsCategory: .video)
        |> ignoreValues
        |> `catch` { _ -> Signal<Never, NoError> in
            return .complete()
        }
}
