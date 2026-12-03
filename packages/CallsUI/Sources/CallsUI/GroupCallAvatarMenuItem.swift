import AppKit
import InputDataUI
import Localization
import LoomCore
import LoomNative
import LoomUI
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramMedia
import TelegramMediaUtils
import TelegramTheme
import TelegramUtils

private final class ParticipantPhotoMediaView: View {
    private let imageView: TransformImageView
    private let videoView: MediaPlayerView?
    private let player: MediaPlayer?
    private let fetch = MetaDisposable()

    init(size: NSSize, peer: Peer, photo: TelegramPeerPhoto?, account: Account) {
        imageView = TransformImageView(frame: size.bounds)
        if let video = photo?.image.videoRepresentations.last {
            videoView = MediaPlayerView(backgroundThread: true)
            let player = MediaPlayer(postbox: account.postbox, userLocation: .peer(peer.id), userContentType: .avatar, reference: .standalone(resource: video.resource), streamable: true, video: true, preferSoftwareDecoding: false, enableSound: false, fetchAutomatically: true)
            self.player = player
            player.actionAtEnd = .loop(nil)
            if let start = video.startTimestamp {
                player.seek(timestamp: start)
            }
        } else {
            videoView = nil
            player = nil
        }
        super.init(frame: size.bounds)
        addSubview(imageView)
        if let videoView, let player {
            videoView.isEventLess = true
            videoView.frame = imageView.frame
            addSubview(videoView, positioned: .above, relativeTo: imageView)
            player.attachPlayerView(videoView)
            player.play()
        } else {
            setPhoto(photo, peer: peer, account: account)
        }
    }

    required init(frame: NSRect) {
        fatalError("init(frame:) has not been implemented")
    }

    required init?(coder: NSCoder) { nil }

    deinit {
        fetch.dispose()
    }

    override func layout() {
        super.layout()
        imageView.frame = bounds
        videoView?.frame = bounds
    }

    private func setPhoto(_ photo: TelegramPeerPhoto?, peer: Peer, account: Account) {
        let representations: [TelegramMediaImageRepresentation]
        if let user = peer as? TelegramUser {
            representations = user.profileImageRepresentations
        } else if let channel = peer as? TelegramChannel {
            representations = channel.profileImageRepresentations
        } else if let group = peer as? TelegramGroup {
            representations = group.profileImageRepresentations
        } else {
            representations = []
        }

        guard let dimensions = representations.last?.dimensions.size else {
            imageView.setSignal(signal: generateEmptyRoundAvatar(imageView.frame.size, font: .avatar(90), account: account, peer: peer) |> map { TransformImageResult($0, true) })
            return
        }

        let id = representations.first?.resource.id.hashValue ?? Int(peer.id.toInt64())
        let image = photo?.image ?? TelegramMediaImage(imageId: MediaId(namespace: 0, id: MediaId.Id(id)), representations: representations, immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
        let arguments = TransformImageArguments(corners: ImageCorners(), imageSize: dimensions, boundingSize: frame.size, intrinsicInsets: NSEdgeInsets())
        imageView.setSignal(signal: cachedMedia(media: image, arguments: arguments, scale: backingScaleFactor), clearInstantly: false)
        imageView.setSignal(chatMessagePhoto(account: account, imageReference: ImageMediaReference.standalone(media: image), peer: peer, scale: backingScaleFactor), clearInstantly: false, animate: true, cacheImage: { result in
            cacheMedia(result, media: image, arguments: arguments, scale: System.backingScale)
        })
        imageView.set(arguments: arguments)
        if let reference = PeerReference(peer), let resource = image.representations.last?.resource {
            fetch.set(fetchedMediaResource(mediaBox: account.postbox.mediaBox, userLocation: .peer(peer.id), userContentType: .image, reference: .avatar(peer: reference, resource: resource)).start())
        }
    }
}

private final class ParticipantPhotoMediaSurface: NSView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

private final class ParticipantPhotoMedia: LoomNativeControl {
    let view: NSView = ParticipantPhotoMediaSurface(frame: .zero)
    private let fallback: NSView
    private var pages: [NSView]
    private weak var visible: NSView?

    init(fallback: NSView) {
        view.wantsLayer = true
        self.fallback = fallback
        pages = [fallback]
    }

    var count: Int { pages.count }

    func setPhotos(_ photos: [TelegramPeerPhotoHolder], make: (TelegramPeerPhoto) -> NSView) {
        let limited = photos.prefix(10)
        guard let first = limited.first else { return }
        if first.value.image.videoRepresentations.isEmpty {
            pages = [fallback] + limited.dropFirst().map { make($0.value) }
        } else {
            pages = limited.map { make($0.value) }
        }
    }

    func update(_ element: Element, theme: LoomTheme, animated: Bool) {
        let source = element.style.image.split(separator: ":")
        guard source.count == 4, let index = Int(source[1]), pages.indices.contains(index) else { return }
        let next = pages[index]
        guard next !== visible else { return }
        if animated, visible != nil {
            let transition = CATransition()
            if source[2] == "fade" {
                transition.type = .fade
            } else {
                transition.type = .push
                transition.subtype = source[2] == "pushFromLeft" ? .fromLeft : .fromRight
            }
            transition.duration = 0.18
            transition.timingFunction = CAMediaTimingFunction(name: .easeOut)
            view.layer?.add(transition, forKey: kCATransition)
        }
        visible?.removeFromSuperview()
        next.frame = view.bounds
        next.autoresizingMask = [.width, .height]
        view.addSubview(next)
        visible = next
    }
}

private final class GroupCallAvatarMenuView: NSView {
    static let size = NSSize(width: 190, height: 194)
    private static let source = LoomScreenSource.bundled(id: "calls.participant.photos", bundle: .module)
    private let request = MetaDisposable()

    init(peer: Peer, context: any AccountContextProtocol, label: String) {
        super.init(frame: Self.size.bounds)
        #if DEBUG
        let document = try? Self.source.developmentDocument()
        #else
        let document = try? Self.source.bundledDocument()
        #endif
        guard let document, let environment = InputDataUIHooks.shared.loomEnvironment(theme) else { return }
        let initialSize = NSSize(width: Self.size.width + 2, height: Self.size.height + 2)
        let fallback = ParticipantPhotoMediaView(size: initialSize, peer: peer, photo: nil, account: context.account)
        let media = ParticipantPhotoMedia(fallback: fallback)
        let cached = syncPeerPhotos(peerId: peer.id)
        media.setPhotos(cached) { ParticipantPhotoMediaView(size: initialSize, peer: peer, photo: $0, account: context.account) }
        let loom = LoomView(document: document, context: environment.context, initialState: [
            "title": .string(label),
            "gallery": .record(["count": .int(media.count), "loaded": .bool(!cached.isEmpty)]),
        ], frame: bounds, media: { _, _ in media }, trust: .app)
        loom.backgroundToken = "clear"
        loom.acceptsFocus = false
        loom.autoresizingMask = [.width, .height]
        addSubview(loom)

        if cached.isEmpty {
            let photos = peerPhotos(context: context, peerId: peer.id, force: true)
                |> filter { !$0.isEmpty }
                |> take(1)
                |> deliverOnMainQueue
            let account = context.account
            request.set(photos.start(next: { [weak loom, weak media] photos in
                guard let loom, let media else { return }
                media.setPhotos(photos) { ParticipantPhotoMediaView(size: loom.bounds.size, peer: peer, photo: $0, account: account) }
                loom.runtime.set("gallery", .record(["count": .int(media.count), "loaded": .bool(true)]))
            }))
        }
    }

    required init?(coder: NSCoder) {
        nil
    }

    deinit {
        request.dispose()
    }
}

public final class GroupCallAvatarMenuItem: ContextMenuItem {
    private let label: String
    private let media: ContextMenuRowView

    public init(_ peer: Peer, context: any AccountContextProtocol) {
        let label = L.voiceOver.commonPhotoOf(peer.displayTitle)
        self.label = label
        self.media = ContextMenuRowView(size: GroupCallAvatarMenuView.size, interactive: true) {
            GroupCallAvatarMenuView(peer: peer, context: context, label: label)
        }
        super.init("")
    }

    required public init(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    public override var rowFields: [String: Any] {
        ["row": "media", "inert": true, "label": label, "media": ["view": media, "fillsWidth": true]]
    }
}
