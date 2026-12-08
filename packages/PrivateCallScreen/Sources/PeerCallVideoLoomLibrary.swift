import AppKit
import SwiftSignalKit
import TGUIKit
import CallVideoLayer
import LoomCore
import LoomTelegram
import LoomUI

final class PeerCallVideoControl: LoomNativeMotionControl {
    let video: CallVideoView

    init(video: CallVideoView) {
        self.video = video
    }

    var view: NSView {
        video
    }

    func update(_ element: Element, theme: LoomTheme, animated: Bool) {
        video.userInteractionEnabled = false
        let radius = element.style.cornerRadius
        if video.layer?.cornerRadius != radius {
            video.layer?.cornerRadius = radius
        }
    }

    func move(to frame: CGRect, curve: LoomCurve?) {
        let transition = PeerCallVideoLoomLibrary.transition(curve)
        transition.updateFrame(view: video, frame: frame)
        video.updateLayout(size: frame.size, transition: transition)
    }
}

final class PeerCallVideoLoomLibrary {
    struct Video {
        let view: CallVideoView
        let isIncoming: Bool
    }

    private struct Layout: Equatable {
        struct Placement: Equatable {
            let id: String
            let small: Bool
            let fittedSize: CGSize
        }

        let size: CGSize
        let corner: String
        let videos: [Placement]
    }

    static let corners = ["topLeft", "topRight", "bottomLeft", "bottomRight"]
    static let snapDuration: Double = 0.35

    private let state = ValuePromise<Value>()
    private var ids: [ObjectIdentifier: String] = [:]
    private var videos: [String: Video] = [:]
    private var nextId = 0
    private var published: (layout: Layout, duration: Double)?
    var onSwap: ((Bool) -> Void)?
    var onSnap: ((String) -> Void)?

    func install(into libraries: LoomLibraries) {
        libraries.implementSource("peerCallVideo.state") { [weak self] _, _, update in
            guard let self else { return {} }
            let disposable = self.state.get().start(next: update)
            return { disposable.dispose() }
        }
        libraries.implementAction("peerCallVideo.swap") { [weak self] args, _ in
            guard let self, let video = self.videos[args.first?.text ?? ""] else { return }
            self.onSwap?(video.isIncoming)
        }
        libraries.implementAction("peerCallVideo.snap") { [weak self] args, _ in
            guard let corner = args.first?.text, PeerCallVideoLoomLibrary.corners.contains(corner) else { return }
            self?.onSnap?(corner)
        }
    }

    func control(for media: String) -> LoomNativeControl? {
        let prefix = "peerCall:video:"
        guard media.hasPrefix(prefix), let video = videos[String(media.dropFirst(prefix.count))] else { return nil }
        return PeerCallVideoControl(video: video.view)
    }

    func update(size: NSSize, duration: Double, corner: String, large: Video?, small: Video?, force: Bool) {
        var next: [String: Video] = [:]
        var nextIds: [ObjectIdentifier: String] = [:]
        var entries: [(id: String, small: Bool, resolution: CGSize?)] = []
        for (video, isSmall) in [(large, false), (small, true)] {
            guard let video else { continue }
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
            entries.append((id, isSmall, video.view.videoMetrics?.displayResolution))
        }
        ids = nextIds
        videos = next
        let layout = Layout(size: size, corner: corner, videos: entries.map {
            .init(id: $0.id, small: $0.small, fittedSize: peerCallSmallVideoSize($0.resolution))
        })
        guard published?.layout != layout || (force && published?.duration != duration) else { return }
        published = (layout, duration)
        state.set(.record([
            "width": .double(Double(size.width)),
            "height": .double(Double(size.height)),
            "duration": .double(duration),
            "corner": .string(corner),
            "videos": .list(entries.map { video in
                let resolution: Value = video.resolution.map {
                    .record(["width": .double(Double($0.width)), "height": .double(Double($0.height))])
                } ?? .null
                return .record([
                    "id": .string(video.id),
                    "small": .bool(video.small),
                    "resolution": resolution,
                ])
            }),
        ]))
    }

    static func transition(_ curve: LoomCurve?) -> ContainedViewLayoutTransition {
        guard let curve, curve.duration > 0 else { return .immediate }
        switch curve.kind {
        case .spring:
            return .animated(duration: curve.duration, curve: .spring)
        case .timing("easeOut"):
            return .animated(duration: curve.duration, curve: .easeOut)
        case .timing("linear"):
            return .animated(duration: curve.duration, curve: .linear)
        default:
            return .animated(duration: curve.duration, curve: .easeInOut)
        }
    }
}
