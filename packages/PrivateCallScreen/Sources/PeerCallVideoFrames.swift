import Foundation
import CallVideoLayer
import LoomCore
import LoomUI

final class PeerCallVideoFrames {
    struct Video {
        let view: CallVideo
        let isIncoming: Bool
    }

    struct Frame: Encodable {
        struct Resolution: Encodable {
            let width, height: CGFloat
        }
        let id: String
        let incoming, fromLibrary: Bool
        let resolution: Resolution
    }

    private var ids: [ObjectIdentifier: String] = [:]
    private var videos: [String: CallVideo] = [:]
    private var nextId = 0

    private func video(_ element: Element) -> CallVideo? {
        let prefix = "peerCall:video:"
        guard element.style.image.hasPrefix(prefix) else { return nil }
        return videos[String(element.style.image.dropFirst(prefix.count))]
    }

    func control(for element: Element) -> LoomNativeControl? {
        guard let video = video(element) as? NativeCallVideo else { return nil }
        let slot = LoomViewSlot(video.video.view, owner: video)
        slot.hitPolicy = .none
        return LoomNativeContainer.wrapping(slot)
    }

    func layer(for element: Element) -> LoomHostedLayer? { video(element) as? LoomHostedLayer }

    func bind(_ streams: [Video]) -> [Frame] {
        var next: [String: CallVideo] = [:]
        var frames: [Frame] = []
        for stream in streams {
            guard let resolution = stream.view.videoMetrics?.displayResolution else { continue }
            let key = ObjectIdentifier(stream.view)
            if ids[key] == nil {
                nextId += 1
                ids[key] = "v\(nextId)"
            }
            guard let id = ids[key] else { continue }
            next[id] = stream.view
            frames.append(Frame(id: id, incoming: stream.isIncoming, fromLibrary: stream.view is NativeCallVideo,
                                resolution: .init(width: resolution.width, height: resolution.height)))
        }
        ids = ids.filter { next[$0.value] != nil }
        videos = next
        return frames
    }
}
