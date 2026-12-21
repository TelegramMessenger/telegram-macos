import AppKit
import ChatDrawnRows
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
import LoomAppKit; import FoundationUtils

final class ChatPeerAvatarLayer {
    let layer = CALayer()
    private let disposable = MetaDisposable()
    private var account: Account?, peer: Peer?, message: Message?, scale = System.backingScale
    private(set) var stillImage: CGImage?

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

private final class ChatLoomAvatarArtwork: LoomHostedLayer, LoomInteractionSnapshotSource {
    let image = ChatPeerAvatarLayer(size: CGSize(width: 36, height: 36))
    var layer: CALayer { image.layer }
    var interactionSnapshot: CGImage? { image.stillImage }

    func update(_ element: Element, size: CGSize, scale: CGFloat, space: CGColorSpace, theme: LoomTheme) {
        image.updateScale(scale)
        image.setSize(size)
    }
}

private final class ChatLoomAvatarVideo: LoomHostedLayer {
    private let surface = MediaPlayerSurface()
    private let player: MediaPlayer
    private let followsFloatingFrame: Bool
    private var playing: Bool?
    let video: TelegramMediaImage.VideoRepresentation
    var layer: CALayer { surface.layer }

    init(video: TelegramMediaImage.VideoRepresentation, context: any AccountContextProtocol, peer: Peer, followsFloatingFrame: Bool) {
        self.video = video
        self.followsFloatingFrame = followsFloatingFrame
        player = ChatLoomAvatar.makeVideoPlayer(video, context: context, peer: peer)
        player.attachPlayerSurface(surface)
    }

    deinit {
        player.pause()
    }

    var playsMedia: Bool { true }

    func setPlayable(_ playing: Bool) {
        guard followsFloatingFrame || self.playing != playing else { return }
        self.playing = playing
        if playing {
            player.play()
        } else {
            player.pause()
        }
    }

    func update(_ element: Element, size: CGSize, scale: CGFloat, space: CGColorSpace, theme: LoomTheme) {
        surface.bounds = CGRect(origin: .zero, size: size)
        if followsFloatingFrame {
            layer.superlayer?.removeAnimation(forKey: "cornerRadius")
        }
    }
}

final class ChatLoomAvatar: NSObject {
    enum Placement {
        case embedded
        case floating
    }

    static func makeVideoPlayer(_ video: TelegramMediaImage.VideoRepresentation, context: any AccountContextProtocol, peer: Peer) -> MediaPlayer {
        let reference: MediaResourceReference
        if let peerReference = PeerReference(peer) {
            reference = .avatar(peer: peerReference, resource: video.resource)
        } else {
            reference = .standalone(resource: video.resource)
        }
        let player = MediaPlayer(postbox: context.account.postbox, userLocation: .peer(peer.id), userContentType: .avatar, reference: reference,
                                 streamable: true, video: true, preferSoftwareDecoding: false, enableSound: false, fetchAutomatically: true)
        player.actionAtEnd = .loop(nil)
        if let seekTo = video.startTimestamp {
            player.seek(timestamp: seekTo)
        }
        return player
    }

    static let document = try? LoomScreenSource.bundled(id: "chat.preview.row", bundle: .module).bundledDocument()
    let view: LoomView
    private let artwork = ChatLoomAvatarArtwork()
    private var loadingToken = 0
    private var storyRequest: Disposable?
    private var video: ChatLoomAvatarVideo?
    private var videoPeer: Peer?
    private weak var videoAccount: Account?
    private let photoRequest = MetaDisposable()
    private var photoGeneration = 0
    private let menuBinding = ChatAvatarMenuBinding()
    private var menu: (() -> LoomMenuHost?)?
    private var pressEvent: NSEvent?
    fileprivate private(set) weak var item: (any ChatFloatingAvatarRow)?
    private let placement: Placement
    private var floatingStoryStats: PeerStoryStats?
    private weak var floatingStoryTheme: TelegramPresentationTheme?

    init(_ document: Document, placement: Placement = .embedded) {
        self.placement = placement
        var context = LoomUIContext(theme: theme.colors.isDark ? .dark : .light, localize: _NSLocalizedString)
        context.format = { key, args in
            guard key == "VoiceOver.Common.PhotoOf", let name = args.first?.asString else { return nil }
            return L.voiceOver.commonPhotoOf(name)
        }
        view = LoomView(document: document, context: context, frame: .zero, trust: .app, rendersInitially: false)
        super.init()
        view.acceptsFocus = false
        view.backgroundToken = "clear"
        view.scalesHostLayerOnPress = true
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
                self.view.handle("beginAvatarStoryLoad", [.int(self.loadingToken), .double(CACurrentMediaTime()), .bool(true)])
            }
        }
        view.onEmit = { [weak self] event, arguments in
            guard let self, let item = self.item else { return }
            switch event {
            case "avatarPressed":
                self.view.handle("activateAvatar", [.bool(item.chatInteraction.presentation.isSelecting)])
            case "avatarPress":
                self.pressEvent = arguments.first?.isTruthy == true ? Platform.current.input.nativeEvent : nil
            case "selectMessage":
                item.chatInteraction.toggleUnderMouseMessage()
            case "openAuthor":
                item.openInfo()
            case "openStories":
                if let messageId = item.message?.id, let peer = item.peer {
                    item.chatInteraction.openChatPeerStories(messageId, peer.id) { [weak self] in self?.showStoryProgress($0) }
                }
            case "avatarMenu":
                if let event = self.view.menuEvent, event.clickCount == 1, let menu = self.menu?() {
                    self.view.showMenu(menu, event: event)
                }
            case "avatarHold":
                if let event = self.pressEvent, event.type == .leftMouseDown, event.window === self.view.window, let menu = self.menu?() {
                    self.view.showMenu(menu, event: event)
                }
            default:
                break
            }
        }
    }

    deinit {
        storyRequest?.dispose()
        photoRequest.dispose()
    }

    var storyControl: NSView? {
        if view.hasPendingUpdate { view.updateNow() }
        return view.interactionView(id: "preview-avatar-image")
    }

    func update(_ item: any ChatFloatingAvatarRow, peer: Peer, videoEnabled: Bool? = nil) {
        if placement == .embedded, self.item !== item {
            view.runtime.handle("endAvatarStoryLoad", [.int(loadingToken)])
        }
        self.item = item
        pressEvent = nil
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
        let messagePeer = item.message?.id.peerId
        let stats = item.entry.additionalData.authorStoryStats
        view.runtime.handle("showAvatar", [.record([
            "title": .string(peer.displayTitle), "tooltip": item.nameHide.map(Value.string) ?? .null, "menu": .bool(hasMenu),
            "storyStats": .bool(stats != nil), "storyCount": .int(stats?.totalCount ?? 0), "storyUnseen": .int(stats?.unseenCount ?? 0),
            "storyClose": .bool(stats?.hasUnseenCloseFriends == true), "storyLive": .bool(stats?.hasLiveItems == true),
            "storyMonochrome": .bool(theme.colors.parent.isMonochrome), "ownPeer": .bool(peer.id == item.context.peerId),
            "hasMessage": .bool(messagePeer != nil),
            "groupMessage": .bool(messagePeer?.namespace == Namespaces.Peer.CloudChannel || messagePeer?.namespace == Namespaces.Peer.CloudGroup),
        ]), .bool(placement == .floating)])
        let nextStats = stats != nil && view.runtime.value(of: "avatarRingPending")?.isTruthy == true ? stats : nil
        var geometryChanged = false
        if placement == .floating {
            geometryChanged = floatingStoryStats != nextStats || (nextStats != nil && floatingStoryTheme !== theme)
            if geometryChanged {
                floatingStoryStats = nextStats
                floatingStoryTheme = nextStats != nil ? theme : nil
            }
        }
        let enabled: Bool
        if let videoEnabled {
            enabled = videoEnabled
        } else {
            let flags: Value = .record([
                "premium": .bool(peer.isPremium), "video": .bool(peer.hasVideo),
                "animationsLite": .bool(TelegramUtilsHooks.shared.isLite(.animations))
            ])
            enabled = view.runtime.handle("deriveAvatarVideo", [flags]) && view.runtime.value(of: "avatarCanPlayVideo")?.isTruthy == true
        }
        updateVideo(context: context, peer: peer, enabled: enabled, geometryChanged: geometryChanged)
    }

    private func showStoryProgress(_ signal: Signal<Never, NoError>) {
        loadingToken &+= 1
        let token = loadingToken
        storyRequest?.dispose()
        view.handle("beginAvatarStoryLoad", [.int(token), .double(CACurrentMediaTime())])
        let finish: () -> Void = { [weak self] in
            self?.view.handle("endAvatarStoryLoad", [.int(token)])
        }
        let request = (signal |> deliverOnMainQueue).start(completed: finish)
        storyRequest = request
        SetOpenStoryDisposable(ActionDisposable {
            request.dispose()
            if Queue.mainQueue().isCurrent() {
                finish()
            } else {
                Queue.mainQueue().async(finish)
            }
        })
    }

    private func updateVideo(context: any AccountContextProtocol, peer: Peer, enabled: Bool, geometryChanged: Bool) {
        guard enabled else {
            let hadSubscription = videoPeer != nil
            if hadSubscription {
                photoGeneration &+= 1
                photoRequest.set(nil)
                videoPeer = nil
                videoAccount = nil
            }
            if hadSubscription || geometryChanged {
                setVideo(nil)
            }
            return
        }
        if videoAccount === context.account, videoPeer?.isEqual(peer) == true {
            if geometryChanged { setVideo(video, animated: true) }
            return
        }
        photoGeneration &+= 1
        let generation = photoGeneration
        if videoAccount !== context.account || (placement == .embedded && videoPeer?.id != peer.id) {
            if video != nil { setVideo(nil, animated: false) }
        }
        videoPeer = peer
        videoAccount = context.account
        var first = true
        photoRequest.set((peerPhotos(context: context, peerId: peer.id) |> deliverOnMainQueue).start(next: { [weak self] photos in
            guard let self, self.photoGeneration == generation else { return }
            let animated = !first
            first = false
            guard let representation = photos.first?.image.videoRepresentations.first else {
                self.setVideo(nil, animated: animated)
                return
            }
            if self.video?.video.resource.id != representation.resource.id {
                let video = ChatLoomAvatarVideo(video: representation, context: context, peer: peer, followsFloatingFrame: self.placement == .floating)
                self.setVideo(video, animated: animated)
            } else if self.placement == .floating {
                self.setVideo(self.video, animated: animated)
            }
        }))
    }

    private func setVideo(_ next: ChatLoomAvatarVideo?, animated: Bool? = nil) {
        let replaced = video !== next
        guard replaced || placement == .floating else { return }
        if replaced {
            video?.setPlayable(false)
            video?.layer.removeFromSuperlayer()
            video = next
        }
        let source = next.map { Value.string($0.video.resource.id.stringRepresentation) } ?? .null
        if placement == .floating {
            let motion = animated.map(Value.bool) ?? .null
            view.runtime.handle("prepareFloatingAvatarVideo", [source, motion, .bool(replaced)])
            if view.runtime.value(of: "avatarVideoNeedsPreparation")?.isTruthy == true {
                view.updateNow()
            }
            view.handle("layoutFloatingAvatarVideo", [source, motion])
        } else {
            view.handle("showAvatarVideo", [source])
        }
    }
}

final class ChatLoomInlineAvatarControl: LoomNativeControl {
    private let avatar: ChatLoomAvatar
    private weak var owner: ChatLoomDrawnRows?
    private let key: Int

    init?(item: any ChatFloatingAvatarRow, owner: ChatLoomDrawnRows, key: Int, size: CGSize) {
        guard let peer = item.peer, let document = ChatLoomAvatar.document else { return nil }
        self.owner = owner
        self.key = key
        avatar = ChatLoomAvatar(document)
        avatar.view.setFrameSize(size)
        avatar.update(item, peer: peer)
        avatar.view.updateNow()
    }

    var view: NSView { avatar.view }

    func update(_ element: Element, theme: LoomTheme, animated: Bool) {
        guard let current = owner?.rowItem?(key) as? any ChatFloatingAvatarRow,
              current !== avatar.item, let peer = current.peer else { return }
        avatar.update(current, peer: peer)
        avatar.view.updateNow()
    }
}
