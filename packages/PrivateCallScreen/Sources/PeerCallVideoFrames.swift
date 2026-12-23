import CallVideoLayer
import Foundation
import LoomCore
import LoomUI

final class PeerCallVideoFrames: LoomImageSource {
    struct Video {
        let view: CallVideoPictures
        let isIncoming: Bool
    }

    struct Frame: Encodable {
        struct Resolution: Encodable {
            let width, height: CGFloat
        }
        let id, source: String
        let incoming, mirrored: Bool
        let turns: Int
        let resolution: Resolution
    }

    private static let prefix = "peerCall:video:"

    private let photos: (any LoomImageSource)?
    private var ids: [ObjectIdentifier: String] = [:]
    private var streams: [String: CallVideoPictures] = [:]
    private var nextId = 0

    init(photos: (any LoomImageSource)?) { self.photos = photos }

    func handles(_ name: String) -> Bool { name.hasPrefix(Self.prefix) || photos?.handles(name) == true }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (LoomPixelImage?, Bool) -> Void) -> LoomImageRequest? {
        guard name.hasPrefix(Self.prefix) else { return photos?.loadImage(name, size: size, scale: scale, update: update) }
        return streams[name].map { stream in
            LoomImageRequest(cancel: stream.watch(size: CGSize(width: size.width * scale, height: size.height * scale)) { [weak self] picture in
                if self?.streams[name] === stream { update(picture, false) }
            })
        }
    }

    func bind(_ videos: [Video]) -> [Frame] {
        streams = [:]
        let shown = videos.filter { $0.view.videoMetrics != nil }
        ids = ids.filter { id in shown.contains { ObjectIdentifier($0.view) == id.key } }
        return shown.compactMap { video in
            guard let metrics = video.view.videoMetrics else { return nil }
            let key = ObjectIdentifier(video.view)
            if ids[key] == nil {
                nextId += 1
                ids[key] = "v\(nextId)"
            }
            guard let id = ids[key] else { return nil }
            let source = "\(Self.prefix)\(id):\(metrics.turns)\(metrics.isMirrored ? "m" : "")", size = metrics.displayResolution
            streams[source] = video.view
            return Frame(id: id, source: source, incoming: video.isIncoming, mirrored: metrics.isMirrored, turns: metrics.turns,
                         resolution: .init(width: size.width, height: size.height))
        }
    }
}
