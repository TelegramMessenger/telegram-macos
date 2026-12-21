import AppKit
import InputDataUI
import CallVideoLayer
import LoomCore
import LoomUI

final class PeerCallVideoControl: LoomNativeControl {
    let video: NativeCallVideo

    init(video: NativeCallVideo) {
        self.video = video
    }

    var view: NSView {
        video.video.view
    }

    var hitPolicy: LoomNativeHitPolicy {
        .none
    }

    func update(_ element: Element, theme: LoomTheme, animated: Bool) {}
}

final class PeerCallVideoFrames {
    struct Video {
        let view: CallVideo
        let isIncoming: Bool
    }

    private struct Layout: Equatable {
        struct Placement: Equatable {
            let id: String
            let incoming: Bool
            let aspect: CGFloat?
        }

        let size: CGSize
        let videos: [Placement]
    }

    weak var screen: LoomScreenController?
    private var ids: [ObjectIdentifier: String] = [:]
    private var videos: [String: Video] = [:]
    private var nextId = 0
    private var published: Layout?

    private func video(_ element: Element) -> CallVideo? {
        let prefix = "peerCall:video:"
        guard element.style.image.hasPrefix(prefix) else { return nil }
        return videos[String(element.style.image.dropFirst(prefix.count))]?.view
    }

    func control(for element: Element) -> LoomNativeControl? {
        (video(element) as? NativeCallVideo).map { LoomNativeContainer.wrapping(PeerCallVideoControl(video: $0)) }
    }

    func layer(for element: Element) -> LoomHostedLayer? { video(element) as? LoomHostedLayer }

    func update(size: NSSize, animated: Bool, videos shown: [Video]) {
        var next: [String: Video] = [:]
        var nextIds: [ObjectIdentifier: String] = [:]
        var entries: [(id: String, incoming: Bool, fromLibrary: Bool, resolution: CGSize?)] = []
        for video in shown {
            let key = ObjectIdentifier(video.view)
            let id: String
            if let existing = ids[key] {
                id = existing
            } else {
                nextId += 1
                id = "v\(nextId)"
            }
            nextIds[key] = id
            next[id] = video
            entries.append((id, video.isIncoming, video.view is NativeCallVideo, video.view.videoMetrics?.displayResolution))
        }
        ids = nextIds
        videos = next
        let layout = Layout(size: size, videos: entries.map {
            .init(id: $0.id, incoming: $0.incoming, aspect: $0.resolution.flatMap { $0.width > 0 && $0.height > 0 ? $0.width / $0.height : nil })
        })
        guard published != layout else { return }
        published = layout
        screen?.handle("videoChanged", [.record([
            "width": .double(Double(size.width)),
            "height": .double(Double(size.height)),
            "animated": .bool(animated),
            "videos": .list(entries.map { video in
                let resolution: Value = video.resolution.map {
                    .record(["width": .double(Double($0.width)), "height": .double(Double($0.height))])
                } ?? .null
                return .record([
                    "id": .string(video.id),
                    "incoming": .bool(video.incoming),
                    "fromLibrary": .bool(video.fromLibrary),
                    "resolution": resolution,
                ])
            }),
        ])])
    }
}
