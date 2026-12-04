import CoreMedia
import Cocoa
import HostedRows
import TGUIKit
import TelegramCore
import TelegramMedia
import Postbox
import SwiftSignalKit
import AudioPlayerCore
import ChatModeTypes
import ChatHistoryModel
import TelegramContext
import TelegramMediaUtils
import TelegramTheme
import InputDataUI
import LoomCore

public class InstantVideoPIP: ViewController, APDelegate {
    private var controller:APController
    private var context: any AccountContextProtocol
    private weak var loomHistory: ChatLoomHistoryModel?

    private var tableView: ChatHistoryViewport? {
        loomHistory
    }
    private var listener:TableScrollListener!
    private var navigationListener: WeakReference<ViewController>!
    private weak var listenerNavigation: MajorNavigationController?
    
    private let dataDisposable = MetaDisposable()
    
    private var currentMessage:Message? = nil
    private var scrollTime: TimeInterval = CFAbsoluteTimeGetCurrent()
    private var isShown:Bool = false
    private var __window: Window
    private var presentationGeneration: UInt64 = 0
    private var displayedMessageId: MessageId?
    private var displayedResourceId: MediaResourceId?
    
    private let video = GIFPlayerView()
    private var page: LoomScreenController?
    private var ring: Value = InstantVideoPIPLoomLibrary.ring(nil)
    private var ringUpdate: ((Value) -> Void)?
    private var dragStart: NSPoint?

    private var timebase: CMTimebase? = nil {
        didSet {
            if oldValue !== timebase {
                video.reset(with: timebase)
            }
        }
    }
    
    public init(_ controller:APController, context: any AccountContextProtocol, window:Window) {
        self.controller = controller
        self.context = context
        self.__window = window
        super.init()
        listener = TableScrollListener({ [weak self] _ in
            self?.updateScrolled()
        })
        controller.add(listener: self)
        navigationListener = WeakReference(value: self)
        let navigation = context.bindings.rootNavigation()
        listenerNavigation = navigation
        navigation.add(listener: navigationListener)
    }
    
    public override var window:Window? {
        return __window
    }
    
    private func loadPage() -> LoomScreenController? {
        if let page {
            return page
        }
        guard let page = InstantVideoPIPLoomLibrary.page(
            context: context,
            video: video,
            ring: { [weak self] update in
                guard let self else { return {} }
                self.ringUpdate = update
                update(self.ring)
                return { [weak self] in self?.ringUpdate = nil }
            },
            place: { [weak self] point, animated in
                self?.page?.view._change(pos: point, animated: animated)
            },
            slideOut: { [weak self] point, animated in
                self?.slideOut(to: point, animated: animated)
            },
            fade: { [weak self] opacity, animated in
                self?.page?.view._change(opacity: opacity, animated: animated)
            },
            playOrPause: { [weak self] in
                _ = self?.controller.playOrPause()
            },
            stop: { [weak self] in
                self?.controller.complete()
            }
        ) else {
            return nil
        }
        page.isEmbeddedPage = true
        page.view.frame = NSMakeRect(0, 0, 200, 200)
        page.view.autoresizingMask = [.maxYMargin, .minXMargin]
        self.page = page
        return page
    }

    private var contentSize: (Value, Value) {
        let size = window?.contentView?.frame.size ?? .zero
        return (.double(Double(size.width)), .double(Double(size.height)))
    }
    
    public override func navigationWillChangeController() {
        if let controller = listenerNavigation?.controller as? ChatControllerKind {
            updateHistory(controller.genericView.history, context: context, controller: self.controller)
        } else {
            updateHistory(nil, context: context, controller: self.controller)
        }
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
            if let view = item.view {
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
        guard tableView?.isAnimateScrolling != true else { return }
        guard let currentMessage else {
            hide()
            return
        }
        if tableView.map({ Self.shouldShow(for: currentMessage.id, in: $0) }) ?? true {
            showIfNeeded(animated: !isShown)
        } else if isShown {
            hide()
        }
    }

    deinit {
        tableView?.removeScroll(listener: listener)
        controller.remove(listener: self)
        listenerNavigation?.remove(listener: navigationListener)
        window?.removeAllHandlers(for: self)
        video.set(data: nil)
        video.clear()
        page?.view.removeFromSuperview()
        dataDisposable.dispose()
    }

    func showIfNeeded(animated: Bool = true) {
        guard let message = currentMessage, let media = message.anyMedia as? TelegramMediaFile, let contentView = window?.contentView, let page = loadPage() else {
            return
        }
        let wasShown = isShown
        isShown = true
        video.animatesAlphaOnFirstTransition = false
        if !wasShown || displayedMessageId != message.id || displayedResourceId != media.resource.id {
            presentationGeneration &+= 1
            displayedMessageId = message.id
            displayedResourceId = media.resource.id
            let generation = presentationGeneration
            video.set(data: nil)
            let signal:Signal<ImageDataTransformation, NoError> = chatMessageVideo(account: context.account, fileReference: FileMediaReference.message(message: MessageReference(message), media: media), scale: contentView.backingScaleFactor)

            let resource = FileMediaReference.message(message: MessageReference(message), media: media)

            let data: Signal<AVGifData?, NoError> = context.account.postbox.mediaBox.resourceData(resource.media.resource) |> map { resource in
                if resource.complete {
                    return AVGifData.dataFrom(resource.storagePath)
                } else if let resource = media.resource as? LocalFileReferenceMediaResource {
                    return AVGifData.dataFrom(resource.localFilePath)
                } else {
                    return nil
                }
            } |> deliverOnMainQueue

            video.setSignal(signal)

            dataDisposable.set(data.start(next: { [weak self] data in
                guard let self, self.isShown, self.presentationGeneration == generation else {
                    return
                }
                self.video.set(data: data, timebase: self.timebase)
            }))
        }

        var placed = true
        if page.view.superview == nil {
            contentView.addSubview(page.view)
            placed = page.view.frame.minX != 0
        }
        guard !wasShown else {
            return
        }
        let (width, height) = contentSize
        page.handle("show", [width, height, .bool(placed), .bool(animated)])

        window?.set(mouseHandler: { [weak self] _ -> KeyHandlerResult in
            guard let self, self.dragStart != nil, let page = self.page else {
                return .rejected
            }
            self.dragStart = nil
            let (width, height) = self.contentSize
            page.handle("pointerUp", [.double(Double(page.view.frame.minX)), .double(Double(page.view.frame.minY)), width, height])
            return .invoked
        }, with: self, for: .leftMouseUp, priority: .high)

        window?.set(mouseHandler: { [weak self] _ -> KeyHandlerResult in
            guard let self, let page = self.page, page.view.superview != nil, page.view._mouseInside() else {
                return .rejected
            }
            self.dragStart = self.window?.mouseLocationOutsideOfEventStream
            page.handle("pointerDown", [.double(Double(page.view.frame.minX)), .double(Double(page.view.frame.minY))])
            return .invoked
        }, with: self, for: .leftMouseDown, priority: .high)

        window?.set(mouseHandler: { [weak self] _ -> KeyHandlerResult in
            guard let self, let start = self.dragStart, let current = self.window?.mouseLocationOutsideOfEventStream, let page = self.page else {
                return .rejected
            }
            let (width, height) = self.contentSize
            page.handle("pointerDrag", [.double(Double(current.x - start.x)), .double(Double(current.y - start.y)), width, height])
            return .invoked
        }, with: self, for: .leftMouseDragged, priority: .high)
    }

    public func hide(_ animated:Bool = true) {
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
            guard let self, !self.isShown, self.presentationGeneration == generation else {
                return
            }
            self.video.set(data: nil)
            self.video.clear()
            view?.removeFromSuperview()
        })
    }

    func updateHistory(_ history: ChatHistoryViewport?, context: any AccountContextProtocol, controller: APController) {
        let navigation = self.context === context ? listenerNavigation : context.bindings.rootNavigation()
        if controller !== self.controller || context.window !== __window {
            hide(false)
            self.currentMessage = nil
            self.timebase = nil
        }
        if listenerNavigation !== navigation {
            listenerNavigation?.remove(listener: navigationListener)
            listenerNavigation = navigation
            navigation?.add(listener: navigationListener)
        }
        self.tableView?.removeScroll(listener: listener)
        self.loomHistory = history as? ChatLoomHistoryModel
        self.context = context
        self.__window = context.window
        self.tableView?.addScroll(listener: listener)
        if controller !== self.controller {
            self.controller.remove(listener: self)
            self.controller = controller
            controller.add(listener: self)
        }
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
    
    
    
    public func songDidChanged(song:APSongItem, for controller:APController, animated: Bool) {
        guard controller === self.controller, controller.currentSong?.stableId == song.stableId else {
            return
        }
        var msg:Message? = nil
        switch song.entry {
        case let .song(message):
            if let md = (message.anyMedia as? TelegramMediaFile), md.isInstantVideo, song.state != .stoped {
                msg = message
            }
        default:
            break
        }
        
        if let msg = msg {
            if let currentMessage = currentMessage, !isShown && currentMessage.id != msg.id, CFAbsoluteTimeGetCurrent() - scrollTime > 1.0 {
                if let item = tableView?.item(stableId: msg.chatStableId) {
                    tableView?.scroll(to: .center(id: item.stableId, innerId: nil, animated: true, focus: .init(focus: false), inset: 0))
                }
            }
            
            currentMessage = msg
//            genericView.reset(with: controller.timebase, false)
            
        } else {
            currentMessage = nil
            self.timebase = nil
        }
        updateScrolled()
    }
    public func songDidChangedState(song: APSongItem, for controller: APController, animated: Bool) {
        guard controller === self.controller, song.stableId == currentMessage?.chatStableId else {
            return
        }
        ring = InstantVideoPIPLoomLibrary.ring(song.state)
        ringUpdate?(ring)
    }
    public func songDidStartPlaying(song:APSongItem, for controller:APController, animated: Bool) {
        
    }
    public func songDidStopPlaying(song:APSongItem, for controller:APController, animated: Bool) {
        if song.stableId == currentMessage?.chatStableId {
            //self.timebase = nil
        }
    }
    public func playerDidChangedTimebase(song:APSongItem, for controller:APController, animated: Bool) {
        guard controller === self.controller else {
            return
        }
        if song.stableId == currentMessage?.chatStableId {
            self.timebase = controller.timebase
        }
    }

    public func audioDidCompleteQueue(for controller:APController, animated: Bool) {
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
        pip.updateHistory(history, context: context, controller: controller)
    }
}
