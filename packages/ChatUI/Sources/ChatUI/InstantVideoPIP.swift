import ChatDrawnRows
import CoreMedia
import HostedRows
import LoomAppKit; import FoundationUtils; import Colors
import TelegramCore
import TelegramMedia
import Postbox
import SwiftSignalKit
import ChatModeTypes
import ChatHistoryModel
import TelegramContext
import TelegramTheme
import InputDataUI
import LoomCore
import LoomUI
final class InstantVideoPIP: NSObject, APDelegate {
    private let controller: APController
    private var context: any AccountContextProtocol
    private weak var loomHistory: ChatLoomHistoryModel?
    private var listener:TableScrollListener!
    private var navigationObserver: Disposable?
    private weak var listenerNavigation: LoomNavigationHost?
    
    private let dataDisposable = MetaDisposable()
    
    private var currentMessage:Message? = nil
    private var scrollTime: TimeInterval = CFAbsoluteTimeGetCurrent()
    private var isShown:Bool = false
    private var __window: Window
    private var presentationGeneration: UInt64 = 0
    private var displayedMessageId: MessageId?
    private var displayedResourceId: MediaResourceId?
    
    private var video = GIFPlayer()
    private var mirror: GIFPlayerMirror?
    private var page: LoomScreenController?
    private var playback: APState?
    private var dragStart: NSPoint?

    private var timebase: CMTimebase? = nil {
        didSet {
            if oldValue !== timebase {
                video.reset(with: timebase)
            }
        }
    }
    
    init(_ controller:APController, context: any AccountContextProtocol, window:Window) {
        self.controller = controller
        self.context = context
        self.__window = window
        super.init()
        listener = TableScrollListener({ [weak self] _ in
            self?.updateScrolled()
        })
        controller.add(listener: self)
        observe(navigation: context.bindings.rootNavigation())
    }

    private var window: Window? { __window }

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

    private func loadPage() -> LoomScreenController? {
        if let page {
            return page
        }
        guard let page = ChatLoomScreens.page("chat.instant_video_pip", context: context, state: ["ring": Self.playbackRecord(playback)]) else { return nil }
        page.onEvent = { [weak self, weak page] name, args in
            guard let self, page?.trust == .app else { return }
            switch name {
            case "place", "slideOut":
                guard args.count == 3, let x = args[0].asFiniteDouble, let y = args[1].asFiniteDouble else { return }
                let point = NSMakePoint(CGFloat(x), CGFloat(y))
                if name == "place" {
                    page?.view._change(pos: point, animated: args[2].isTruthy)
                } else {
                    self.slideOut(to: point, animated: args[2].isTruthy)
                }
            case "fade":
                guard args.count == 2, let opacity = args[0].asFiniteDouble else { return }
                page?.view._change(opacity: CGFloat(opacity), animated: args[1].isTruthy)
            case "playOrPause":
                DispatchQueue.main.async { [weak self] in _ = self?.controller.playOrPause() }
            case "stop":
                DispatchQueue.main.async { [weak self] in self?.controller.complete() }
            default:
                break
            }
        }
        page.isEmbeddedPage = true
        page.view.frame = NSMakeRect(0, 0, 200, 200)
        page.view.autoresizingMask = [.maxYMargin, .minXMargin]
        page.loomView?.hostedLayerFilter = { $0.style.image.hasPrefix("videoPip:") }
        page.loomView?.hostedLayers = { [weak self] element in
            if element.style.image.hasSuffix(":mirror") { return self?.mirror }
            return self?.video
        }
        self.page = page
        return page
    }

    private var contentSize: (Value, Value) {
        let size = window?.contentView?.frame.size ?? .zero
        return (.double(Double(size.width)), .double(Double(size.height)))
    }
    
    private func navigationDidChangeController() {
        let controller = (listenerNavigation?.controller as? LoomScreenController)?.pageSession as? ChatInterfaceController
        updateHistory(controller?.chatHistory, context: context)
    }
    
    
    static func shouldShow(for messageId: MessageId, in history: ChatHistoryViewport,
                           messageRow: (HostedRowItem) -> (id: MessageId, transcription: TranscribeAudioState?, drawsRoundVideo: Bool)? = { item in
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
            let fullyVisible: Bool
            if let view = item.view?.view {
                fullyVisible = view.visibleRect.size == view.frame.size
            } else {
                fullyVisible = row.drawsRoundVideo && item.height > 0 && history.visibleRect(of: item).height == item.height
            }
            if fullyVisible {
                shouldShow = false
            }
            return !fullyVisible
        })
        return shouldShow
    }

    private func updateScrolled() {
        scrollTime = CFAbsoluteTimeGetCurrent()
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
        window?.removeAllHandlers(for: self)
        video.set(data: nil)
        video.clear()
        page?.view.removeFromSuperview()
        dataDisposable.dispose()
    }

    func showIfNeeded(animated: Bool = true) {
        guard let message = currentMessage, let media = message.anyMedia as? TelegramMediaFile, let contentView = window?.contentView, let page = loadPage() else { return }
        let wasShown = isShown
        isShown = true
        if !wasShown || displayedMessageId != message.id || displayedResourceId != media.resource.id {
            presentationGeneration &+= 1
            displayedMessageId = message.id
            displayedResourceId = media.resource.id
            let generation = presentationGeneration
            video.set(data: nil)
            let layout = media.videoMessageLayout
            let protected = message.isCopyProtected() || message.containsSecretMedia
            mirror = (layout?.aspect ?? 1) > 1 ? GIFPlayerMirror(protected: protected) : nil
            let surface = GIFPlayerSurface(mirror: mirror, ticks: layout?.events.map(\.pts) ?? []) { [weak self] index in
                guard let self, self.presentationGeneration == generation else { return }
                self.page?.handle("videoIndex", [.int(index)])
            }
            video = GIFPlayer(surface: surface, protected: protected)
            page.handle("videoChanged", [.string("videoPip:\(generation)"), ChatLoomDrawnAudio.videoLayoutFacts(media)])
            let resource = FileMediaReference.message(message: MessageReference(message), media: media)
            let signal: Signal<ImageDataTransformation, NoError> = chatMessageVideo(account: context.account, fileReference: resource, scale: contentView.backingScaleFactor)

            let data: Signal<AVGifData?, NoError> = context.engine.resources.data(resource: EngineMediaResource(media.resource)) |> map { resource in
                return videoData(for: media, resource: resource)
            } |> deliverOnMainQueue

            video.thumbnailLayer.display(signal, arguments: TransformImageArguments(corners: LoomImageOptions(), imageSize: contentView.bounds.size, boundingSize: contentView.bounds.size))

            dataDisposable.set(data.start(next: { [weak self] data in
                guard let self, self.isShown, self.presentationGeneration == generation else { return }
                self.video.set(data: data, timebase: self.timebase)
            }))
        }

        var placed = true
        if page.view.superview == nil {
            contentView.addSubview(page.view)
            placed = page.view.frame.minX != 0
        }
        guard !wasShown else { return }
        let (width, height) = contentSize
        page.handle("show", [width, height, .bool(placed), .bool(animated)])

        window?.set(mouseHandler: { [weak self] _ -> KeyHandlerResult in
            guard let self, self.dragStart != nil, let page = self.page else { return .rejected }
            self.dragStart = nil
            let (width, height) = self.contentSize
            page.handle("pointerUp", [.double(Double(page.view.frame.minX)), .double(Double(page.view.frame.minY)), width, height])
            return .invoked
        }, with: self, for: .leftMouseUp, priority: .high)

        window?.set(mouseHandler: { [weak self] _ -> KeyHandlerResult in
            guard let self, let page = self.page, page.view.superview != nil, page.view._mouseInside() else { return .rejected }
            self.dragStart = self.window?.mouseLocationOutsideOfEventStream
            page.handle("pointerDown", [.double(Double(page.view.frame.minX)), .double(Double(page.view.frame.minY))])
            return .invoked
        }, with: self, for: .leftMouseDown, priority: .high)

        window?.set(mouseHandler: { [weak self] _ -> KeyHandlerResult in
            guard let self, let start = self.dragStart, let current = self.window?.mouseLocationOutsideOfEventStream, let page = self.page else { return .rejected }
            let (width, height) = self.contentSize
            page.handle("pointerDrag", [.double(Double(current.x - start.x)), .double(Double(current.y - start.y)), width, height])
            return .invoked
        }, with: self, for: .leftMouseDragged, priority: .high)
    }

    func hide(_ animated:Bool = true) {
        isShown = false
        presentationGeneration &+= 1
        displayedMessageId = nil
        displayedResourceId = nil
        dataDisposable.set(nil)
        dragStart = nil
        window?.removeAllHandlers(for: self)
        if let page, page.view.superview != nil, window?.contentView != nil {
            let (width, height) = contentSize
            page.handle("hide", [width, height, .bool(animated)])
        } else {
            video.set(data: nil)
            video.clear()
        }
    }

    private func slideOut(to point: NSPoint, animated: Bool) {
        let generation = presentationGeneration
        guard let view = page?.view else { return }
        view._change(pos: point, animated: animated, completion: { [weak self, weak view] _ in
            guard let self, !self.isShown, self.presentationGeneration == generation else { return }
            self.video.set(data: nil)
            self.video.clear()
            view?.removeFromSuperview()
        })
    }

    private func updateHistory(_ history: ChatHistoryViewport?, context: any AccountContextProtocol) {
        let navigation = self.context === context ? listenerNavigation : context.bindings.rootNavigation()
        if context.window !== __window {
            hide(false)
            self.currentMessage = nil
            self.timebase = nil
        }
        if listenerNavigation !== navigation {
            observe(navigation: navigation)
        }
        self.loomHistory?.removeScroll(listener: listener)
        self.loomHistory = history
        self.context = context
        self.__window = context.window
        self.loomHistory?.addScroll(listener: listener)
        if let song = controller.currentSong {
            songDidChanged(song: song, for: controller, animated: false)
            playerDidChangedTimebase(song: song, for: controller, animated: false)
            songDidChangedState(song: song, for: controller, animated: false)
        } else {
            currentMessage = nil
            timebase = nil
            updateScrolled()
        }
    }
    
    
    
    func songDidChanged(song:APSongItem, for controller:APController, animated: Bool) {
        guard controller === self.controller, controller.currentSong?.stableId == song.stableId else {
            return
        }
        var msg:Message? = nil
        if case let .song(message) = song.entry, let md = message.anyMedia as? TelegramMediaFile, md.isInstantVideo, song.state != .stoped {
            msg = message
        }
        
        if let msg = msg {
            if let currentMessage = currentMessage, !isShown && currentMessage.id != msg.id, CFAbsoluteTimeGetCurrent() - scrollTime > 1.0 {
                if let item = loomHistory?.item(stableId: msg.chatStableId) {
                    loomHistory?.scroll(to: .center(id: item.stableId, innerId: nil, animated: true, focus: .init(focus: false), inset: 0))
                }
            }
            
            currentMessage = msg
        } else {
            currentMessage = nil
            self.timebase = nil
        }
        updateScrolled()
    }
    func songDidChangedState(song: APSongItem, for controller: APController, animated: Bool) {
        guard controller === self.controller, let currentMessage, song.entry.isEqual(to: currentMessage) else {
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
        if let currentMessage, song.entry.isEqual(to: currentMessage) {
            self.timebase = controller.timebase
        }
    }

    func audioDidCompleteQueue(for controller:APController, animated: Bool) {
        guard controller === self.controller else {
            return
        }
        currentMessage = nil
        timebase = nil
        hide(animated)
        if InstantVideoPIP.loomPip === self {
            InstantVideoPIP.loomPip = nil
        }
    }

    private static var loomPip: InstantVideoPIP?

    static func attach(controller: APController, context: any AccountContextProtocol, history: ChatHistoryViewport) {
        if let current = loomPip, current.controller !== controller {
            current.hide(false)
            loomPip = nil
        }
        let pip = loomPip ?? InstantVideoPIP(controller, context: context, window: context.window)
        loomPip = pip
        pip.updateHistory(history, context: context)
    }
}
