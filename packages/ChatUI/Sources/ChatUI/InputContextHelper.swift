import Cocoa
import ChatPermissions
import SwiftSignalKit
import TGUIKit
import Postbox
import TelegramCore
import InputView
import TelegramContext
import TelegramTheme
import TelegramUtils
import TelegramMedia
import TelegramMediaUtils
import TelegramMediaResources
import InAppSettings
import Localization
import ColorPalette
import MessageUtils
import FoundationUtils
import ChatHistoryModel
import InlineMediaGrid
import ShortPeerRow

public enum InputContextClue: Equatable {
    case emoji(String)
    case animated(TelegramMediaFile)
}

public enum InputContextEntry : Comparable, Identifiable {
    case switchPeer(PeerId, ChatContextResultSwitchPeer)
    case webView(botId: PeerId, text: String, url: String)
    case message(Int64, Message, String)
    case peer(Peer, Int, Int64)
    case contextResult(ChatContextResultCollection,ChatContextResult,Int64)
    case contextMediaResult(Int64, ChatContextResultCollection?, InputMediaContextRow, Int64)
    case command(ChatInputCommand, Int64, Int64)
    case sticker(InputMediaStickersRow, Int64)
    case emoji([String], [TelegramMediaFile], InputContextClue?, Bool, Int32)
    case hashtag(String, Int64)
    case shortcut(ShortcutMessageList.Item, String, Int64)
    case inlineRestricted(String)
    case setupQuickReplies
    case quickSearchHashtag(String, Int64, EnginePeer?)
    public var stableId: Int64 {
        switch self {
        case .switchPeer:
            return -1
        case .webView:
            return -2
        case .setupQuickReplies:
            return -3
        case let .message(_, message, _):
            return Int64(message.id.string.hashValue)
        case let .peer(_,_, stableId):
            return stableId
        case let .contextResult(_,_,index):
            return index
        case .contextMediaResult(_,_,_,_):
            return index
        case let .command( _, _, stableId):
            return stableId
        case let .sticker(_, stableId):
            return stableId
        case let .hashtag(hashtag, _):
            return Int64(hashtag.hashValue)
        case let .shortcut(shortcut, _, _):
            return shortcut.id.map(Int64.init) ?? Int64(shortcut.shortcut.hashValue)
        case let .emoji(clue, _, _, _, _):
            return Int64(clue.joined().hashValue)
        case .inlineRestricted:
            return -1000
        case let .quickSearchHashtag(_, _, peer):
            if let peer {
                return peer.id.toInt64()
            } else {
                return -2000
            }
        }
    }
    
    public var index:Int64 {
        switch self {
        case .switchPeer:
            return -1
        case .webView:
            return -2
        case .setupQuickReplies:
            return -3
        case let .peer(_, index, _):
            return Int64(index)
        case let .contextResult(_, _, index):
            return index //result.maybeId | ((Int64(index) << 40))
        case let .contextMediaResult(index, _, _, _):
            return index //result.maybeId | ((Int64(index) << 40))
        case let .command(_, index, _):
            return index //result.maybeId | ((Int64(index) << 40))
        case let .sticker(_, index):
            return index //result.maybeId | ((Int64(index) << 40))
        case let .hashtag(_, index):
            return index
        case let .shortcut(_, _, index):
            return index
        case let .emoji(_, _, _, _, index):
            return Int64(index) //result.maybeId | ((Int64(index) << 40))
        case .inlineRestricted:
            return 0
        case let .message(index, _, _):
            return index
        case let .quickSearchHashtag(_, index, _):
            return index
        }
    }
}

public func <(lhs:InputContextEntry, rhs:InputContextEntry) -> Bool {
    return lhs.index < rhs.index
}

public func ==(lhs:InputContextEntry, rhs:InputContextEntry) -> Bool {
    switch lhs {
    case let .switchPeer(peerId, switchPeer):
        if case .switchPeer(peerId, switchPeer) = rhs {
            return true
        } else {
            return false
        }
    case let .webView(botId, text, url):
        if case .webView(botId, text, url) = rhs {
            return true
        } else {
            return false
        }
    case .setupQuickReplies:
        if case .setupQuickReplies = rhs {
            return true
        } else {
            return false
        }
    case let .peer(lhsPeer, lhsIndex, _):
        if case let .peer(rhsPeer, rhsIndex, _) = rhs {
            return lhsPeer.id == rhsPeer.id && lhsIndex == rhsIndex
        }
        return false
    case let .contextResult(_, lhsResult,_):
        if case let .contextResult(_, rhsResult, _) = rhs {
            return  lhsResult == rhsResult
        }
        return false
    case let .contextMediaResult(_, _, lhsResult,_):
        if case let .contextMediaResult(_, _, rhsResult, _) = rhs {
            return  lhsResult == rhsResult
        }
        return false
    case let .command(lhsCommand, lhsIndex, _):
        if case let .command(rhsCommand, rhsIndex, _) = rhs {
            return  lhsCommand == rhsCommand && lhsIndex == rhsIndex
        }
        return false
    case let .sticker(lhsSticker, lhsIndex):
        if case let .sticker(rhsSticker, rhsIndex) = rhs {
            return  lhsSticker == rhsSticker && lhsIndex == rhsIndex
        }
        return false
    case let .hashtag(lhsHashtag, lhsIndex):
        if case let .hashtag(rhsHashtag, rhsIndex) = rhs {
            return  lhsHashtag == rhsHashtag && lhsIndex == rhsIndex
        }
        return false
    case let .shortcut(shortcut, query, index):
        if case .shortcut(shortcut, query, index) = rhs {
            return true
        }
        return false
    case let .emoji(lhsClue, lhsAnimated, lhsCurrent, lhsFirstWord, lhsIndex):
        if case let .emoji(rhsClue, rhsAnimated, rhsCurrent, rhsFirstWord, rhsIndex) = rhs {
            return  lhsClue == rhsClue && lhsIndex == rhsIndex && lhsFirstWord == rhsFirstWord && lhsCurrent == rhsCurrent && lhsAnimated == rhsAnimated
        }
        return false
    case let .inlineRestricted(lhsText):
        if case let .inlineRestricted(rhsText) = rhs {
            return lhsText == rhsText
        } else {
            return false
        }
    case let .message(index, lhsMessage, searchText):
        if case .message(index, let rhsMessage, searchText) = rhs {
            return isEqualMessages(lhsMessage, rhsMessage)
        } else {
            return false
        }
    case let .quickSearchHashtag(hashtag, index, peer):
        if case .quickSearchHashtag(hashtag, index, peer) = rhs {
            return true
        } else {
            return false
        }
    }
}

public class InputContextView : LiquidGlassView {
    public var loomContent: NSView? {
        didSet {
            guard loomContent !== oldValue else { return }
            oldValue?.removeFromSuperview()
            if let loomContent {
                addSubview(loomContent)
                loomContent.layer?.cornerRadius = InputContextHelper.containerCornerRadius
                if #available(macOS 10.15, *) { loomContent.layer?.cornerCurve = .circular }
                loomContent.layer?.masksToBounds = true
                loomContent.frame = bounds
            }
        }
    }
    private let surface = View()
    public weak var relativeView: NSView?
    public var position: InputContextPosition = .above {
        didSet {
            needsLayout = true
        }
    }

    public required init(frame frameRect: NSRect) {
        super.init(frame: frameRect, cornerRadius: InputContextHelper.containerCornerRadius, hasShadow: true, hasBorder: true, tintAlpha: 1.0)
        surface.isEventLess = true
        addSubview(surface)
        updateLocalizationAndTheme(theme: theme)
    }

    open override func updateLocalizationAndTheme(theme: PresentationTheme) {
        super.updateLocalizationAndTheme(theme: theme)
        surface.backgroundColor = theme.colors.isDark ? theme.colors.elevatedBackground : .clear
    }

    public required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    public override func layout() {
        super.layout()
        loomContent?.frame = bounds
        surface.frame = bounds
        surface.layer?.cornerRadius = min(InputContextHelper.containerCornerRadius, bounds.height / 2)
    }
}

public class InputContextViewController : GenericViewController<InputContextView> {

    fileprivate var markAsNeedShown: Bool = false

    private let context:any AccountContextProtocol
    private let chatInteraction:ChatInteraction
    private let highlightInsteadOfSelect: Bool

    var escapeTextMarked: String?
    private var loomHost: InputContextLoomHost?
    private var attemptedLoom = false
    private(set) var showsLoom = false
    private var loomResultKind: String?

    fileprivate func loomKind(for result: ChatPresentationInputQueryResult?, widgetHeights: InputContextLoomWidgetHeights,
                              onScroll: @escaping () -> Void) -> String? {
        assertOnMainThread()
        guard let kind = InputContextLoomLibrary.kind(of: result) else { return nil }
        if !attemptedLoom {
            attemptedLoom = true
            loomHost = InputContextLoomHost(context: context, chatInteraction: chatInteraction, highlightOnly: highlightInsteadOfSelect,
                                            widgetHeights: widgetHeights) { [weak self] message in
                self?.onSearchMessageSelected?(message)
            }
            loomHost?.connect(to: self)
            loomHost?.onScroll = onScroll
        }
        return loomHost == nil ? nil : kind
    }

    fileprivate func clearLoom() {
        loomHost?.clear()
    }

    public var suggestionCount: Int {
        showsLoom ? (loomHost?.rowCount ?? 0) : 0
    }

    public var updatedSize:((NSSize, Bool)->Void)?
    public var getHeight: (()->CGFloat)?
    public var onDisappear:(()->Void)?
    public var onSearchMessageSelected:((Message)->Void)?

    fileprivate weak var superview: NSView?
    var isHostedByChatComposer: Bool { superview is ChatInputControllerView }
    private weak var handlerWindow: Window?
    public override func loadView() {
        super.loadView()
        self.genericView.layer?.opacity = 1
    }

    public init(context: any AccountContextProtocol, chatInteraction: ChatInteraction, highlightInsteadOfSelect: Bool) {
        self.chatInteraction = chatInteraction
        self.context = context
        self.highlightInsteadOfSelect = highlightInsteadOfSelect
        super.init()
        bar = .init(height: 0)
    }

    private func navKey(_ name: String) -> Bool {
        loomHost?.navKey(name) ?? false
    }

    public override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        cleanup()
        let window = (superview?.window as? Window) ?? context.window
        handlerWindow = window

        window.set(handler: { [weak self] _ -> KeyHandlerResult in
            guard let self, self.showsLoom else { return .rejected }
            _ = self.navKey("down")
            return .invoked
        }, with: self, for: .DownArrow, priority: .modal)

        window.set(handler: { [weak self] _ -> KeyHandlerResult in
            guard let self, self.showsLoom else { return .rejected }
            _ = self.navKey("up")
            return .invoked
        }, with: self, for: .UpArrow, priority: .modal)

        window.set(handler: { [weak self] _ -> KeyHandlerResult in
            guard let self, self.showsLoom else { return .invokeNext }
            if self.navKey("left") { return .invoked }
            return self.loomResultKind == "emoji" ? .rejected : .invokeNext
        }, with: self, for: .LeftArrow, priority: .modal)

        window.set(handler: { _ -> KeyHandlerResult in
            return .invokeNext
        }, with: self, for: .RightArrow, priority: .modal, modifierFlags: [.command])

        window.set(handler: { _ -> KeyHandlerResult in
            return .invokeNext
        }, with: self, for: .UpArrow, priority: .modal, modifierFlags: [.command])

        window.set(handler: { _ -> KeyHandlerResult in
            return .invokeNext
        }, with: self, for: .DownArrow, priority: .modal, modifierFlags: [.command])

        window.set(handler: { _ -> KeyHandlerResult in
            return .invokeNext
        }, with: self, for: .LeftArrow, priority: .modal, modifierFlags: [.command])

        window.set(handler: { [weak self] _ -> KeyHandlerResult in
            guard let self, self.showsLoom else { return .invokeNext }
            if self.navKey("right") { return .invoked }
            return self.loomResultKind == "emoji" ? .rejected : .invokeNext
        }, with: self, for: .RightArrow, priority: .modal)

        window.set(handler: { [weak self] event -> KeyHandlerResult in
            guard let self else { return .invokeNext }
            if self.isHostedByChatComposer, ChatSilentSendShortcut.matches(event) {
                return .rejected
            }
            if self.context.isInGlobalSearch || !self.showsLoom {
                return .rejected
            }
            return self.navKey("return") ? .invoked : .rejected
        }, with: self, for: .Return, priority: .modal)

        window.set(handler: { [weak self] _ -> KeyHandlerResult in
            guard let self, self.showsLoom else { return .invokeNext }
            return self.navKey("tab") ? .invoked : .invokeNext
        }, with: self, for: .Tab, priority: .modal)

        window.set(handler: { [weak self] _ -> KeyHandlerResult in
            guard let self, self.showsLoom else { return .rejected }
            return self.navKey("escape") ? .invoked : .rejected
        }, with: self, for: .Escape, priority: .modal)
    }

    public override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        self.onDisappear?()
        cleanup()
    }

    public func cleanup() {
        (handlerWindow ?? context.window).removeAllHandlers(for: self)
        handlerWindow = nil
    }

    deinit {
        cleanup()
    }

    fileprivate func makeLoom(rows: InputContextLoomRows, selectIndex: Int?, animated: Bool, result: ChatPresentationInputQueryResult?,
                              loadInlinePage: (() -> Void)?, inlinePage: Bool) {
        assertOnMainThread()
        guard let loomHost else { return }
        if !showsLoom {
            showsLoom = true
            genericView.loomContent = loomHost.view
            genericView.loomContent?.isHidden = false
        }
        loomResultKind = rows.kind
        loomHost.update(rows, selectIndex: selectIndex, result: result, loadInlinePage: loadInlinePage, inlinePage: inlinePage)
        layout(animated)
        genericView.loomContent?.frame = genericView.bounds
        loomHost.placed()
    }

    var fullWidthInset: CGFloat?

    func anchorFrame(for relativeView: NSView, in view: NSView) -> NSRect {
        var frame = relativeView.convert(relativeView.bounds, to: view)
        if let inset = fullWidthInset {
            frame.origin.x = view.bounds.minX + inset
            frame.size.width = max(0, view.bounds.width - inset * 2)
        }
        return frame
    }

    public func layout(_ animated:Bool) {
        if let superview = superview, let relativeView = genericView.relativeView {
            let relativeRect = anchorFrame(for: relativeView, in: superview)
            var height = getHeight?() ?? floor(superview.frame.height / 2)
            if getHeight == nil, fullWidthInset == nil {
                height = min(height, max(0, superview.frame.height - 50 - relativeView.frame.height))
            }
            if fullWidthInset != nil {
                let availableHeight = max(0, (genericView.position == .above ? relativeRect.minY : superview.bounds.maxY - relativeRect.maxY) - 10)
                height = min(height, availableHeight)
            }
            if loomResultKind == "emoji" {
                height = min(height, 120)
            }
            let future = NSMakeSize(relativeRect.width, min(showsLoom ? (loomHost?.listHeight ?? 0) : 0, height))
            genericView.change(size: future, animated: animated, duration: future.height > frame.height || genericView.position == .below ? 0 : 0.5)

            self.updatedSize?(future, animated)
        }
    }
}

public enum InputContextPosition {
    case above
    case below
}

public class InputContextHelper: NSObject {

    private let disposable:MetaDisposable = MetaDisposable()

    private var _controller: InputContextViewController?
    public var controller: InputContextViewController {
        if let controller = _controller {
            return controller
        }
        let controller = InputContextViewController(context: chatInteraction.interactionContext, chatInteraction: chatInteraction, highlightInsteadOfSelect: highlightInsteadOfSelect)
        _controller = controller
        controller.loadViewIfNeeded()
        return controller
    }
    private let highlightInsteadOfSelect: Bool
    private let context:any AccountContextProtocol
    private let chatInteraction:ChatInteraction
    private let loomRecords = InputContextLoomRecordCache()
    private let loadMoreDisposable = MetaDisposable()

    public static let containerCornerRadius: CGFloat = 20
    fileprivate let accessoryContainerView: View = View()

    public var updatedSize: ((NSSize, Bool)->Void)?
    public var getHeight: (()->CGFloat)?
    public var fullWidthInset: CGFloat? {
        get { controller.fullWidthInset }
        set { controller.fullWidthInset = newValue }
    }
    public var didScroll:(()->Void)?
    public var onDisappear:(()->Void)?

    public init(chatInteraction:ChatInteraction, highlightInsteadOfSelect: Bool = false) {
        self.chatInteraction = chatInteraction
        self.context = chatInteraction.interactionContext
        self.highlightInsteadOfSelect = highlightInsteadOfSelect
        super.init()

        accessoryContainerView.layer?.masksToBounds = false
    }

    public var accessoryView:NSView? {
        return _controller?.isLoaded() == true && accessoryContainerView.superview != nil ? accessoryContainerView : nil
    }

    fileprivate func layoutAccessoryContainer() {
        let size = accessoryContainerView.frame.size
        if size.width > 0 {
            controller.view.frame = NSRect(origin: .zero, size: size)
        }
    }

    public func updateLayout(animated: Bool) {
        guard controller.markAsNeedShown, accessoryView != nil, let view = controller.superview, let relativeView = controller.genericView.relativeView else {
            return
        }
        controller.layout(animated)
        let relativeRect = controller.anchorFrame(for: relativeView, in: view)
        let y = controller.genericView.position == .above ? relativeRect.minY - accessoryContainerView.frame.height - 10 : relativeRect.maxY + 10
        accessoryContainerView._change(pos: NSMakePoint(relativeRect.minX, y), animated: animated, duration: 0.4, timingFunction: .spring, forceAnimateIfHasAnimation: true)
        layoutAccessoryContainer()
    }

    public func viewWillRemove() {
        _controller?.viewWillDisappear(false)
    }

    public func reset() {
        self.disposable.set(nil)
    }

    final func dismiss() {
        disposable.set(nil)
        loadMoreDisposable.set(nil)
        guard let controller = _controller, accessoryContainerView.superview != nil else { return }
        if controller.markAsNeedShown {
            controller.viewWillDisappear(false)
            controller.markAsNeedShown = false
        }
        accessoryContainerView.removeFromSuperview()
        controller.viewDidDisappear(false)
        controller.clearLoom()
    }

    public func context(with result:ChatPresentationInputQueryResult?, for view: NSView, relativeView: NSView, position: InputContextPosition = .above, selectIndex:Int? = nil, animated:Bool, inset: CGFloat = 0) {
        if result == nil, _controller == nil {
            return
        }
        let gap: CGFloat = 10
        controller._frameRect = NSMakeRect(inset, 0, controller.anchorFrame(for: relativeView, in: view).width, view.frame.height)
        controller.updatedSize = { [weak self, weak view, weak relativeView] size, animated in
            guard let self = self else { return }
            self.accessoryContainerView.change(size: size, animated: animated)
            if self.controller.markAsNeedShown, let view, let relativeView {
                let relativeRect = self.controller.anchorFrame(for: relativeView, in: view)
                let y = position == .above ? relativeRect.minY - size.height - gap : relativeRect.maxY + gap
                self.accessoryContainerView._change(pos: NSMakePoint(relativeRect.minX, y), animated: animated)
            }
            self.layoutAccessoryContainer()
            self.updatedSize?(size, animated)
        }
        controller.getHeight = self.getHeight
        controller.onDisappear = self.onDisappear
        _ = controller.atomicSize.swap(controller._frameRect.size)

        controller.loadViewIfNeeded()
        controller.superview = view
        controller.genericView.relativeView = relativeView
        controller.genericView.position = position
        let loomKind = controller.loomKind(for: result, widgetHeights: self.loomRecords.widgetHeights) { [weak self] in
            self?.didScroll?()
        }
        var currentResult = result

        let initialSize = controller.atomicSize
        let context = self.chatInteraction.interactionContext
        let chatInteraction = self.chatInteraction
        let loomRecords = self.loomRecords

        let entriesValue: Promise<[InputContextEntry]> = Promise()

        self.loadMoreDisposable.set(nil)

        let inlinePaging = Atomic<Bool>(value: false)
        let loadInlinePage: () -> Void = { [weak self] in
            guard let self, case let .contextRequestResult(peer, previous)? = currentResult,
                  let oldCollection = previous, let nextOffset = oldCollection.nextOffset else { return }
            self.loadMoreDisposable.set((context.engine.messages.requestChatContextResults(botId: oldCollection.botId, peerId: self.chatInteraction.peerId, query: oldCollection.query, offset: nextOffset) |> delay(0.5, queue: Queue.mainQueue())).start(next: { [weak self] collection in
                guard let `self` = self else {return}

                if let collection = collection {
                    let newResult = ChatPresentationInputQueryResult.contextRequestResult(peer, oldCollection.withAdditionalCollection(collection.results))
                    currentResult = newResult
                    _ = inlinePaging.swap(true)
                    entriesValue.set(self.entries(for: newResult, initialSize: initialSize.modify {$0}, chatInteraction: chatInteraction))
                }
            }))
        }

        entriesValue.set(entries(for: result, initialSize: initialSize.modify {$0}, chatInteraction: chatInteraction))

        let makeSignal = combineLatest(queue: prepareQueue, entriesValue.get(), appearanceSignal) |> map { entries, appearance -> InputContextLoomRows? in
            guard let loomKind else {
                loomRecords.clear()
                return nil
            }
            return loomRecords.rows(entries, kind: loomKind, context: context,
                                    appearance: appearance, width: initialSize.modify { $0 }.width)
        } |> deliverOnMainQueue

        disposable.set(makeSignal.start(next: { [weak self, weak view, weak relativeView] rows in

            guard let self = self else { return }
            let container = self.accessoryContainerView
            if let rows, !rows.entries.isEmpty, let relativeView = relativeView, let view = view {
                self.controller.makeLoom(rows: rows, selectIndex: selectIndex, animated: animated, result: result,
                                         loadInlinePage: loomKind == "inline" ? loadInlinePage : nil, inlinePage: inlinePaging.swap(false))

                let relativeRect = self.controller.anchorFrame(for: relativeView, in: view)
                container.setFrameSize(NSMakeSize(relativeRect.width, self.controller.view.frame.height))
                if !self.controller.markAsNeedShown {
                    container.setFrameOrigin(relativeRect.minX, relativeRect.minY)
                    container.layer?.opacity = 0
                }
                self.controller.markAsNeedShown = true
                self.controller.viewWillAppear(animated)

                if container.superview !== view {
                    if let chatView = view as? ChatInputControllerView {
                        view.addSubview(container, positioned: .below, relativeTo: chatView.inputView)
                    } else {
                        view.addSubview(container)
                    }
                }
                if self.controller.view.superview !== container {
                    container.addSubview(self.controller.view)
                }
                self.layoutAccessoryContainer()

                self.controller.viewDidAppear(animated)
                self.controller.genericView.isHidden = false
                container.change(opacity: 1, animated: animated)
                let y = position == .above ? relativeRect.minY - container.frame.height - gap : relativeRect.maxY + gap
                container._change(pos: NSMakePoint(relativeRect.minX, y), animated: animated, duration: 0.4, timingFunction: .spring, forceAnimateIfHasAnimation: true)

            } else if let relativeView = relativeView, let view = view {
                let relativeRect = self.controller.anchorFrame(for: relativeView, in: view)
                let controllerRef: InputContextViewController? = self.controller
                controllerRef?.viewWillDisappear(animated)
                controllerRef?.markAsNeedShown = false
                if animated {
                    container._change(pos: NSMakePoint(relativeRect.minX, relativeRect.minY), animated: animated, removeOnCompletion: false, duration: 0.4, timingFunction: CAMediaTimingFunctionName.spring, forceAnimateIfHasAnimation: true, completion: { [weak controllerRef, weak container] completed in
                        if controllerRef?.markAsNeedShown == false {
                            container?.removeFromSuperview()
                            controllerRef?.viewDidDisappear(animated)
                            controllerRef?.clearLoom()
                        }
                        controllerRef = nil
                    })
                    container.change(opacity: 0, animated: true)
                } else {
                    container.removeFromSuperview()
                    controllerRef?.viewDidDisappear(animated)
                    controllerRef?.clearLoom()
                }
            }

        }))

    }

    public func entries(for result:ChatPresentationInputQueryResult?, initialSize:NSSize, chatInteraction: ChatInteraction) -> Signal<[InputContextEntry], NoError> {
        
        if let result = result {
            return Signal { subscriber in
                var entries:[InputContextEntry] = []
                switch result {
                case let .mentions(peers):
                    var mention:[PeerId: PeerId] = [:]
                    for i in 0 ..< peers.count {
                        if mention[peers[i].id] == nil {
                            entries.append(.peer(peers[i],entries.count, Int64(arc4random())))
                            mention[peers[i].id] = peers[i].id
                        }
                    }
                case let .contextRequestResult(peer, result):
                    
                    if let peer = chatInteraction.presentation.peer {
                        if let text = permissionText(from: peer, for: .banSendInline) {
                            entries.append(.inlineRestricted(text))
                            break
                        }
                    }
                    
                    if let result = result {
                        
                        if let switchPeer = result.switchPeer {
                            entries.append(.switchPeer(result.botId, switchPeer))
                        }
                        if let webview = result.webView {
                            entries.append(.webView(botId: result.botId, text: webview.text, url: webview.url))
                        }
                        
                        let hasWidgets = result.results.contains { result in
                            if case .widget = result.message { return true }
                            return false
                        }
                        switch hasWidgets ? .list : result.presentation {
                        case .list:
                            for i in 0 ..< result.results.count {
                                entries.append(.contextResult(result,result.results[i],Int64(arc4random()) | ((Int64(entries.count) << 40))))
                            }
                        case .media:
                            
                            if let reference = PeerReference(peer) {
                                let mediaRows = makeMediaEnties(result.results, peer: reference, isSavedGifs: false, initialSize:NSMakeSize(initialSize.width, 100))
                                
                                for i in 0 ..< mediaRows.count {
                                    if !mediaRows[i].results.isEmpty {
                                        entries.append(.contextMediaResult(Int64(i), result, mediaRows[i], Int64(mediaRows[i].hashValue)))
                                    }
                                }
                            }
                        }
                    }
                case let .commands(commands):
                    var index:Int64 = 1000
                    for i in 0 ..< commands.count {
                        entries.append(.command(commands[i], index, Int64(arc4random()) | ((Int64(commands.count) << 40))))
                        index += 1
                    }
                case let .hashtags(query, hashtags, peer):
                    
                    var index:Int64 = 2000

                    if let peer = peer?._asPeer() as? TelegramChannel, query.length >= 4, peer.addressName != nil {
                        entries.append(.quickSearchHashtag(query, 0, nil))
                        index += 1
                        
                        entries.append(.quickSearchHashtag(query, 1, .init(peer)))
                        index += 1
                    }
                    
                    for i in 0 ..< hashtags.count {
                        entries.append(.hashtag(hashtags[i], index))
                        index += 1
                    }
                    
                case let .shortcut(shortcuts, query):
                    if !shortcuts.isEmpty {
                        entries.append(.setupQuickReplies)
                        var index:Int64 = 3000
                        for i in 0 ..< shortcuts.count {
                            entries.append(.shortcut(shortcuts[i], query, index))
                            index += 1
                        }
                    }
                case let .stickers(stickers):
                    
                    if let peer = chatInteraction.presentation.peer {
                        if let text = permissionText(from: peer, for: .banSendStickers, cachedData: chatInteraction.presentation.cachedData) {
                            entries.append(.inlineRestricted(text))
                            break
                        }
                    }
                    
                    let mediaRows = makeStickerEntries(stickers, initialSize:NSMakeSize(initialSize.width, 100))
                    
                    for i in 0 ..< mediaRows.count {
                        entries.append(.sticker(mediaRows[i], Int64(arc4random()) | ((Int64(entries.count) << 40))))
                    }
                    
                case let .emoji(clues, animated, firstWord):
                    var index:Int32 = 0
                    let count = clues.count + animated.count
                    if count > 0 {
                        entries.append(.emoji(clues, FastSettings.suggestSwapEmoji ? animated : [], nil, firstWord, index))
                        index += 1
                    }
                   
                case let .searchMessages(messages, suggestPeers, searchText):
                    var index: Int64 = 0
                    
                    
                    let count:Int = min(max(6 - messages.0.count, 1), suggestPeers.count)
                    for i in 0 ..< count {
                        let peer = suggestPeers[i]
                        entries.append(.peer(peer, Int(index), peer.id.toInt64()))
                        index += 1
                    }
                    
                    for message in messages.0 {
                        entries.append(.message(index, message, searchText))
                        index += 1
                    }
                }
                entries.sort(by: <)
                subscriber.putNext(entries)
                subscriber.putCompletion()
                
                return EmptyDisposable
            } |> runOn(prepareQueue)
        }
        return .single([])
    }
    
    deinit {
        disposable.dispose()
        loadMoreDisposable.dispose()
    }
    
}

