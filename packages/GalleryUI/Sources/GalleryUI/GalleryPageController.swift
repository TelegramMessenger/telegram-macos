import Cocoa
import InputDataUI
import LoomCore
import LoomUI
import LoomAppKit; import TelegramTheme
import SwiftSignalKit
import AVKit
import Postbox
import TelegramContext
import TelegramUtils
import FoundationUtils

final class GMagnifyView {
    let view: LoomMagnifyView
    private let interactionPolicy = GalleryInteractionPolicy()
    private let magnifyUpdater = Promise<CGFloat>(1)
    var magnifyUpdaterValue: Signal<CGFloat, NoError> {
        magnifyUpdater.get() |> distinctUntilChanged
    }
    var magnify: CGFloat { view.magnify }
    var contentView: NSView { view.contentView }
    var mouseInContent: Bool { view.mouseInContent }

    static func makeMagnifyView(_ contentView: NSView, contentSize: NSSize) -> LoomMagnifyView {
        let view = LoomMagnifyView(contentView, contentSize: contentSize)
        view.autoresizesSubviews = false
        return view
    }

    private var progressOverlay: LoomEmbeddedScreen?
    private var finishedProgress: [LoomEmbeddedScreen] = []
    private weak var progressContext: LoomUIContextProviding?
    var recognition: GalleryRecognition? {
        didSet {
            oldValue?.view.removeFromSuperview()
            if let recognition { view.addSubview(recognition.view) }
        }
    }

    private func viewDidLayout() {
        recognition?.view.frame = contentView.frame
        guard progressOverlay != nil || !finishedProgress.isEmpty,
              case let .record(layout) = interactionPolicy.decide("pagerProgress", .double(view.frame.width), .double(view.frame.height)) else { return }
        let frame = layout.frame("progress")
        progressOverlay?.view.frame = frame
        finishedProgress.forEach { $0.view.frame = frame }
    }

    fileprivate let statusDisposable = MetaDisposable()

    func updateStatus(_ status: Signal<MediaResourceStatus, NoError>) {
        statusDisposable.set((status |> deliverOnMainQueue).start(next: { [weak self] in self?.updateProgress($0) }))
    }

    private func updateProgress(_ status: MediaResourceStatus) {
        let progress: Float?
        switch status {
        case let .Fetching(_, value), let .Paused(value): progress = value
        case .Remote: progress = nil
        case .Local:
            guard let screen = progressOverlay else { return }
            progressOverlay = nil
            finishedProgress.append(screen)
            screen.onEvent = { [weak self, weak screen] name, _ in
                guard name == "finished", let self, let screen else { return }
                screen.view.removeFromSuperview()
                self.finishedProgress.removeAll { $0 === screen }
            }
            screen.handle("finish", [])
            return
        }
        let existed = progressOverlay != nil
        if !existed {
            guard let context = progressContext,
                  let screen = LoomEmbeddedScreen(.bundled(id: "gallery.image.progress", bundle: .module), environment: context.loomUI, account: nil,
                                                  frame: .zero, prefetchImages: false, rendersInitially: false) else { return }
            progressOverlay = screen
            view.addSubview(screen.view)
            viewDidLayout()
        }
        showProgress(progress, animated: existed)
    }

    func hitsProgress(at windowPoint: NSPoint) -> Bool {
        let point = view.convert(windowPoint, from: nil)
        return (finishedProgress + [progressOverlay].compactMap { $0 }).contains { NSPointInRect(point, $0.view.frame) }
    }

    private func showProgress(_ progress: Float?, animated: Bool) {
        progressOverlay?.handle("update", [progress.map { .double(Double($0)) } ?? .null,
                                                  progress.map { .double(Double($0 * 100)) } ?? .null, .bool(animated)])
    }

    deinit { statusDisposable.dispose() }

    private let fillFrame: (GMagnifyView) -> NSRect
    private let prevAction: () -> Void
    private let nextAction: () -> Void
    private let hasPrev: () -> Bool
    private let hasNext: () -> Bool
    private let dismiss: () -> Void
    private let navigation: GalleryNavigationArrows?

    init(_ contentView: NSView, contentSize: NSSize, progressContext: LoomUIContextProviding?, navigation: GalleryNavigationArrows?, fillFrame: @escaping (GMagnifyView) -> NSRect, prevAction: @escaping () -> Void, nextAction: @escaping () -> Void, hasPrev: @escaping () -> Bool, hasNext: @escaping () -> Bool, dismiss: @escaping () -> Void) {
        self.view = GMagnifyView.makeMagnifyView(contentView, contentSize: contentSize)
        self.progressContext = progressContext
        self.fillFrame = fillFrame
        self.prevAction = prevAction
        self.nextAction = nextAction
        self.navigation = navigation
        self.hasPrev = hasPrev
        self.hasNext = hasNext
        self.dismiss = dismiss
        view.onLayout = { [weak self] in self?.viewDidLayout() }
        view.onRelease = { [weak self] in self?.mouseUp(with: $0) }
        view.onMagnify = { [weak self] value in
            self?.magnifyUpdater.set(.single(value))
            if value != 1 {
                self?.recognition?.cancelSelection()
            }
        }
        navigation?.reset()
    }

    var contentSize: NSSize {
        get { view.contentSize }
        set {
            view.contentSize = newValue
            if view.frame.origin != NSZeroPoint { view.frame = fillFrame(self) }
        }
    }

    func mouseUp(with theEvent: NSEvent) {
        let point = view.convert(theEvent.locationInWindow, from: nil)
        let action = interactionPolicy.decide("pagerContentClick", .double(Double(point.x)), .double(Double(view.frame.width)),
                                              .bool(hasPrev()), .bool(hasNext()), .bool(recognition?.hasSelectedText == true))
        switch action.asString {
        case "next": nextAction()
        case "prev": prevAction()
        case "dismiss": dismiss()
        default: break
        }
    }

    func hideOrShowControls(hasPrev: Bool, hasNext: Bool, animated: Bool) {
        guard let window = view.window as? Window, let navigation else { return }
        let point = view.convert(window.mouseLocationOutsideOfEventStream, from: nil)
        navigation.update(pointerX: point.x, width: view.frame.width, hasPrev: hasPrev, hasNext: hasNext, animated: animated)
    }

}

final class GalleryPager: NSPageController {
    let pages = NSMapTable<NSViewController, GMagnifyView>.weakToStrongObjects()
    var selectedMagnifyView: GMagnifyView? { pages.object(forKey: selectedViewController) }
    func makePage(_ magnify: GMagnifyView) -> NSViewController {
        let page = NSViewController()
        pages.setObject(magnify, forKey: page)
        page.view = magnify.view
        return page
    }
    #if !APP_STORE
    @objc(_updateTemplateImageCache) func skipTemplateImageCache() {}
    #endif
}

enum GalleryControlsOverlayLayout {
    static func place(badge: NSView?, caption: NSView?, in pager: LoomLayerSlot, above controls: NSView?,
                      isPhotoCaption: Bool = true, sponsored: GallerySponsoredButton? = nil, policy: GalleryInteractionPolicy = GalleryInteractionPolicy()) {
        let controlsBottom = controls.map { Value.double($0.convert($0.bounds, to: pager.view).maxY) } ?? .null
        let size = GalleryInteractionPolicy.sizeValue
        guard case let .record(plan) = policy.decide("pagerOverlays", .double(pager.view.frame.width), controlsBottom,
            badge.map { size($0.frame.size) } ?? .null, caption.map { size($0.frame.size) } ?? .null, .bool(isPhotoCaption),
            sponsored.map { size($0.view.frame.size) } ?? .null) else { return }
        badge?.setFrameOrigin(plan.frame("badge").origin)
        caption?.setFrameOrigin(plan.frame("caption").origin)
        sponsored?.view.setFrameOrigin(plan.frame("sponsored").origin)
    }
}

func shouldRemoveGalleryCaptionAfterFade(completed: Bool, fadeGeneration: Int, currentGeneration: Int) -> Bool {
    completed && fadeGeneration == currentGeneration
}

public class GalleryPageController: NSObject, NSPageControllerDelegate {
    private let controller = GalleryPager()
    private let interactionPolicy = GalleryInteractionPolicy()
    private let ioDisposabe = MetaDisposable()
    private var identifiers: [NSPageController.ObjectIdentifier: MGalleryItem] = [:]
    private var cache = NSCache<AnyObject, NSViewController>()
    private var queuedTransitions: [EntryChanges<MGalleryItem>] = []
    public let contentInset: NSEdgeInsets
    var afterOpening: (() -> Void)?
    public private(set) var lockedTransition = false {
        didSet {
            guard !lockedTransition else { return }
            _ = enqueueTransitions()
            if !isClosing, let start = afterOpening {
                afterOpening = nil
                start()
            }
        }
    }
    private var startItem: MGalleryItem?
    static func makePager() -> LoomLayerSlot { LoomLayerSlot(flipped: false, interactive: true) }
    private let pager = GalleryPageController.makePager()
    public private(set) lazy var view = pager.view
    private var captionPanel: GalleryCaptionPanel?
    private var captionFadeGeneration = 0
    private var publicPhotoBadge: GalleryPublicPhotoBadge?
    private var adButton: GallerySponsoredButton?
    private var livePhotoButton: GalleryLivePhotoBadge?
    private let livePhotoButtonDisposable = MetaDisposable()
    private var livePhotoHoldTimer: SwiftSignalKit.Timer?
    private var livePhotoHoldLocation: NSPoint?
    private weak var livePhotoHoldItem: MGalleryPhotoItem?
    private let window: Window
    private let autohideTextDisposable = MetaDisposable()
    private let magnifyDisposable = MetaDisposable()
    public let selectedIndex = ValuePromise<Int>(ignoreRepeated: false)
    let thumbsControl = GalleryThumbnails()
    weak var controlsView: NSView?
    weak var controlsDocument: LoomView?
    private let indexDisposable = MetaDisposable()
    fileprivate let reversed: Bool
    private let navigationFrame: NSRect
    private var navigation: GalleryNavigationArrows?
    private var navigationInstalled = false
    private var hasInited = false
    private let interactions: GalleryInteractions
    private var isClosing = false
    private var afterTransaction: (() -> Void)? = nil
    private var currentController: NSViewController?
    private var morph: LoomEmbeddedScreen?

    private var selectedMagnifyView: GMagnifyView? { controller.selectedMagnifyView }

    public init(frame: NSRect, contentInset: NSEdgeInsets, interactions: GalleryInteractions, window: Window, reversed: Bool) {
        self.contentInset = contentInset
        self.window = window
        self.reversed = reversed
        self.interactions = interactions
        self.navigationFrame = NSMakeRect(0, 0, frame.width, frame.height)
        super.init()

        indexDisposable.set(selectedIndex.get().start(next: { [weak self] index in
            guard let self else { return }
            self.thumbsControl.layoutItems(with: self.items, selectedIndex: index, animated: true)
            self.releaseDistantItems(around: index)
        }))
        cache.countLimit = 10

        var dragged: NSPoint?
        window.set(mouseHandler: { [weak self] event -> KeyHandlerResult in
            guard let self, !LoomModals.has(in: self.window) else { return .rejected }
            if self.awaitingPress { return .invoked }
            if self.finishLivePhotoHold() { dragged = nil; return .invoked }
            guard let view = self.selectedMagnifyView else { return .rejected }
            if let videoView = view.contentView as? SVideoView, videoView.containsControls(at: event.locationInWindow) {
                dragged = nil
                return .invokeNext
            }
            if let origin = dragged {
                dragged = nil
                let drag = self.interactionPolicy.decide("pagerDragRelease",
                    .double(Double(origin.x - event.locationInWindow.x)), .double(Double(origin.y - event.locationInWindow.y)),
                    .bool(view.recognition?.hasRecognition == true))
                if drag.asString == "forward" { return .invokeNext }
                if drag.asString == "consume" { return .invoked }
            }

            let point = self.controller.view.convert(event.locationInWindow, from: nil)
            let hitTestView = self.window.contentView?.hitTest(event.locationInWindow)
            if let controlsView = self.controlsView, let hitTestView, hitTestView === controlsView || hitTestView.isDescendant(of: controlsView) {
                return .invokeNext
            }
            if let panel = self.captionPanel, panel.containsContent(at: event.locationInWindow) {
                panel.view.mouseUp(with: event)
                return .invoked
            }
            if let view = self.publicPhotoBadge?.view, NSPointInRect(point, view.frame) {
                return .invokeNext
            } else if let view = self.adButton?.view, NSPointInRect(point, view.frame) {
                return .invokeNext
            } else if let view = self.livePhotoButton?.view, !view.isHidden, NSPointInRect(point, view.frame) {
                return .invokeNext
            }
            if view.recognition?.hitsControl(at: event.locationInWindow) == true {
                return .rejected
            }
            if let window = view.view.window as? Window, self.controller.view._mouseInside() {
                let control = hitTestView is LoomAttributedText || view.hitsProgress(at: event.locationInWindow)
                let action = self.interactionPolicy.decide("pagerClick", .double(Double(event.locationInWindow.x)), .double(Double(window.frame.width)),
                    .bool(view.recognition?.hasSelectedText == true), .bool(control),
                    .bool(hitTestView == view.recognition?.view), .bool(hasPictureInPicture))
                switch action.asString {
                case "edge":
                    view.mouseUp(with: event)
                case "clearSelection":
                    view.recognition?.cancelSelection()
                case "dismiss":
                    _ = interactions.dismiss(event)
                default:
                    return .rejected
                }
                return .invoked
            }
            return .invokeNext
        }, with: self, for: .leftMouseUp)

        window.set(mouseHandler: { [weak self] event -> KeyHandlerResult in
            dragged = nil
            self?.awaitingPress = false
            self?.startLivePhotoHold(event)
            return .rejected
        }, with: self, for: .leftMouseDown)

        window.set(mouseHandler: { [weak self] event -> KeyHandlerResult in
            self?.cancelPendingLivePhotoHold(event)
            guard dragged == nil else { return .rejected }
            dragged = event.locationInWindow
            return .rejected
        }, with: self, for: .leftMouseDragged)

        window.set(responder: { [weak self] in self?.controller.selectedViewController?.view }, with: self, priority: .high)

        window.set(mouseHandler: { [weak self] _ in
            guard let self else { return .invoked }
            return self.lockedTransition ? .invoked : .invokeNext
        }, with: self, for: .scrollWheel)

        window.set(mouseHandler: { [weak self] event -> KeyHandlerResult in
            guard let self else { return .rejected }
            if let document = self.controlsDocument {
                let point = document.convert(event.locationInWindow, from: nil)
                _ = document.handle("pointerMoved", [.bool(document.bounds.contains(point))])
            }
            let selectedView = self.selectedMagnifyView
            if let view = selectedView, let captionView = self.captionPanel?.view {
                let point = view.view.convert(event.locationInWindow, from: nil)
                let frame = captionView.frame
                let hover = self.interactionPolicy.decide("pagerCaptionHover", .double(Double(point.x)), .double(Double(point.y)),
                    .double(Double(frame.minX)), .double(Double(frame.minY)), .double(Double(frame.width)), .double(Double(frame.height)),
                    .bool(self.lockedTransition))
                if case let .record(fields) = hover {
                    if fields["cancelAutohide"]?.isTruthy == true { self.autohideTextDisposable.set(nil) }
                    if let opacity = fields["opacity"]?.asDouble { captionView._change(opacity: CGFloat(opacity)) }
                }
            }
            self.configureTextAutohide(for: selectedView)
            selectedView?.hideOrShowControls(hasPrev: self.hasPrev, hasNext: self.hasNext, animated: true)
            return .rejected
        }, with: self, for: .mouseMoved)

        window.set(mouseHandler: { [weak self] _ -> KeyHandlerResult in
            if let view = self?.selectedMagnifyView, let window = view.view.window {
                let hitTestView = window.contentView?.hitTest(window.mouseLocationOutsideOfEventStream)
                if view.contentView == hitTestView || (hitTestView == view.recognition?.view && view.recognition?.hitsControl(at: window.mouseLocationOutsideOfEventStream) != true) {
                    if let event = Platform.current.input.nativeEvent {
                        interactions.showContextMenu(event, view.view)
                    }
                } else {
                    return .invokeNext
                }
            }
            return .invoked
        }, with: self, for: .rightMouseDown)

        controller.view = view
        controller.view.frame = frame
        controller.delegate = self
        controller.transitionStyle = .horizontalStrip
    }

    private func ensureNavigation(context: (any AccountContextProtocol)?) -> GalleryNavigationArrows? {
        if let navigation { return navigation }
        guard let context, let navigation = GalleryNavigationArrows(context: context, frame: navigationFrame) else { return nil }
        navigation.onPrev = { [weak self] in self?.prev() }
        navigation.onNext = { [weak self] in self?.next() }
        navigation.updateAvailability(hasPrev: hasPrev, hasNext: hasNext)
        self.navigation = navigation
        if navigationInstalled, let content = window.contentView, navigation.view.superview == nil {
            content.addSubview(navigation.view)
        }
        return navigation
    }

    private func ensureCaptionPanel(context: any AccountContextProtocol) -> GalleryCaptionPanel? {
        if let captionPanel { return captionPanel }
        guard let panel = GalleryCaptionPanel(context: context) else { return nil }
        panel.view._change(opacity: 0, animated: false)
        panel.revealBlockAtIndex = { [weak self] in self?.toggleQuoteBlock($0) }
        captionPanel = panel
        return panel
    }

    private func releaseDistantItems(around index: Int) {
        for (itemIndex, item) in items.enumerated() where abs(itemIndex - index) > 1 {
            item.releaseResources()
        }
    }

    private func configureTextAutohide(for view: GMagnifyView?) {
        if let panel = captionPanel, panel.hasContent, panel.view.superview != controller.view {
            panel.view.removeFromSuperview()
            controller.view.addSubview(panel.view)
        }
        for overlay in [publicPhotoBadge?.view, adButton?.view, livePhotoButton?.view].compactMap({ $0 }) where overlay.superview != nil {
            overlay.removeFromSuperview()
            controller.view.addSubview(overlay)
        }
        let delaySeconds = interactionPolicy.decide("pagerCaptionDelay", .bool(view?.mouseInContent == true)).asDouble ?? 0
        autohideTextDisposable.set((Signal<Void, NoError>.single(Void()) |> delay(delaySeconds, queue: Queue.mainQueue())).start(next: { [weak self] in
            guard let self, let view = self.captionPanel?.view else { return }
            let opacity = self.interactionPolicy.decide("pagerCaptionOpacity", .bool(view._mouseInside())).asDouble ?? 0
            view._change(opacity: CGFloat(opacity))
        }))
    }

    private var awaitingPress = false
    public func prepareForShow(direct: Bool = false) { isClosing = false; awaitingPress = direct }
    public func prepareForClose() { isClosing = true }
    private func appearSelectedItem(for view: NSView?) { if !isClosing { selectedItem?.appear(for: view) } }
    public var items: [MGalleryItem] { controller.arrangedObjects.map { $0 as! MGalleryItem } }

    public func merge(with transition: EntryChanges<MGalleryItem>, afterTransaction: (() -> Void)? = nil) -> Bool {
        queuedTransitions.append(transition)
        self.afterTransaction = afterTransaction
        return enqueueTransitions()
    }

    public var isFullScreen: Bool {
        selectedMagnifyView?.contentView.window.map { $0 !== window } ?? false
    }

    public func exitFullScreen() { selectedItem?.toggleFullScreen() }
    public func toggleFullScreen() { selectedItem?.toggleFullScreen() }

    static func insertItems<Item>(_ inserted: [(Int, Item)], into items: inout [Item], removed: [Item], id: (Item) -> AnyHashable, register: (Item) -> Void) {
        items.reserveCapacity(items.count + inserted.count)
        var byId = [AnyHashable: Item](minimumCapacity: items.count + inserted.count)
        for item in removed.reversed() { byId[id(item)] = item }
        for item in items.reversed() { byId[id(item)] = item }
        for (index, candidate) in inserted {
            let key = id(candidate)
            let item = byId[key] ?? candidate
            byId[key] = item
            register(item)
            items.insert(item, at: min(index, items.count))
        }
    }

    public func enqueueTransitions() -> Bool {
        guard !lockedTransition else { return false }
        let wasInited = !controller.arrangedObjects.isEmpty
        let currentItem: MGalleryItem? = wasInited ? item(at: controller.selectedIndex) : nil
        var items = controller.arrangedObjects as! [MGalleryItem]
        items = reversed ? items.reversed() : items
        while !queuedTransitions.isEmpty {
            let transition = queuedTransitions.removeFirst()
            var removedItems: [MGalleryItem] = []
            for rdx in transition.deleted.reversed() where items.count > rdx {
                let item = items.remove(at: rdx)
                identifiers.removeValue(forKey: item.identifier)
                cache.removeObject(forKey: item.identifier as AnyObject)
                removedItems.append(item)
            }
            if transition.inserted.count > 1 && transition.inserted.count >= items.count {
                identifiers.reserveCapacity(identifiers.count + transition.inserted.count)
                Self.insertItems(transition.inserted, into: &items, removed: removedItems, id: \.stableId) { identifiers[$0.identifier] = $0 }
            } else {
                for (index, candidate) in transition.inserted {
                    let id = candidate.stableId
                    let item = items.first(where: { $0.stableId == id }) ?? removedItems.first(where: { $0.stableId == id }) ?? candidate
                    identifiers[item.identifier] = item
                    items.insert(item, at: min(index, items.count))
                }
            }
            for (idx, candidate) in transition.updated {
                let item = items.first(where: { $0.stableId == candidate.stableId }) ?? candidate
                identifiers[item.identifier] = item
                cache.removeObject(forKey: item.identifier as AnyObject)
                if idx < items.count { items[idx] = item }
            }
        }
        items = reversed ? items.reversed() : items
        if self.items != items, !items.isEmpty {
            let previousSelected = selectedItem
            controller.arrangedObjects = items
            controller.completeTransition()
            if let currentItem, let index = items.firstIndex(where: { $0.identifier == currentItem.identifier }), controller.selectedIndex != index {
                controller.selectedIndex = index
            }
            if wasInited {
                items[controller.selectedIndex].request(immediately: false)
                if previousSelected != selectedItem {
                    appearSelectedItem(for: controller.selectedViewController?.view)
                }
            }
        }
        if let item = selectedItem { selectedMagnifyView?.updateStatus(item.status) }
        navigation?.updateAvailability(hasPrev: hasPrev, hasNext: hasNext)
        afterTransaction?()
        return items.isEmpty
    }

    public var hasNext: Bool { controller.selectedIndex < controller.arrangedObjects.count - 1 }
    public var hasPrev: Bool { controller.selectedIndex > 0 }
    public var boundaryReached: ((Bool) -> Void)?
    public func next() { movePage(backward: false) }
    public func prev() { movePage(backward: true) }

    private func movePage(backward: Bool) {
        guard !lockedTransition, !controller.arrangedObjects.isEmpty,
              (selectedItem as? MGalleryVideoItem)?.isFullscreen != true else { return }
        if backward ? controller.selectedIndex <= 0 : controller.selectedIndex >= controller.arrangedObjects.count - 1 {
            boundaryReached?(backward)
        }
        let target = backward ? max(controller.selectedIndex - 1, 0) : min(controller.selectedIndex + 1, controller.arrangedObjects.count - 1)
        let item = item(at: target)
        item.request()
        if let index = items.firstIndex(of: item) { set(index: index, animated: false) }
    }

    public var currentIndex: Int { controller.selectedIndex }
    public func zoomIn() { selectedMagnifyView?.view.zoomIn() }
    public func zoomOut() { selectedMagnifyView?.view.zoomOut() }

    private func gotoLastItem() {
        guard !lockedTransition, (selectedItem as? MGalleryVideoItem)?.isFullscreen != true else { return }
        let item = item(at: controller.arrangedObjects.count - 1)
        item.request()
        if let index = items.firstIndex(of: item) { set(index: index, animated: true) }
    }

    public func decreaseSpeed() {}
    public func increaseSpeed() {}

    public func rotateLeft() {
        guard let item = selectedItem else { return }
        item.disableAnimations = true
        _ = (item.rotate.get() |> take(1)).start(next: { [weak item] orientation in
            switch orientation {
            case nil: item?.rotate.set(.right)
            case .right?: item?.rotate.set(.down)
            case .down?: item?.rotate.set(.left)
            default: item?.rotate.set(nil)
            }
        })
    }

    static func requestNeighbors(in items: [Any], selectedIndex: Int, including requestedIndex: Int? = nil, request: (Any) -> Void) {
        guard items.count > 1 else { return }
        request(items[min(max(selectedIndex - 1, 0), items.count - 1)])
        if let requestedIndex { request(items[requestedIndex]) }
        request(items[min(max(selectedIndex + 1, 0), items.count - 1)])
    }

    public func set(index: Int, animated: Bool) {
        _ = enqueueTransitions()
        guard queuedTransitions.isEmpty, !controller.arrangedObjects.isEmpty else { return }
        let index = min(max(0, index), controller.arrangedObjects.count - 1)
        if animated {
            NSAnimationContext.runAnimationGroup({ _ in
                controller.animator().selectedIndex = index
            }) {
                self.pageControllerDidEndLiveTransition(self.controller)
            }
        } else {
            let updated = controller.selectedIndex != index
            if updated {
                controller.selectedIndex = index
                pageControllerDidEndLiveTransition(controller, force: true)
            } else if currentController == nil {
                selectedIndex.set(index)
                pageControllerDidEndLiveTransition(controller, force: false)
            }
            currentController = controller.selectedViewController
        }
        if hasInited {
            Self.requestNeighbors(in: controller.arrangedObjects, selectedIndex: controller.selectedIndex, including: index) {
                self.item(for: $0).request()
            }
        }
    }

    public func pageController(_ pageController: NSPageController, prepare viewController: NSViewController, with object: Any?) {
        guard let object, let view = controller.pages.object(forKey: viewController) else { return }
        viewController.representedObject = view
        let item = item(for: object)
        view.contentSize = item.sizeValue
        view.view.minMagnify = item.minMagnify
        view.view.maxMagnify = item.maxMagnify
        item.size.set(.single(item.sizeValue))
        item.view.set(.single(view.contentView))
    }

    public func pageControllerWillStartLiveTransition(_ pageController: NSPageController) {
        lockedTransition = true
        captionPanel?.view._change(opacity: 0)
        startItem = selectedItem
        Self.requestNeighbors(in: pageController.arrangedObjects, selectedIndex: pageController.selectedIndex) {
            self.item(for: $0).request()
        }
    }

    public func pageControllerDidEndLiveTransition(_ pageController: NSPageController, force: Bool) {
        let previousView = controller.pages.object(forKey: currentController)
        let item = item(at: pageController.selectedIndex)
        let nextHasCaption = item.caption != nil || item.photoCaption != nil

        captionFadeGeneration &+= 1
        let fadeGeneration = captionFadeGeneration
        if let captionView = captionPanel?.view {
            if nextHasCaption {
                captionView.layer?.removeAnimation(forKey: "opacity")
            } else {
                captionView._change(opacity: 0, animated: captionView.superview != nil, completion: { [weak self, weak captionView] completed in
                    guard let self else { return }
                    if shouldRemoveGalleryCaptionAfterFade(completed: completed, fadeGeneration: fadeGeneration, currentGeneration: self.captionFadeGeneration) {
                        captionView?.removeFromSuperview()
                    }
                })
            }
        }

        if startItem !== selectedItem || force {
            startItem?.disappear(for: previousView?.contentView)
            startItem = selectedItem
            pageController.completeTransition()
            if let controllerView = selectedMagnifyView, previousView !== controllerView || force {
                controllerView.hideOrShowControls(hasPrev: hasPrev, hasNext: hasNext, animated: !force)
                if hasInited { appearSelectedItem(for: controllerView.contentView) }
                controllerView.view.frame = pagerLayout().presentation
                magnifyDisposable.set(controllerView.magnifyUpdaterValue.start(next: { [weak self] value in
                    self?.captionPanel?.view.isHidden = value > 1.0
                    self?.livePhotoButton?.view.isHidden = value > 1.0
                }))
            }
        }

        let panel = nextHasCaption ? ensureCaptionPanel(context: item.context) : captionPanel
        if let panel, nextHasCaption {
            if let text = item.caption {
                text.measure(width: captionWidth(item))
                panel.show(message: text, animated: false)
            } else if let caption = item.photoCaption {
                caption.measure(width: captionWidth(item))
                panel.show(photo: caption)
            }
            controller.view.addSubview(panel.view)
            panel.view.setFrameSize(GalleryCaptionScroll.panelSize(content: panel.contentSize))
        } else if let panel {
            panel.view.removeFromSuperview()
            panel.clear()
        }

        if let video = item as? MGalleryVideoItem, let player = video.singleView() as? SVideoView {
            player.messageCaption = nextHasCaption ? panel : nil
        }

        if let photo = item.publicPhoto {
            if publicPhotoBadge == nil, let badge = GalleryPublicPhotoBadge(context: item.context) {
                publicPhotoBadge = badge
                controller.view.addSubview(badge.view)
                badge.onActivate = { [weak self] in self?.gotoLastItem() }
            }
            publicPhotoBadge?.update(image: photo.image, peer: photo.peer)
        } else if let badge = publicPhotoBadge {
            performSubviewRemoval(badge.view, animated: true)
            publicPhotoBadge = nil
        }

        if let message = item.entry.message, let adAttribute = message.adAttribute {
            if adButton == nil, !adAttribute.buttonText.isEmpty, let button = GallerySponsoredButton(context: item.context) {
                adButton = button
                controller.view.addSubview(button.view)
            }
            if let button = adButton {
                button.onActivate = { [weak self] in self?.interactions.invokeAd(message.id.peerId, adAttribute) }
                button.update(title: adAttribute.buttonText)
            }
        } else {
            removeSponsoredButton()
        }
        GalleryControlsOverlayLayout.place(badge: publicPhotoBadge?.view, caption: nextHasCaption ? panel?.view : nil,
                                           in: pager, above: controlsView, isPhotoCaption: item.photoCaption != nil, sponsored: adButton, policy: interactionPolicy)

        if let item = item as? MGalleryPhotoItem, item.isLivePhoto {
            if livePhotoButton == nil, let badge = GalleryLivePhotoBadge(context: item.context) {
                livePhotoButton = badge
                controller.view.addSubview(badge.view)
            }
            if let badge = livePhotoButton {
                badge.onActivate = { [weak item] in item?.toggleLivePlayback() }
                badge.update(isPlaying: item.isLivePlaying)
                livePhotoButtonDisposable.set(item.livePlayingValue.start(next: { [weak badge] in badge?.update(isPlaying: $0) }))
                let rect = pagerLayout(for: item.sizeValue).presentation
                badge.view.setFrameOrigin(interactionPolicy.liveBadgeOrigin(frame: rect, height: badge.view.frame.height))
            }
        } else {
            removeLivePhotoButton()
        }
        configureTextAutohide(for: selectedMagnifyView)
    }

    private func removeSponsoredButton() {
        guard let button = adButton else { return }
        performSubviewRemoval(button.view, animated: true)
        adButton = nil
    }

    private func removeLivePhotoButton() {
        guard let badge = livePhotoButton else { return }
        livePhotoButtonDisposable.set(nil)
        performSubviewRemoval(badge.view, animated: true)
        livePhotoButton = nil
    }

    private func startLivePhotoHold(_ event: NSEvent) {
        _ = finishLivePhotoHold()
        guard let item = selectedItem as? MGalleryPhotoItem, item.isLivePhoto, !item.isLivePlaybackActive, !LoomModals.has(in: window),
              let magnify = selectedMagnifyView, magnify.magnify == 1.0, magnify.recognition?.hasRecognition != true,
              event.locationInWindow.x > 80 && event.locationInWindow.x < window.frame.width - 80,
              magnify.mouseInContent else { return }
        let hitTestView = window.contentView?.hitTest(event.locationInWindow)
        if hitTestView is LoomAttributedText || magnify.hitsProgress(at: event.locationInWindow) { return }
        if let hitTestView {
            let overlays = [controlsView, captionPanel?.view, adButton?.view, livePhotoButton?.view, publicPhotoBadge?.view].compactMap { $0 }
            if overlays.contains(where: { hitTestView === $0 || hitTestView.isDescendant(of: $0) }) { return }
        }
        livePhotoHoldLocation = event.locationInWindow
        livePhotoHoldTimer = SwiftSignalKit.Timer(timeout: 0.3, repeat: false, completion: { [weak self, weak item] in
            guard let self, let item else { return }
            self.livePhotoHoldTimer = nil
            self.livePhotoHoldItem = item
            item.setLivePlayback(true)
        }, queue: .mainQueue())
        livePhotoHoldTimer?.start()
    }

    private func cancelPendingLivePhotoHold(_ event: NSEvent) {
        guard let timer = livePhotoHoldTimer, let location = livePhotoHoldLocation,
              abs(location.x - event.locationInWindow.x) >= 10 || abs(location.y - event.locationInWindow.y) >= 10 else { return }
        timer.invalidate()
        livePhotoHoldTimer = nil
        livePhotoHoldLocation = nil
    }

    private func finishLivePhotoHold() -> Bool {
        livePhotoHoldTimer?.invalidate()
        livePhotoHoldTimer = nil
        livePhotoHoldLocation = nil
        guard let item = livePhotoHoldItem else { return false }
        livePhotoHoldItem = nil
        item.setLivePlayback(false)
        return true
    }

    private func captionWidth(_ item: MGalleryItem) -> CGFloat {
        CGFloat(interactionPolicy.decide("pagerCaptionWidth", .double(item.sizeValue.width), .double(item.pagerSize.width)).asDouble ?? 0)
    }

    private func toggleQuoteBlock(_ index: Int) {
        guard let panel = captionPanel, let caption = selectedItem?.caption else { return }
        let prevSize = panel.contentSize
        caption.toggle(index)
        panel.fold(to: GalleryCaptionFold.target(base: panel.layoutFrame, delta: caption.size.height - prevSize.height))
    }

    public func pageControllerDidEndLiveTransition(_ pageController: NSPageController) {
        pageControllerDidEndLiveTransition(pageController, force: false)
        currentController = pageController.selectedViewController
        lockedTransition = false
    }

    public func pageController(_ pageController: NSPageController, didTransitionTo object: Any) {
        if pageController.selectedIndex >= 0 && pageController.selectedIndex < pageController.arrangedObjects.count {
            selectedIndex.set(pageController.selectedIndex)
        }
    }

    public func pageController(_ pageController: NSPageController, identifierFor object: Any) -> NSPageController.ObjectIdentifier { item(for: object).identifier }

    private func pagerLayout(for itemSize: CGSize? = nil) -> (available: CGRect, presentation: CGRect, media: CGSize) {
        interactionPolicy.pagerLayout(frame: frame, viewport: view.frame.size, insets: contentInset, item: itemSize)
    }

    public var contentFrame: NSRect { pagerLayout().available }

    public func pageController(_ pageController: NSPageController, frameFor object: Any?) -> NSRect {
        guard let object else { return view.bounds }
        return pagerLayout(for: item(for: object).sizeValue).presentation
    }

    public func pageController(_ pageController: NSPageController, viewControllerForIdentifier identifier: NSPageController.ObjectIdentifier) -> NSViewController {
        if let controller = cache.object(forKey: identifier as AnyObject) { return controller }
        let item = identifiers[identifier]!
        let magnify = GMagnifyView(item.singleView(), contentSize: item.sizeValue, progressContext: item.context as? LoomUIContextProviding, navigation: ensureNavigation(context: item.context), fillFrame: { [weak self] _ in
            self?.pagerLayout().presentation ?? .zero
        }, prevAction: { [weak self] in self?.prev() }, nextAction: { [weak self] in self?.next() },
           hasPrev: { [weak self] in self?.hasPrev ?? false }, hasNext: { [weak self] in self?.hasNext ?? false },
           dismiss: { [weak self] in
               if let event = Platform.current.input.nativeEvent { _ = self?.interactions.dismiss(event) }
           })
        magnify.view.setAccessibilityElement(Platform.accessibilityTreeEnabled)
        magnify.view.setAccessibilityLabel(item.accessibilityText)
        magnify.view.setAccessibilityRole(item.accessibilityIsVideo ? .group : .image)
        magnify.recognition = GalleryRecognition(item)
        magnify.recognition?.openLink = { [weak self] in self?.interactions.openLink($0) }
        item.magnify.set(magnify.magnifyUpdaterValue |> deliverOnPrepareQueue)
        if hasInited { item.request() }
        magnify.updateStatus(item.status)
        let controller = self.controller.makePage(magnify)
        cache.setObject(controller, forKey: identifier as AnyObject)
        return controller
    }

    public var frame: NSRect { view.frame }
    public func item(for object: Any) -> MGalleryItem { object as! MGalleryItem }

    public func select(by item: MGalleryItem) {
        if let index = index(for: item), !lockedTransition { set(index: index, animated: false) }
    }

    public func index(for item: MGalleryItem) -> Int? {
        controller.arrangedObjects.firstIndex { ($0 as? MGalleryItem)?.stableId == item.stableId }
    }

    public func item(at index: Int) -> MGalleryItem { controller.arrangedObjects[index] as! MGalleryItem }

    public var selectedItem: MGalleryItem? {
        controller.arrangedObjects.isEmpty ? nil : controller.arrangedObjects[controller.selectedIndex] as? MGalleryItem
    }

    public func copySelectedText() -> Bool { recognition?.copySelectedText() ?? false }
    public var selectedText: String? { recognition?.selectedText }
    public var recognition: GalleryRecognition? { selectedMagnifyView?.recognition }

    private func revealPage(_ selectedView: GMagnifyView?) {
        selectedView?.view.isHidden = false
        hasInited = true
        appearSelectedItem(for: selectedView?.contentView)
    }

    var canPresent: Bool { selectedItem != nil && selectedMagnifyView?.view.window === window && !view.bounds.isEmpty }

    func animateIn(direct: Bool = false, from: (AnyHashable) -> InteractionContentAnchor?) {
        navigationInstalled = true
        if let navigation = ensureNavigation(context: selectedItem?.context), navigation.view.superview == nil { window.contentView?.addSubview(navigation.view) }
        captionPanel?.view._change(opacity: 0, animated: false)
        guard let selectedView = selectedMagnifyView, let item = selectedItem else { return }
        item.request()
        lockedTransition = true
        if !direct, let anchor = from(item.stableId), anchor.isAttached {
            selectedView.view.isHidden = true
            ioDisposabe.set((item.image.get() |> take(1) |> timeout(0.7, queue: Queue.mainQueue(), alternate: .single(.image(nil, nil)))).start(next: { [weak self, weak selectedView] value in
                guard let self else { return }
                let layout = self.pagerLayout(for: item.sizeValue)
                let newRect = layout.presentation
                selectedView?.contentSize = layout.media
                if value.hasValue, !newRect.isEmpty, let source = anchor.resolve(),
                   let oldRect = source.frame(in: self.view), let copyView = source.snapshotView() {
                    self.animate(oldRect: oldRect, newRect: newRect, opening: true, context: item.context, contents: value, copyView: copyView, completion: { [weak self, weak selectedView] in
                        self?.revealPage(selectedView)
                    }, stableId: item.stableId)
                } else {
                    self.revealPage(selectedView)
                    self.lockedTransition = false
                }
            }))
        } else {
            selectedView.view.swapView(selectedView.contentView)
            revealPage(selectedView)
            lockedTransition = false
            window.applyResponderIfNeeded()
        }
    }

    private func morphScreen(context: any AccountContextProtocol) -> LoomEmbeddedScreen? {
        if let morph { return morph }
        guard let environment = (context as? LoomUIContextProviding)?.loomUI,
              let screen = LoomEmbeddedScreen(.bundled(id: "gallery.morph", bundle: .module), environment: environment, account: nil,
                                              frame: CGRect(x: 0, y: 0, width: 1, height: 1), automaticallyUpdatesAppearance: false,
                                              prefetchImages: false, rendersInitially: false) else { return nil }
        morph = screen
        return screen
    }

    private static func morphRect(_ rect: NSRect) -> Value {
        .record(["x": .double(Double(rect.minX)), "y": .double(Double(rect.minY)), "w": .double(Double(rect.width)), "h": .double(Double(rect.height))])
    }

    private func animate(oldRect: NSRect, newRect: NSRect, opening: Bool, context: any AccountContextProtocol, contents: GPreviewValue, copyView: NSView, completion: @escaping () -> Void, stableId: AnyHashable, addAccesoryOnCopiedView: (((AnyHashable?, NSView)) -> Void)? = nil) {
        lockedTransition = true
        let newView = NSView(frame: newRect)
        newView.wantsLayer = true
        newView.layer?.contents = contents.image

        addAccesoryOnCopiedView?((stableId, copyView))
        copyView.frame = NSRect(origin: oldRect.origin, size: opening ? oldRect.size : newRect.size)
        copyView.wantsLayer = true
        view.addSubview(newView)
        view.addSubview(copyView)

        var finished = false
        let finish: () -> Void = { [weak self, weak copyView, weak newView] in
            guard !finished else { return }
            finished = true
            if !opening || self?.isClosing == false { completion() }
            self?.lockedTransition = false
            newView?.removeFromSuperview()
            copyView?.removeFromSuperview()
        }
        guard let morph = morphScreen(context: context), morph.handle("run", [Self.morphRect(oldRect), Self.morphRect(newRect), .bool(opening)]) else {
            finish()
            return
        }
        morph.view.mirrorKeyframes(of: "galleryMorphPage", onto: newView, holdsLastFrame: true)
        if !morph.view.mirrorKeyframes(of: "galleryMorphCopy", onto: copyView, holdsLastFrame: true, completesWhenCut: true, completion: finish) { finish() }
        morph.view.forgetKeyframeMirrors()
        if !finished { DispatchQueue.main.asyncAfter(deadline: .now() + 1, execute: finish) }
    }

    public func animateOut(to: @escaping (AnyHashable) -> InteractionContentAnchor?, completion: (((Bool, AnyHashable?)) -> Void)? = nil, addAccesoryOnCopiedView: (((AnyHashable?, NSView)) -> Void)? = nil) {
        lockedTransition = true
        captionPanel?.view._change(opacity: 0, animated: true)
        if let badge = publicPhotoBadge {
            performSubviewRemoval(badge.view, animated: true)
            publicPhotoBadge = nil
        }
        removeSponsoredButton()
        _ = finishLivePhotoHold()
        removeLivePhotoButton()

        guard let selectedView = selectedMagnifyView, let item = selectedItem else {
            view._change(opacity: 0, completion: { _ in completion?((false, nil)) })
            return
        }
        item.disappear(for: selectedView.contentView)
        guard let anchor = to(item.stableId), anchor.isAttached else {
            view._change(opacity: 0, completion: { _ in completion?((false, item.stableId)) })
            return
        }
        ioDisposabe.set((item.image.get() |> take(1) |> timeout(0.1, queue: Queue.mainQueue(), alternate: .single(.image(nil, nil)))).start(next: { [weak self, weak selectedView, weak item] value in
            guard let self, let item else { return }
            let oldRect = self.pagerLayout(for: item.sizeValue).presentation
            guard value.hasValue, !oldRect.isEmpty, let source = anchor.resolve(),
                  let newRect = source.frame(in: self.view), let copyView = source.snapshotView() else {
                self.view._change(opacity: 0, completion: { _ in completion?((false, item.stableId)) })
                return
            }
            selectedView?.view.isHidden = true
            self.animate(oldRect: oldRect, newRect: newRect, opening: false, context: item.context, contents: value, copyView: copyView, completion: { [weak item] in
                if let item { completion?((true, item.stableId)) }
            }, stableId: item.stableId, addAccesoryOnCopiedView: addAccesoryOnCopiedView)
        }))
    }

    deinit {
        window.removeAllHandlers(for: self)
        [ioDisposabe, autohideTextDisposable, magnifyDisposable, indexDisposable, livePhotoButtonDisposable].forEach { $0.dispose() }
        livePhotoHoldTimer?.invalidate()
        cache.removeAllObjects()
    }
}
