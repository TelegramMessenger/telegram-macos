import HostedRows
import Foundation; import PlatformServices; import FoundationUtils; import Colors
import TelegramCore
import TelegramMedia
import SwiftSignalKit
import ChatModeTypes
import ChatHistoryModel
import TelegramContext
import TelegramTheme
import InputDataUI
import LoomCore
import LoomUI
final class InstantVideoPIP: APDelegate {
    private let controller: APController
    private var context: any AccountContextProtocol
    private weak var loomHistory: ChatLoomHistoryModel?
    private var listener:TableScrollListener!
    private var navigationObserver: Disposable?
    private weak var listenerNavigation: LoomNavigationHost?
    
    private let dataDisposable = MetaDisposable()
    
    private var currentMessage: EngineMessage? = nil
    private var scrollTime: TimeInterval = Date.timeIntervalSinceReferenceDate
    private var isShown:Bool = false
    private lazy var window = Optional(context.window)
    private var presentationGeneration: UInt64 = 0
    private var displayedMessageId: EngineMessage.Id?
    private var displayedResourceId: String?
    
    private var video = GIFPlayer()
    private var mirror: GIFPlayerMirror?
    private var page: LoomScreenController?
    private var playback: APState?
    private var displayedProtected: Bool?
    private var cachedDataByPeer: [EnginePeer.Id: CachedUserData] = [:]
    private let cachedDataDisposable = MetaDisposable()

    private var clock: AnyObject?

    private func follow(_ source: APController?) {
        let timebase = source?.timebase
        guard timebase !== clock else { return }
        clock = timebase
        video.reset(with: timebase)
    }
    
    init(_ controller:APController, context: any AccountContextProtocol) {
        self.controller = controller
        self.context = context
        listener = TableScrollListener({ [weak self] _ in
            self?.updateScrolled()
        })
        controller.add(listener: self)
        observe(navigation: context.bindings.rootNavigation())
    }

    private func observe(navigation: LoomNavigationHost?) {
        navigationObserver?.dispose()
        listenerNavigation = navigation
        navigationObserver = navigation?.controllerChanges.start(next: { [weak self] in
            self?.navigationDidChangeController()
        })
    }
    
    private static func playbackRecord(_ state: APState?) -> Value {
        switch state {
        case let .playing(_, _, progress)?:
            return .record(["phase": .string("playing"), "progress": .double(progress)])
        case let .paused(_, _, progress)?:
            return .record(["phase": .string("paused"), "progress": .double(progress)])
        case let .fetching(progress)?:
            return .record(["phase": .string("fetching"), "progress": .double(Double(progress))])
        case .waiting?:
            return .record(["phase": .string("waiting")])
        case .stoped?:
            return .record(["phase": .string("stopped")])
        case nil:
            return .null
        }
    }

    func loadPage() -> LoomScreenController? {
        guard page == nil, let page = LoomScreens.controller("chat.instant_video_pip", context: context,
            state: ["ring": Self.playbackRecord(playback)]) as? LoomScreenController else { return self.page }
        page.onEvent = { [weak self, weak page] name, _ in
            guard page?.trust == .app else { return }
            switch name {
            case "left": self?.left()
            case "playOrPause": DispatchQueue.main.async { [weak self] in _ = self?.controller.playOrPause() }
            case "stop": DispatchQueue.main.async { [weak self] in self?.controller.complete() }
            default: break
            }
        }
        page.isEmbeddedPage = true
        if let view = page.view as? LoomHostView { (view.autoresizingMask, view.isEventLess) = ([.width, .height], true) }
        page.loomView?.passesThroughUnpainted = true
        page.loomView?.hostedLayerFilter = { $0.style.image.hasPrefix("videoPip:") }
        page.loomView?.hostedLayers = { [weak self] element in
            if element.style.image.hasSuffix(":mirror") { return self?.mirror }
            return self?.video
        }
        self.page = page
        return page
    }

    private func navigationDidChangeController() {
        let controller = (listenerNavigation?.controller as? LoomScreenController)?.pageSession as? ChatInterfaceController
        updateHistory(controller?.chatHistory, context: context)
    }
    
    
    static func shouldShow(for messageId: EngineMessage.Id, in history: ChatHistoryViewport,
                           messageRow: (HostedRowItem) -> (id: EngineMessage.Id, transcription: TranscribeAudioState?, drawsRoundVideo: Bool)? = { item in
        guard let item = item as? ChatHistoryMessageRow,
              case let .message(message)? = item.stableId.base as? ChatHistoryEntryId else { return nil }
        return (message.id, item.entry.additionalData.transribeState, (item as? ChatCompactMediaAudioItem)?.kind == .round)
    }) -> Bool {
        var shouldShow = true
        history.enumerateVisibleItems(with: { item in
            guard let row = messageRow(item), row.id == messageId else { return true }
            switch row.transcription {
            case nil, .collapsed?: break
            case .loading?, .revealed?: return true
            }
            shouldShow = !row.drawsRoundVideo || item.height <= 0 || history.visibleRect(of: item).height != item.height
            return shouldShow
        })
        return shouldShow
    }

    private func updateScrolled() {
        scrollTime = Date.timeIntervalSinceReferenceDate
        guard loomHistory?.isAnimateScrolling != true else { return }
        guard let currentMessage else {
            hide()
            return
        }
        if loomHistory.map({ Self.shouldShow(for: currentMessage.id, in: $0) }) ?? true {
            showIfNeeded(animated: !isShown)
        } else if isShown {
            hide()
        }
    }

    deinit {
        loomHistory?.removeScroll(listener: listener)
        controller.remove(listener: self)
        navigationObserver?.dispose()
        cachedDataDisposable.dispose()
        video.set(data: nil)
        video.clear()
        page?.view.removeFromSuperview()
        dataDisposable.dispose()
    }

    static func isProtected(_ message: EngineMessage, cachedData: CachedUserData?) -> Bool {
        message.id.peerId.isSecretChat || message._asMessage().containsSecretMedia || message._asMessage().isCopyProtected(cachedData: cachedData)
    }

    private func observeCachedData(for message: EngineMessage) {
        let peerId = message.id.peerId
        guard peerId.namespace == Namespaces.Peer.CloudUser else {
            cachedDataDisposable.set(nil)
            return
        }
        cachedDataDisposable.set((context.engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.CachedData(id: peerId)) |> deliverOnMainQueue).start(next: { [weak self] data in
            guard let self else { return }
            let userData = data as? CachedUserData
            self.cachedDataByPeer[peerId] = userData
            guard self.isShown, self.currentMessage?.id == message.id else { return }
            let protected = Self.isProtected(message, cachedData: userData)
            if self.displayedProtected != protected {
                self.showIfNeeded(animated: false)
            }
        }))
    }

    func showIfNeeded(animated: Bool = true) {
        guard let message = currentMessage, let media = message._asMessage().anyMedia as? TelegramMediaFile, let window, let content = window.contentHost else { return }
        guard let page = loadPage() else { return }
        let wasShown = isShown
        isShown = true
        let protected = Self.isProtected(message, cachedData: cachedDataByPeer[message.id.peerId])
        if !wasShown || displayedMessageId != message.id || displayedResourceId != media.resource.id.stringRepresentation || displayedProtected != protected {
            presentationGeneration &+= 1
            displayedMessageId = message.id
            displayedResourceId = media.resource.id.stringRepresentation
            displayedProtected = protected
            let generation = presentationGeneration
            video.set(data: nil)
            let layout = media.videoMessageLayout
            mirror = (layout?.aspect ?? 1) > 1 ? GIFPlayerMirror(protected: protected) : nil
            let surface = GIFPlayerSurface(mirror: mirror, ticks: layout?.events.map(\.pts) ?? []) { [weak self] index in
                guard let self, self.presentationGeneration == generation else { return }
                self.page?.handle("videoIndex", [.int(index)])
            }
            video = GIFPlayer(surface: surface, protected: protected)
            page.handle("videoChanged", [.string("videoPip:\(generation)"), ChatLoomDrawnAudio.videoLayoutFacts(media)])
            let resource = FileMediaReference.message(message: MessageReference(message._asMessage()), media: media)
            let signal: Signal<ImageDataTransformation, NoError> = chatMessageVideo(account: context.account, fileReference: resource, scale: window.backingScaleFactor)

            let data: Signal<AVGifData?, NoError> = context.engine.resources.data(resource: EngineMediaResource(media.resource)) |> map { resource in
                return videoData(for: media, resource: resource)
            } |> deliverOnMainQueue

            video.thumbnailLayer.display(signal, arguments: TransformImageArguments(corners: LoomImageOptions(), imageSize: content.bounds.size, boundingSize: content.bounds.size))

            dataDisposable.set(data.start(next: { [weak self] data in
                guard let self, self.isShown, self.presentationGeneration == generation else { return }
                self.video.set(data: data, timebase: self.clock == nil ? nil : self.controller.timebase)
            }))
        }

        if page.view.superview == nil {
            page.view.frame = content.bounds
            content.attachSlot(page.view, below: nil)
            page.loomView?.updateNow()
        }
        if !wasShown { page.handle("show", [.bool(animated)]) }
    }

    func hide(_ animated:Bool = true) {
        isShown = false
        presentationGeneration &+= 1
        displayedMessageId = nil
        displayedResourceId = nil
        dataDisposable.set(nil)
        if let page, page.view.superview != nil, window?.contentHost != nil {
            page.handle("hide", [.bool(animated)])
        } else {
            video.set(data: nil)
            video.clear()
        }
    }

    private func left() {
        guard !isShown else { return }
        video.set(data: nil)
        video.clear()
        page?.view.removeFromSuperview()
    }

    private func updateHistory(_ history: ChatHistoryViewport?, context: any AccountContextProtocol) {
        let navigation = self.context === context ? listenerNavigation : context.bindings.rootNavigation()
        if context.window !== window {
            hide(false)
            self.currentMessage = nil
            follow(nil)
        }
        if listenerNavigation !== navigation {
            observe(navigation: navigation)
        }
        self.loomHistory?.removeScroll(listener: listener)
        self.loomHistory = history
        self.context = context
        self.window = context.window
        self.loomHistory?.addScroll(listener: listener)
        if let song = controller.currentSong {
            songDidChanged(song: song, for: controller, animated: false)
            playerDidChangedTimebase(song: song, for: controller, animated: false)
            songDidChangedState(song: song, for: controller, animated: false)
        } else {
            currentMessage = nil
            follow(nil)
            updateScrolled()
        }
    }
    
    
    
    func songDidChanged(song:APSongItem, for controller:APController, animated: Bool) {
        guard controller === self.controller, controller.currentSong?.stableId == song.stableId else {
            return
        }
        var msg: EngineMessage? = nil
        if case let .song(message) = song.entry, let md = message.anyMedia as? TelegramMediaFile, md.isInstantVideo, song.state != .stoped {
            msg = EngineMessage(message)
        }
        
        if let msg = msg {
            if let currentMessage = currentMessage, !isShown && currentMessage.id != msg.id, Date.timeIntervalSinceReferenceDate - scrollTime > 1.0 {
                if let item = loomHistory?.item(stableId: msg._asMessage().chatStableId) {
                    loomHistory?.scroll(to: .center(id: item.stableId, innerId: nil, animated: true, focus: .init(focus: false), inset: 0))
                }
            }
            
            currentMessage = msg
            observeCachedData(for: msg)
        } else {
            currentMessage = nil
            cachedDataDisposable.set(nil)
            follow(nil)
        }
        updateScrolled()
    }
    func songDidChangedState(song: APSongItem, for controller: APController, animated: Bool) {
        guard controller === self.controller, let currentMessage, song.entry.isEqual(to: currentMessage._asMessage()) else {
            return
        }
        playback = song.state
        page?.handle("playback", [Self.playbackRecord(playback)])
    }
    func songDidStopPlaying(song:APSongItem, for controller:APController, animated: Bool) {
    }
    func playerDidChangedTimebase(song:APSongItem, for controller:APController, animated: Bool) {
        guard controller === self.controller else {
            return
        }
        if let currentMessage, song.entry.isEqual(to: currentMessage._asMessage()) {
            follow(controller)
        }
    }

    func audioDidCompleteQueue(for controller:APController, animated: Bool) {
        guard controller === self.controller else {
            return
        }
        currentMessage = nil
        follow(nil)
        hide(animated)
        if InstantVideoPIP.loomPip === self {
            InstantVideoPIP.loomPip = nil
        }
    }

    private static var loomPip: InstantVideoPIP?

    static func attach(controller: APController, context: any AccountContextProtocol, history: ChatHistoryViewport, peerId: EnginePeer.Id? = nil, cachedData: CachedUserData? = nil) {
        if let current = loomPip, current.controller !== controller {
            current.hide(false)
            loomPip = nil
        }
        let pip = loomPip ?? InstantVideoPIP(controller, context: context)
        loomPip = pip
        if let peerId, let cachedData {
            pip.cachedDataByPeer[peerId] = cachedData
        }
        pip.updateHistory(history, context: context)
    }
}
