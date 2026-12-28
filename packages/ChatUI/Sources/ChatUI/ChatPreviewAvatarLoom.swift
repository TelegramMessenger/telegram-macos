import InputDataUI
import Localization
import LoomCore
import LoomUI
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramMedia
import TelegramTheme
import TelegramUtils
import PlatformServices; import FoundationUtils

final class ChatPeerAvatarLayer {
    let layer = SimpleLayer()
    private let disposable = MetaDisposable()
    private var account: Account?, peer: Peer?, message: Message?, scale = System.backingScale
    private(set) var stillImage: LoomPixelImage?

    init(size: CGSize) {
        layer.bounds = CGRect(origin: .zero, size: size)
        layer.contentsScale = scale
        layer.contentsGravity = .resizeAspectFill
    }
    deinit { disposable.dispose() }

    func updateScale(_ scale: CGFloat) {
        let next = max(1, scale)
        guard self.scale != next else { return }
        self.scale = next
        layer.contentsScale = next
        reload(synchronous: false)
    }

    func setSize(_ size: CGSize) {
        guard size.width > 0, size.height > 0, layer.bounds.size != size else { return }
        layer.bounds = CGRect(origin: .zero, size: size)
        reload(synchronous: false)
    }

    func setPeer(account: Account, peer: Peer?, message: Message? = nil, synchronous: Bool = false) {
        (self.account, self.peer, self.message) = (account, peer, message)
        reload(synchronous: synchronous)
    }

    private func reload(synchronous: Bool) {
        guard let account, let peer else { disposable.set(nil); stillImage = nil; layer.contents = nil; return }
        let size = layer.bounds.size
        guard size.width > 0, size.height > 0 else { return }
        let rep = peer.smallProfileImage, letters = peerDisplayLetters(peer)
        if let cached = cachedPeerAvatarImage(peer: peer, representation: rep, displayLetters: letters, displayDimensions: size, scale: scale, font: .avatar(.title)) {
            disposable.set(nil)
            stillImage = cached
            layer.contents = cached
            return
        }
        let photo = PeerPhoto.peer(peer, rep, peer.namePeerColor, letters, message, nil)
        disposable.set((peerAvatarImage(account: account, photo: photo, displayDimensions: size, scale: scale, font: .avatar(.title), synchronousLoad: synchronous) |> deliverOnMainQueue).start(next: { [weak self] image, _ in
            self?.stillImage = image
            self?.layer.contents = image
        }))
    }
}

private final class ChatLoomAvatarArtwork: LoomSlotArtwork, LoomInteractionSnapshotSource {
    let image = ChatPeerAvatarLayer(size: CGSize(width: 36, height: 36))
    var interactionSnapshot: LoomPixelImage? { image.stillImage }

    init() { super.init(image.layer, playsMedia: false) }

    override func arrangeSlot(_ slot: any LoomMediaSlot, size: CGSize, scale: CGFloat, theme: LoomTheme) {
        image.updateScale(scale)
        image.setSize(size)
    }
}

final class ChatLoomAvatarVideo: LoomHostedArtwork {
    static let prefix = "layer:sender:"
    private let surface = MediaPlayerSurface(hidesUntilReady: true)
    private let photos = MetaDisposable()
    private var player: MediaPlayer?
    private var resource: MediaResourceId?

    static func make(_ source: String, row: (Int) -> (any ChatFloatingAvatarRow)?) -> ChatLoomAvatarVideo? {
        guard source.hasPrefix(prefix), let key = Int(source.dropFirst(prefix.count).prefix { $0 != ":" }),
              let item = row(key), let peer = item.peer else { return nil }
        return ChatLoomAvatarVideo(context: item.chatInteraction.interactionContext, peer: peer)
    }

    init(context: any AccountContextProtocol, peer: Peer) {
        super.init(surface.layer)
        nativeContent.isHidden = true
        photos.set((peerPhotos(context: context, peerId: peer.id) |> deliverOnMainQueue).start(next: { [weak self] photos in
            let video = photos.first?.image.videoRepresentations.first
            guard let self, self.resource != video?.resource.id else { return }
            self.resource = video?.resource.id
            if let player = self.player {
                player.pause()
                self.surface.detachPlayer()
            }
            self.player = video.map { Self.makeVideoPlayer($0, context: context, peer: peer) }
            self.player?.attachPlayerSurface(self.surface)
            if self.isPlayable { self.player?.play() }
        }))
    }

    deinit { photos.dispose(); player?.pause() }

    override func playbackChanged() {
        nativeContent.isHidden = !isPlayable
        if isPlayable { player?.play() } else { player?.pause() }
    }

    override func arrange(_ element: LoomCore.Element, size: CGSize, scale: CGFloat, theme: LoomTheme) {
        surface.bounds = CGRect(origin: .zero, size: size)
    }

    private static func makeVideoPlayer(_ video: TelegramMediaImage.VideoRepresentation, context: any AccountContextProtocol, peer: Peer) -> MediaPlayer {
        let reference: MediaResourceReference = PeerReference(peer).map { .avatar(peer: $0, resource: video.resource) } ?? .standalone(resource: video.resource)
        let player = MediaPlayer(postbox: context.account.postbox, userLocation: .peer(peer.id), userContentType: .avatar, reference: reference,
                                 streamable: true, video: true, preferSoftwareDecoding: false, enableSound: false, fetchAutomatically: true)
        player.actionAtEnd = .loop(nil)
        if let seekTo = video.startTimestamp { player.seek(timestamp: seekTo) }
        return player
    }
}

final class ChatLoomAvatar {
    static let document = try? LoomScreenSource.bundled(id: "chat.preview.row", bundle: .module).bundledDocument()
    let view: LoomView
    private let artwork = ChatLoomAvatarArtwork()
    private var loadingToken = 0
    private var storyRequest: Disposable?
    private var video: ChatLoomAvatarVideo?
    private var videoPeer: Peer?
    private weak var videoAccount: Account?
    private var photoGeneration = 0
    private let menuBinding = ChatAvatarMenuBinding()
    private var menu: (() -> LoomMenuHost?)?
    private var pressEvent: PlatformInputEvent?
    private var colors = theme.colors
    private weak var item: (any ChatFloatingAvatarRow)?

    init(_ document: Document) {
        var context = LoomUIContext(theme: .telegram(colors, nextIcon: nil), localize: _NSLocalizedString)
        context.format = { key, args in
            guard key == "VoiceOver.Common.PhotoOf", let name = args.first?.asString else { return nil }
            return L.voiceOver.commonPhotoOf(name)
        }
        view = LoomView(document: document, context: context, frame: .zero, trust: .app, rendersInitially: false)
        view.acceptsFocus = false
        view.backgroundToken = "clear"
        #if os(macOS) && !LOOM_PORTABLE
        view.scalesHostLayerOnPress = true
        #endif
        view.hostedLayerFilter = { element in
            element.style.image == "preview:avatar" || element.style.image.hasPrefix("preview:avatar-video:")
        }
        view.hostedLayers = { [weak self] element in
            guard let self else { return nil }
            switch element.style.image {
            case "preview:avatar": return self.artwork
            case let image where image.hasPrefix("preview:avatar-video:"): return self.video
            default: return nil
            }
        }
        view.onWindowChange = { [weak self] change in
            guard let self, case let .attachment(window) = change else { return }
            if window != nil, self.loadingToken != 0 {
                self.view.handle("beginAvatarStoryLoad", [.int(self.loadingToken), .double(PlatformClock.now), .bool(true)])
            }
        }
        view.onEmit = { [weak self] event, arguments in
            guard let self, let item = self.item else { return }
            switch event {
            case "avatarPressed":
                self.view.handle("activateAvatar", [.bool(item.chatInteraction.presentation.isSelecting)])
            case "avatarPress":
                self.pressEvent = arguments.first?.isTruthy == true ? Platform.current.input.currentEvent : nil
            case "selectMessage":
                item.chatInteraction.toggleUnderMouseMessage()
            case "openAuthor":
                item.openInfo()
            case "openStories":
                if let messageId = item.message?.id, let peer = item.peer {
                    item.chatInteraction.openChatPeerStories(messageId, peer.id) { [weak self] in self?.showStoryProgress($0) }
                }
            case "avatarMenu":
                if let event = self.view.menuInput, event.clickCount == 1, let menu = self.menu?() {
                    self.view.showMenu(menu, event: event)
                }
            case "avatarHold":
                if let event = self.pressEvent, event.kind == .mouseDown, event.hostWindow === self.view.window, let menu = self.menu?() {
                    self.view.showMenu(menu, event: event)
                }
            default:
                break
            }
        }
    }

    deinit {
        storyRequest?.dispose()
    }

    var storyControl: PlatformHost? {
        if view.hasPendingUpdate { view.updateNow() }
        return view.interactionView(id: "preview-avatar-image")
    }

    func update(_ item: any ChatFloatingAvatarRow, peer: Peer) {
        if self.item !== item { view.dispatch("endAvatarStoryLoad", [.int(loadingToken)]) }
        self.item = item
        pressEvent = nil
        if colors !== theme.colors {
            colors = theme.colors
            view.theme = .telegram(colors, nextIcon: nil)
        }
        let context = item.chatInteraction.interactionContext
        artwork.image.setPeer(account: context.account, peer: peer, message: item.message)
        let hasMenu = peer.id.id._internalGetInt64Value() != 0
        if hasMenu {
            let menuContext = ChatAvatarContextMenu.menuContext(item, peer: peer)
            let factory = ChatAvatarContextMenu.photoContextMenu(item, peer: peer, setOpenProgress: { [weak self] in self?.showStoryProgress($0) })
            menu = menuBinding.update(factory, context: menuContext) { [weak item] in
                guard let item else { return false }
                return ChatAvatarContextMenu.menuContext(item, peer: peer) == menuContext
            }
        } else {
            menu = menuBinding.update(nil)
        }
        let sender = ChatHistoryPhotos.sender(peer, row: item)
        view.dispatch("showAvatar", [.record(sender)])
        let flags = Value.record(sender.merging(["animationsLite": .bool(isLite(.animations))]))
        let enabled = view.dispatch("deriveAvatarVideo", [flags]) && view.value(of: "avatarCanPlayVideo")?.isTruthy == true
        updateVideo(context: context, peer: peer, enabled: enabled)
    }

    private func showStoryProgress(_ signal: Signal<Never, NoError>) {
        loadingToken &+= 1
        let token = loadingToken
        storyRequest?.dispose()
        view.handle("beginAvatarStoryLoad", [.int(token), .double(PlatformClock.now)])
        let finish: () -> Void = { [weak self] in self?.view.handle("endAvatarStoryLoad", [.int(token)]) }
        let request = (signal |> deliverOnMainQueue).start(completed: finish)
        storyRequest = request
        SetOpenStoryDisposable(ActionDisposable {
            request.dispose()
            Queue.mainQueue().async(finish)
        })
    }

    private func updateVideo(context: any AccountContextProtocol, peer: Peer, enabled: Bool) {
        if !enabled && videoPeer == nil { return }
        if enabled && videoAccount === context.account && videoPeer?.isEqual(peer) == true { return }
        videoAccount = enabled ? context.account : nil
        videoPeer = enabled ? peer : nil
        video = enabled ? ChatLoomAvatarVideo(context: context, peer: peer) : nil
        photoGeneration &+= 1
        view.handle("showAvatarVideo", [video == nil ? .null : .string(String(photoGeneration))])
    }
}
