import InputDataUI
import Localization
import LoomApp
import LoomUI
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramMedia
import TelegramTheme
import TelegramUtils
import PlatformServices; import FoundationUtils

private final class ChatLoomAvatarArtwork: LoomHostedArtwork, LoomInteractionSnapshotSource {
    private let layer = SimpleLayer()
    private let disposable = MetaDisposable()
    private var source: (Account, EnginePeer, EngineRawMessage?)?
    private var scale = System.backingScale
    private(set) var interactionSnapshot: LoomPixelImage?

    init() {
        super.init(layer, playsMedia: false)
        layer.bounds = CGRect(x: 0, y: 0, width: 36, height: 36)
        layer.contentsScale = scale
        layer.contentsGravity = .resizeAspectFill
    }
    deinit { disposable.dispose() }

    override func arrange(_ slot: LoomMediaSlot, size: CGSize, scale: CGFloat, theme: LoomTheme) {
        let next = max(1, scale)
        let resized = size.width > 0 && size.height > 0 && layer.bounds.size != size
        guard resized || self.scale != next else { return }
        if resized { layer.bounds = CGRect(origin: .zero, size: size) }
        if self.scale != next {
            self.scale = next
            layer.contentsScale = next
        }
        reload()
    }

    func setPeer(account: Account, peer: EnginePeer, message: EngineRawMessage?) {
        source = (account, peer, message)
        reload()
    }

    private func reload() {
        guard let (account, peer, message) = source else { return }
        let size = layer.bounds.size
        guard size.width > 0, size.height > 0 else { return }
        let raw = peer._asPeer()
        let rep = raw.smallProfileImage, letters = peerDisplayLetters(raw)
        if let cached = cachedPeerAvatarImage(peer: raw, representation: rep, displayLetters: letters, displayDimensions: size, scale: scale, font: .avatar(.title)) {
            disposable.set(nil)
            interactionSnapshot = cached
            layer.contents = cached
            return
        }
        let photo = PeerPhoto.peer(raw, rep, peer.namePeerColor, letters, message, nil)
        disposable.set((peerAvatarImage(account: account, photo: photo, displayDimensions: size, scale: scale, font: .avatar(.title), synchronousLoad: false) |> deliverOnMainQueue).start(next: { [weak self] image, _ in
            self?.interactionSnapshot = image
            self?.layer.contents = image
        }))
    }
}

enum ChatLoomAvatarVideo {
    static let prefix = "layer:sender:"
    static func make(_ source: String, row: (Int) -> (any ChatFloatingAvatarRow)?) -> LoomMediaPlayerLayer? {
        guard source.hasPrefix(prefix), let key = Int(source.dropFirst(prefix.count).prefix { $0 != ":" }),
              let item = row(key), let peer = item.peer else { return nil }
        return LoomMediaPlayerLayer(context: item.chatInteraction.interactionContext, peer: peer)
    }
}

final class ChatLoomAvatar {
    static let document = try? LoomScreenSource.bundled(id: "chat.preview.row", bundle: .module).bundledDocument()
    private var page: LoomApplicationPage!
    var view: any LoomPageView { page.platformView }
    private let artwork = ChatLoomAvatarArtwork()
    private var loadingToken = 0
    private var storyRequest: Disposable?
    private var video: LoomMediaPlayerLayer?
    private var videoPeer: EnginePeer?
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
        page = LoomApplicationPage(id: "chat.preview.row", document: document, context: context, initialState: [:], frame: .zero, layers: { [weak self] element in
            element.image == "layer:avatar" ? self?.artwork : self?.video
        }, trust: .app)
        page.startSources()
        view.onWindowChange = { [weak self] change in
            guard let self, case let .attachment(window) = change else { return }
            if window != nil, self.loadingToken != 0 {
                self.page.handle("beginAvatarStoryLoad", [.int(self.loadingToken), .double(PlatformClock.now), .bool(true)])
            }
        }
        page.onEvent = { [weak self] event, arguments in
            guard let self, let item = self.item else { return }
            switch event {
            case "avatarPressed":
                self.page.handle("activateAvatar", [.bool(item.chatInteraction.presentation.isSelecting)])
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

    func update(_ item: any ChatFloatingAvatarRow, peer: EnginePeer) {
        if self.item !== item { view.dispatch("endAvatarStoryLoad", [.int(loadingToken)]) }
        self.item = item
        pressEvent = nil
        if colors !== theme.colors {
            colors = theme.colors
            page.update(context: LoomUIContext(theme: .telegram(colors, nextIcon: nil), localize: _NSLocalizedString), themeOnly: true)
        }
        let context = item.chatInteraction.interactionContext
        artwork.setPeer(account: context.account, peer: peer, message: item.message)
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
        let sender = ChatHistoryPhotos.sender(peer._asPeer(), row: item)
        view.dispatch("showAvatar", [.record(sender)])
        let flags = Value.record(sender.merging(["animationsLite": .bool(isLite(.animations))]))
        let enabled = view.dispatch("deriveAvatarVideo", [flags]) && view.value(of: "avatarCanPlayVideo")?.isTruthy == true
        updateVideo(context: context, peer: peer, enabled: enabled)
    }

    private func showStoryProgress(_ signal: Signal<Never, NoError>) {
        loadingToken &+= 1
        let token = loadingToken
        storyRequest?.dispose()
        page.handle("beginAvatarStoryLoad", [.int(token), .double(PlatformClock.now)])
        let finish: () -> Void = { [weak self] in self?.page.handle("endAvatarStoryLoad", [.int(token)]) }
        let request = (signal |> deliverOnMainQueue).start(completed: finish)
        storyRequest = request
        SetOpenStoryDisposable(ActionDisposable {
            request.dispose()
            Queue.mainQueue().async(finish)
        })
    }

    private func updateVideo(context: any AccountContextProtocol, peer: EnginePeer, enabled: Bool) {
        if !enabled && videoPeer == nil { return }
        if enabled && videoAccount === context.account && videoPeer == peer { return }
        videoAccount = enabled ? context.account : nil
        videoPeer = enabled ? peer : nil
        video = enabled ? LoomMediaPlayerLayer(context: context, peer: peer._asPeer()) : nil
        photoGeneration &+= 1
        page.handle("showAvatarVideo", [video == nil ? .null : .string(String(photoGeneration))])
    }
}
