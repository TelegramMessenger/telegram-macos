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

    static let corners = ["topLeft", "topRight", "bottomLeft", "bottomRight"]
    static let snapDuration: Double = 0.35

    private let state = ValuePromise<Value>(ignoreRepeated: true)
    private var ids: [ObjectIdentifier: String] = [:]
    private var videos: [String: Video] = [:]
    private var nextId = 0
    private var layout: LoomRecord?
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
        guard let video = videos.first(where: { PeerCallVideoLoomLibrary.mediaName($0.key) == media })?.value else { return nil }
        return PeerCallVideoControl(video: video.view)
    }

    func update(size: NSSize, duration: Double, corner: String, large: Video?, small: Video?, force: Bool) {
        var next: [String: Video] = [:]
        var nextIds: [ObjectIdentifier: String] = [:]
        var entries: [(id: String, video: Video, small: Bool)] = []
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
            entries.append((id, video, isSmall))
        }
        ids = nextIds
        videos = next
        let record = PeerCallVideoLoomLibrary.record(size: size, duration: duration, corner: corner, videos: entries.map { ($0.id, $0.small, peerCallSmallVideoSize($0.video.view.videoMetrics?.displayResolution)) })
        guard let layout = PeerCallVideoLoomLibrary.changedLayout(record, previous: self.layout, force: force) else { return }
        self.layout = layout
        state.set(.record(record))
    }

    static func changedLayout(_ record: LoomRecord, previous: LoomRecord?, force: Bool) -> LoomRecord? {
        var layout = record
        layout["duration"] = nil
        guard force || layout != previous else { return nil }
        return layout
    }

    static func mediaName(_ id: String) -> String {
        "peerCall:video:\(id)"
    }

    static func record(size: NSSize, duration: Double, corner: String, videos: [(id: String, small: Bool, smallSize: NSSize)]) -> LoomRecord {
        [
            "width": .double(Double(size.width)),
            "height": .double(Double(size.height)),
            "duration": .double(duration),
            "largeVideo": .bool(videos.contains { !$0.small }),
            "corner": .string(corner),
            "videos": .list(videos.map { video in
                .record([
                    "id": .string(video.id),
                    "media": .string(mediaName(video.id)),
                    "small": .bool(video.small),
                    "smallWidth": .double(Double(video.smallSize.width)),
                    "smallHeight": .double(Double(video.smallSize.height)),
                ])
            }),
        ]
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
