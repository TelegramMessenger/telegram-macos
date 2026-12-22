import PlatformMac
import TelegramCore
import Postbox
import SwiftSignalKit
import TelegramMedia

import TelegramContext
import TelegramUtils
import LoomCore
import InputDataUI
import LoomUI

final class GalleryControls {

    private let context: any AccountContextProtocol
    private let interactions: GalleryInteractions
    private let thumbs: GalleryThumbnails
    let avatars: any LoomPeerAvatarSource
    private var snapshot: [String: Value]
    private var peerId: PeerId?
    private weak var screen: LoomScreenController?
    private var menuActions: [String: () -> Void] = [:]
    private let zoomDisposable = MetaDisposable()

    init(context: any AccountContextProtocol, interactions: GalleryInteractions, thumbs: GalleryThumbnails, chrome: GalleryChrome = GalleryChrome(), onScreen: Bool = false) {
        self.context = context
        self.interactions = interactions
        self.thumbs = thumbs
        self.avatars = LoomPeerAvatars.make(account: context.account, fallback: thumbs.images, placeholderFont: { _ in .avatar(18) })
        self.snapshot = [
            "chrome": .record(chrome.fields),
            "phase": .string(onScreen ? "in" : "hidden"),
            "entry": .null,
            "entryCanShare": .bool(true),
            "galleryCanShare": .bool(true),
            "author": .null,
            "zoom": .null,
        ]
    }

    deinit {
        zoomDisposable.dispose()
    }

    func attach(_ screen: LoomScreenController) {
        self.screen = screen
        screen.set("data", .record(snapshot))
        screen.onPublish = { [weak self] in self?.perform($0) }
        thumbs.onUpdate = { [weak screen] value in
            guard let screen else { return }
            if !screen.handle("stripChanged", [value]) { screen.set("strip", value) }
        }
    }

    private func perform(_ value: Value) {
        if case let .record(fields) = value {
            if let item = fields["select"]?.asString.flatMap(thumbs.item) { interactions.select(item) }
            if let id = fields["perform"]?.asString { menuActions[id]?() }
            return
        }
        switch value.asString {
        case "openInfo":
            if let peerId { interactions.openInfo(peerId) }
        case "share", "more":
            guard let view = screen?.loomView, let anchor = view.popoverAnchor(id: value.text, slot: value.text) else { return }
            if value.text == "share" { interactions.share(anchor) } else { _ = interactions.showActions(anchor) }
        case "openMessage": interactions.openMessage()
        case "zoomIn": interactions.zoomIn()
        case "zoomOut": interactions.zoomOut()
        case "rotate": interactions.rotateLeft()
        case "fastSave": interactions.fastSave()
        case "close": interactions.close()
        case "dismiss":
            guard let event = Platform.current.input.nativeEvent else { return interactions.close() }
            _ = interactions.dismiss(event)
        default: break
        }
    }

    func notice(_ kind: String) {
        _ = screen?.loomView?.handle("notice", [.string(kind)])
    }

    func showMenu(_ handler: String, facts: Value, actions: [String: () -> Void], options: LoomMenuOptions) {
        guard let view = screen?.loomView else { return }
        menuActions = actions
        GalleryMenuPresentation.run(in: view, options: options) {
            _ = view.handle(handler, [facts])
        }
    }

    func update(_ item: MGalleryItem?) {
        guard let item, let interfaceState = item.entry.interfaceState else {
            peerId = nil
            set(["entry": item.map { Self.entryFacts($0.entry, cachedData: interactions.cachedPeerData()) } ?? .null, "author": .null, "zoom": .null, "entryCanShare": .null])
            zoomDisposable.set(nil)
            return
        }
        peerId = interfaceState.0
        set([
            "entry": Self.entryFacts(item.entry, cachedData: interactions.cachedPeerData()),
            "author": .record([
                "id": .string(String(interfaceState.0.toInt64())),
                "timestamp": .double(interfaceState.1),
                "timeDifference": .double(context.timeDifference),
            ]),
            "entryCanShare": .bool(item.entry.canShare),
            "galleryCanShare": .bool(interactions.canShare()),
        ])
        zoomDisposable.set((item.magnify.get() |> deliverOnMainQueue).start(next: { [weak self, weak item] value in
            guard let self, let item else { return }
            self.set(["zoom": .record([
                "value": .double(Double(value)),
                "min": .double(Double(item.minMagnify)),
                "max": .double(Double(item.maxMagnify)),
            ])])
        }))
    }

    func animateIn() {
        set(["phase": .string("in")])
    }

    func animateOut() {
        set(["phase": .string("out")])
    }

    static func entryFacts(_ entry: GalleryEntry, cachedData: CachedPeerData?) -> Value {
        switch entry {
        case let .instantMedia(media, _):
            return .record(["kind": .string("instantMedia"), "protected": .bool(entry.isProtected(cachedData: cachedData)), "media": mediaFacts(media.media)])
        case let .message(messageEntry):
            let message = messageEntry.message
            let ad = message?.adAttribute != nil
            return .record([
                "kind": .string("message"),
                "ad": .bool(ad),
                "protected": .bool(entry.isProtected(cachedData: cachedData)),
                "media": ad ? .null : mediaFacts(message?.anyMedia, messageDetails: true),
            ])
        case let .photo(_, _, photo, _, _, _, _, _, _):
            return .record(["kind": .string("photo"), "videoCount": .int(photo.videoRepresentations.count)])
        case let .media(media, _, _):
            return .record(["kind": .string("media"), "media": mediaFacts(media)])
        }
    }

    private static func mediaFacts(_ media: (any Media)?, messageDetails: Bool = false) -> Value {
        if media is TelegramMediaImage {
            return .record(["kind": .string("image")])
        }
        if let file = media as? TelegramMediaFile {
            let video = file.isVideo
            return .record([
                "kind": .string("file"),
                "fileName": file.fileName.map(Value.string) ?? .null,
                "video": .bool(video),
                "graphic": .bool(messageDetails && !video && file.isGraphicFile),
                "hls": .bool(messageDetails && video && isHLSVideo(file: file)),
            ])
        }
        if let webpage = media as? TelegramMediaWebpage {
            let playable: Bool
            if messageDetails, case let .Loaded(content) = webpage.content {
                playable = ExternalVideoLoader.isPlayable(content)
            } else {
                playable = false
            }
            return .record(["kind": .string("webpage"), "playable": .bool(playable)])
        }
        return .null
    }

    private func set(_ values: [String: Value]) {
        snapshot.merge(values) { _, new in new }
        guard let screen else { return }
        let value = Value.record(snapshot)
        if !screen.handle("controlsChanged", [value]) { screen.set("data", value) }
    }

}
