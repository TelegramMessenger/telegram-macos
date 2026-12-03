import Cocoa
import TGUIKit
import TelegramCore
import Postbox
import SwiftSignalKit
import ExternalVideoUtils
import TelegramMedia
import TelegramMediaUtils
import TelegramContext
import TelegramUtils
import MessageUtils
import Localization
import ShortPeerRow
import InputDataUI
import LoomCore
import LoomTelegram
import LoomUI

final class GalleryControlsLoomLibrary {
    static let height: CGFloat = 150

    private let context: any AccountContextProtocol
    private let interactions: GalleryInteractions
    private let thumbs: GalleryThumbsLoomLibrary
    private let avatars: LoomPeerAvatars
    private let state: ValuePromise<Value>
    private var snapshot: [String: Value]
    private var peerId: PeerId?
    private var item: MGalleryItem?
    private var anchors: [String: Control] = [:]
    private let peerDisposable = MetaDisposable()
    private let zoomDisposable = MetaDisposable()

    private static let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        formatter.doesRelativeDateFormatting = true
        formatter.timeZone = NSTimeZone.local
        return formatter
    }()

    init(context: any AccountContextProtocol, interactions: GalleryInteractions, thumbs: GalleryThumbsLoomLibrary, onScreen: Bool = false) {
        self.context = context
        self.interactions = interactions
        self.thumbs = thumbs
        self.avatars = LoomPeerAvatars(account: context.account, fallback: thumbs.images, placeholderFont: { _ in .avatar(18) })
        self.snapshot = [
            "phase": .string(onScreen ? "in" : "hidden"),
            "entry": Self.entryFacts(nil),
            "canShare": .bool(true),
            "hasPeer": .bool(false),
            "avatar": .string(""),
            "name": .string(""),
            "author": .string(""),
            "date": .string(""),
            "zoomIn": .bool(true),
            "zoomOut": .bool(true),
        ]
        self.state = ValuePromise(.record(snapshot))
    }

    deinit {
        peerDisposable.dispose()
        zoomDisposable.dispose()
    }

    func make() -> (libraries: LoomLibraries, images: LoomImageSource) {
        let libraries = LoomLibraries([LoomTelegramLibraries.galleryControls, LoomTelegramLibraries.galleryThumbs])
        let interactions = self.interactions
        thumbs.install(into: libraries, interactions: interactions)
        libraries.implementSource("galleryControls.state") { [self] _, _, update in
            let disposable = state.get().start(next: update)
            return { disposable.dispose() }
        }
        libraries.implementAction("galleryControls.openInfo") { [self] _, _ in
            guard let peerId else { return }
            interactions.openInfo(peerId)
        }
        libraries.implementAction("galleryControls.openMessage") { _, _ in
            interactions.openMessage()
        }
        libraries.implementAction("galleryControls.share") { [self] args, call in
            guard let anchor = anchor(args.first?.text ?? "", call: call) else { return }
            interactions.share(anchor)
        }
        libraries.implementAction("galleryControls.more") { [self] args, call in
            guard let anchor = anchor(args.first?.text ?? "", call: call) else { return }
            _ = interactions.showActions(anchor)
        }
        libraries.implementAction("galleryControls.zoomIn") { _, _ in
            interactions.zoomIn()
        }
        libraries.implementAction("galleryControls.zoomOut") { _, _ in
            interactions.zoomOut()
        }
        libraries.implementAction("galleryControls.rotate") { _, _ in
            interactions.rotateLeft()
        }
        libraries.implementAction("galleryControls.fastSave") { _, _ in
            interactions.fastSave()
        }
        libraries.implementAction("galleryControls.dismiss") { _, _ in
            if let event = NSApp.currentEvent {
                _ = interactions.dismiss(event)
            } else {
                interactions.close()
            }
        }
        libraries.implementAction("galleryControls.close") { _, _ in
            interactions.close()
        }
        return (libraries, avatars)
    }

    func attach(_ loomView: @escaping () -> LoomView?) {
        thumbs.attach(loomView)
    }

    func update(_ item: MGalleryItem?) {
        guard let item, let interfaceState = item.entry.interfaceState else { return }
        self.item = item
        set(["entry": Self.entryFacts(item.entry)])
        peerDisposable.set((context.account.postbox.loadedPeerWithId(interfaceState.0) |> deliverOnMainQueue).start(next: { [weak self, weak item] peer in
            guard let self, let item else { return }
            let timestamp = interfaceState.1 == 0 ? 0 : interfaceState.1 - self.context.timeDifference
            self.avatars.update([peer])
            self.peerId = peer.id
            self.set([
                "hasPeer": .bool(true),
                "avatar": .string(LoomPeerAvatars.name(peer.id)),
                "name": .string(peer.displayTitle.prefixWithDots(30)),
                "author": .string(peer.displayTitle),
                "date": .string(timestamp == 0 ? "" : Self.dateFormatter.string(from: Date(timeIntervalSince1970: timestamp))),
                "canShare": .bool(item.entry.canShare && self.interactions.canShare()),
            ])
        }))
        zoomDisposable.set((item.magnify.get() |> deliverOnMainQueue).start(next: { [weak self, weak item] value in
            guard let self, let item else { return }
            self.set(["zoomOut": .bool(item.minMagnify < value), "zoomIn": .bool(item.maxMagnify > value)])
        }))
    }

    func animateIn() {
        set(["phase": .string("in")])
    }

    func animateOut() {
        set(["phase": .string("out")])
    }

    static func entryFacts(_ entry: GalleryEntry?) -> Value {
        var kind = "keep"
        var noSave = false
        var photoVideo = false
        switch entry {
        case let .instantMedia(media, _)?:
            if media.media is TelegramMediaImage {
                kind = "all"
            } else if let file = media.media as? TelegramMediaFile, file.isVideo {
                kind = "all"
            }
        case let .message(entry)?:
            let message = entry.message
            let cantSave = message?.containsSecretMedia == true || message?.isCopyProtected() == true
            if message?.adAttribute != nil {
                kind = "ad"
            } else if message?.anyMedia is TelegramMediaImage {
                kind = "image"
                noSave = cantSave
            } else if let file = message?.anyMedia as? TelegramMediaFile {
                if file.isVideo {
                    kind = "video"
                    noSave = cantSave || isHLSVideo(file: file)
                } else if !file.isGraphicFile {
                    kind = "file"
                    noSave = cantSave
                } else {
                    kind = "graphic"
                    noSave = cantSave
                }
            } else if let webpage = message?.anyMedia as? TelegramMediaWebpage {
                if case let .Loaded(content) = webpage.content, ExternalVideoLoader.isPlayable(content) {
                    kind = "webVideo"
                }
            } else {
                kind = "none"
            }
        case let .photo(_, _, photo, _, _, _, _, _, _)?:
            kind = "photo"
            photoVideo = !photo.videoRepresentations.isEmpty
        case let .media(media, _, _)?:
            if media is TelegramMediaImage {
                kind = "mediaRotate"
            } else if let file = media as? TelegramMediaFile, file.isVideo {
                kind = "mediaRotate"
            } else {
                kind = "media"
            }
        case .secureIdDocument?:
            kind = "all"
        case nil:
            kind = "keep"
        }
        return .record(["kind": .string(kind), "noSave": .bool(noSave), "photoVideo": .bool(photoVideo)])
    }

    private func set(_ values: [String: Value]) {
        for (key, value) in values {
            snapshot[key] = value
        }
        state.set(.record(snapshot))
    }

    private func anchor(_ id: String, call: LoomCall) -> Control? {
        guard let view = call.origin as? LoomView, let element = view.element(id: id) else { return nil }
        let control: Control
        if let current = anchors[id], current.superview === view {
            control = current
        } else {
            anchors[id]?.removeFromSuperview()
            control = Control(frame: .zero)
            control.userInteractionEnabled = false
            view.addSubview(control)
            anchors[id] = control
        }
        control.frame = view.rect(of: element)
        return control
    }
}
