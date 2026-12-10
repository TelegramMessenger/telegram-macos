import Cocoa
import InputTextView
import InputDataUI
import LoomCore
import LoomUI
import TGUIKit
import SwiftSignalKit
import AVFoundation
import AVKit
import TelegramCore
import TextRecognizing
import Postbox
import Localization
import TelegramTheme
import TelegramContext
import TelegramUtils
import ChatModeTypes
import ChatHistoryModel
import LocalAnimations
import TelegramMediaImages
import MediaFetchPolicy
import MediaFileSaving
import MessageUtils
import ColorPalette
import InAppSettings
import FoundationUtils
import ObjcUtils

fileprivate class GMagnifyView : MagnifyView  {
    private var progressView: RadialProgressView?

    var accessibilityText: String?
    var accessibilityIsVideo = false

    override func isAccessibilityElement() -> Bool {
        return TGUIKitAccessibility.isEnabled && accessibilityText != nil
    }

    override func accessibilityRole() -> NSAccessibility.Role? {
        guard isAccessibilityElement() else {
            return super.accessibilityRole()
        }
        return accessibilityIsVideo ? .group : .image
    }

    override func accessibilityLabel() -> String? {
        return accessibilityText ?? super.accessibilityLabel()
    }

    override func accessibilityChildren() -> [Any]? {
        guard isAccessibilityElement(), !accessibilityIsVideo else {
            return super.accessibilityChildren()
        }
        return NSAccessibility.unignoredChildren(from: subviews).filter { ($0 as? NSAccessibilityProtocol)?.accessibilityRole() != .image }
    }

    private var recognitionView: NSView?
    public var recognition: GalleryRecognition? {
        didSet {
            self.recognitionView?.removeFromSuperview()
            if let recognition = recognition {
                self.recognitionView = recognition.view
                self.addSubview(recognition.view)
            }
        }
    }
    
    public override func layout() {
        super.layout()
        recognitionView?.frame = contentView.frame
    }
    
    fileprivate let statusDisposable = MetaDisposable()
    
    public var minX:CGFloat {
        if contentView.frame.minX > 0 {
            return frame.minX + contentView.frame.minX
        }
        return frame.minX
    }
    
    public override var isOpaque: Bool {
        return true
    }
    
    public override func scrollWheel(with event: NSEvent) {
        if magnify == 1.0 {
            superview?.scrollWheel(with: event)
        } else {
            super.scrollWheel(with: event)
        }
    }
    
    public func updateStatus(_ status: Signal<MediaResourceStatus, NoError>) {
        statusDisposable.set((status |> deliverOnMainQueue).start(next: { [weak self] status in
            self?.updateProgress(status)
        }))
    }
    private func updateProgress(_ status: MediaResourceStatus) {
        
        switch status {
        case let .Fetching(_, progress), let .Paused(progress):
            let existed = self.progressView != nil
            if self.progressView == nil {
                self.progressView = RadialProgressView()
                self.addSubview(self.progressView!)
                self.progressView!.center()
            }
            progressView?.setState(.ImpossibleFetching(progress: progress, force: false), animated: existed)
        case .Local:

            if let progressView = self.progressView {
                progressView.setState(.ImpossibleFetching(progress: 1, force: false), animated: true)
                self.progressView = nil
                progressView.layer?.animateAlpha(from: 1, to: 0, duration: 0.25, timingFunction: .linear, removeOnCompletion: false, completion: { [weak progressView] complete in
                    if complete {
                        progressView?.removeFromSuperview()
                    }
                })
            }
        case .Remote:
            let existed = self.progressView != nil
            if self.progressView == nil {
                self.progressView = RadialProgressView()
                self.addSubview(self.progressView!)
                self.progressView!.center()
            }
            progressView?.setState(.Remote, animated: existed)
        }
        
        progressView?.userInteractionEnabled = status != .Local
    }
    
    public override func mouseInside() -> Bool {
        return super.mouseInside()
    }
    
    deinit {
        statusDisposable.dispose()
    }
    
    private let fillFrame:(GMagnifyView)->NSRect
    private let prevAction:()->Void
    private let nextAction:()->Void
    private let hasPrev:()->Bool
    private let hasNext:()->Bool
    private let dismiss:()->Void
    private let navigation: GalleryNavigationArrows?
    public init(_ contentView: NSView, contentSize: NSSize, navigation: GalleryNavigationArrows?, fillFrame:@escaping(GMagnifyView)->NSRect, prevAction: @escaping()->Void, nextAction:@escaping()->Void, hasPrev: @escaping()->Bool, hasNext:@escaping()->Bool, dismiss:@escaping()->Void) {
        self.fillFrame = fillFrame
        self.prevAction = prevAction
        self.nextAction = nextAction
        self.navigation = navigation
        self.hasPrev = hasPrev
        self.hasNext = hasNext
        self.dismiss = dismiss
        super.init(contentView, contentSize: contentSize)
        navigation?.reset()
    }
    
    public override var contentSize: NSSize {
        didSet {
            if frame.origin != NSZeroPoint {
                self.frame = fillFrame(self)
            }
        }
    }
    
    
    public override func mouseUp(with theEvent: NSEvent) {
        let point = convert(theEvent.locationInWindow, from: nil)

        if point.x > frame.width - 80 && self.hasNext() {
            nextAction()
        } else if point.x < 80 && self.hasPrev() {
            prevAction()
        } else if let recognition = recognition, recognition.hasSelectedText {
            return
        } else {
            dismiss()
        }
    }
    
    public func hideOrShowControls(hasPrev: Bool, hasNext: Bool, animated: Bool) {
        guard let window = window as? Window, let navigation else {return}
        
        let point = convert(window.mouseLocationOutsideOfEventStream, from: nil)
        let visibility = GalleryNavigationVisibility(pointerX: point.x, width: frame.width, hasPrev: hasPrev, hasNext: hasNext)
        navigation.update(hasPrev: hasPrev, hasNext: hasNext, showPrev: visibility.prev, showNext: visibility.next, animated: animated)
    }
    
    public override func add(magnify: CGFloat, for location: NSPoint, animated: Bool) {
        super.add(magnify: magnify, for: location, animated: animated)
        if self.magnify != 1 {
            recognition?.cancelSelection()
        }
    }
    
    public override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        progressView?.center()
    }
    
    public required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
}

public class GalleryPageView : NSView {
    public init() {
        super.init(frame:NSZeroRect)
        self.wantsLayer = true
    }
    
    public override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
    }

    
    public required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
}

private final class PageController : NSPageController {
    
    #if !APP_STORE
    @objc(_updateTemplateImageCache) func skipTemplateImageCache() {
    }
    #endif
    
    deinit {
        var bp:Int = 0
        bp += 1
    }
    
    public override func scrollWheel(with event: NSEvent) {
        super.scrollWheel(with: event)
    }
}

enum GalleryControlsOverlayLayout {
    static func place(badge: NSView?, caption: NSView?, in pager: GalleryPageView, above controls: NSView?) {
        let spacing: CGFloat = 10
        let bottom = controls.map { $0.convert($0.bounds, to: pager).maxY + spacing } ?? 100
        badge?.centerX(y: bottom)
        caption?.centerX(y: badge.map { $0.frame.maxY + spacing } ?? bottom)
    }
}

public class GalleryPageController : NSObject, NSPageControllerDelegate {

    private let controller:PageController = PageController()
    private let ioDisposabe:MetaDisposable = MetaDisposable()
    private var identifiers:[NSPageController.ObjectIdentifier:MGalleryItem] = [:]
    private var cache:NSCache<AnyObject, NSViewController> = NSCache()
    private var queuedTransitions:[UpdateTransition<MGalleryItem>] = []
    public let contentInset:NSEdgeInsets
    public private(set) var lockedTransition:Bool = false {
        didSet {
            if !lockedTransition {
                _ = enqueueTransitions()
            }
        }
    }
    private var startItem: MGalleryItem?
    public let view:GalleryPageView = GalleryPageView()
    private var captionPanel: GalleryCaptionPanel?
    private var publicPhotoBadge: GalleryPublicPhotoBadge?
    private var adButton: GallerySponsoredButton?
    private var livePhotoButton: GalleryLivePhotoBadge?
    private let livePhotoButtonDisposable = MetaDisposable()
    private var livePhotoHoldTimer: SwiftSignalKit.Timer?
    private var livePhotoHoldLocation: NSPoint?
    private weak var livePhotoHoldItem: MGalleryPhotoItem?
    private let window:Window
    private let autohideTextDisposable = MetaDisposable()
    private let magnifyDisposable = MetaDisposable()
    public let selectedIndex:ValuePromise<Int> = ValuePromise(ignoreRepeated: false)
    let thumbsControl = GalleryThumbsLoomLibrary()
    weak var controlsView: NSView?
    private let indexDisposable = MetaDisposable()
    fileprivate let reversed: Bool
    private let navigationFrame: NSRect
    private var navigation: GalleryNavigationArrows?
    private var navigationInstalled = false
    
    private var hasInited: Bool = false
    
    public var transition: ((@escaping(UpdateTransition<MGalleryItem>, MGalleryItem?) -> Void) -> Void)!

    private var transitionCallFunc: ((UpdateTransition<MGalleryItem>, MGalleryItem?) -> Void)?
    private let interactions: GalleryInteractions
    public init(frame:NSRect, contentInset:NSEdgeInsets, interactions:GalleryInteractions, window:Window, reversed: Bool) {
        self.contentInset = contentInset
        self.window = window
        self.reversed = reversed
        self.interactions = interactions
        self.navigationFrame = NSMakeRect(0, 0, frame.width, frame.height)
        super.init()
        
        self.transition = { [weak self] transitionCallFunc in
            self?.transitionCallFunc = transitionCallFunc
        }
        
        indexDisposable.set((selectedIndex.get()).start(next: { [weak self] index in
            guard let `self` = self else {return}
            
            let transition = self.thumbsControl.layoutItems(with: self.items, selectedIndex: index, animated: true)
            self.transitionCallFunc?(transition, self.selectedItem)
            self.releaseDistantItems(around: index)
        }))
        
        cache.countLimit = 10
        
        var dragged: NSPoint? = nil
        
        window.set(mouseHandler: { [weak self] event -> KeyHandlerResult in
            guard let `self` = self, !hasModals(self.window) else {return .rejected}
            
            if self.finishLivePhotoHold() {
                dragged = nil
                return .invoked
            }
            
            guard let view = self.controller.selectedViewController?.view as? GMagnifyView else {
                return .rejected
            }
            
            if let view = view.contentView as? SVideoView, view.containsControls(at: event.locationInWindow) {
                dragged = nil
                return .invokeNext
            }
            
            if let _dragged = dragged {
                let difference = NSMakePoint(abs(_dragged.x - event.locationInWindow.x), abs(_dragged.y - event.locationInWindow.y))
                if difference.x >= 10 || difference.y >= 10 {
                    dragged = nil
                    if let recognition = view.recognition, recognition.hasRecognition {
                        return .invokeNext
                    } else {
                        return .invoked
                    }
                }
            }
            dragged = nil
            
            let point = self.controller.view.convert(event.locationInWindow, from: nil)
            let hitTestView = self.window.contentView?.hitTest(event.locationInWindow)

            if let captionBlock = hitTestView as? GalleryMessageCaptionBlock {
                captionBlock.mouseUp(with: event)
                return .invoked
            } else if let textView = hitTestView as? TextView {
                textView.mouseUp(with: event)
                return .invoked
            } else if let panel = self.captionPanel, panel.containsContent(at: event.locationInWindow) {
                panel.view.mouseUp(with: event)
                return .invoked
            } else if let view = self.publicPhotoBadge?.view, NSPointInRect(point, view.frame) {
                return .invokeNext
            } else if let view = self.adButton?.view, NSPointInRect(point, view.frame) {
                return .invokeNext
            } else if let view = self.livePhotoButton?.view, !view.isHidden, NSPointInRect(point, view.frame) {
                return .invokeNext
            }
            if let recognitionView = view.recognition?.view, let hitTestView, hitTestView !== recognitionView, hitTestView.isDescendant(of: recognitionView) {
                return .rejected
            }
            if let window = view.window as? Window, self.controller.view._mouseInside() {
                guard event.locationInWindow.x > 80 && event.locationInWindow.x < window.frame.width - 80 else {
                    view.mouseUp(with: event)
                    return .invoked
                }
                
                if let recognition = view.recognition {
                    if recognition.hasSelectedText {
                        recognition.cancelSelection()
                        return .invoked
                    }
                }
                
                if (hitTestView is Control || self.thumbsControl.contains(hitTestView, at: event.locationInWindow)) && hitTestView != view.recognition?.view {
                    return .rejected
                }
                if hasPictureInPicture {
                    return .rejected
                }
                
                _ = interactions.dismiss(event)
                return .invoked
            }
            return .invokeNext
        }, with: self, for: .leftMouseUp)
        
        
        window.set(mouseHandler: { [weak self] event -> KeyHandlerResult in
            dragged = nil
            self?.startLivePhotoHold(event)
            return .rejected
        }, with: self, for: .leftMouseDown)
    
        window.set(mouseHandler: { [weak self] event -> KeyHandlerResult in
            self?.cancelPendingLivePhotoHold(event)
            guard dragged == nil else {return .rejected}
            dragged = event.locationInWindow
            return .rejected
        }, with: self, for: .leftMouseDragged)
        
        window.set(responder: { [weak self] () -> NSResponder? in
            return self?.controller.selectedViewController?.view
        }, with: self, priority: .high)
        
        window.set(mouseHandler: { [weak self] event -> KeyHandlerResult in
            if let strongSelf = self {
                if strongSelf.lockedTransition {
                    return .invoked
                } else if event.modifierFlags.contains(.command), !hasModals(strongSelf.window), let view = strongSelf.controller.selectedViewController?.view as? MagnifyView {
                    if event.momentumPhase.isEmpty {
                        view.zoom(scrollEvent: event)
                    }
                    return .invoked
                } else {
                    return .invokeNext
                }
            }
            return .invoked
        }, with: self, for: .scrollWheel)
        
        window.set(mouseHandler: { [weak self] event -> KeyHandlerResult in
            guard let `self` = self else {return .rejected}
            
            let view = self.controller.selectedViewController?.view as? MagnifyView

            if let view = view {
                let point = view.convert(event.locationInWindow, from: nil)
                
                if let captionView = self.captionPanel?.view {
                    var points:[NSPoint] = []
                    
                    points.append(NSMakePoint(captionView.frame.minX, captionView.frame.minY))
                    
                    points.append(NSMakePoint(captionView.frame.maxX, captionView.frame.minY))

                    points.append(NSMakePoint(captionView.frame.maxX, captionView.frame.maxY))

                    points.append(NSMakePoint(captionView.frame.minX, captionView.frame.maxY))

                    points.append(NSMakePoint(captionView.frame.midX, captionView.frame.midY))

                    
                    var min_dst = point.distance(p2: points[0])
                    for i in 1 ..< points.count {
                        let dst = point.distance(p2: points[i])
                        if dst < min_dst {
                            min_dst = dst
                        }
                    }
                    
                    let max_dst: CGFloat = max(150, captionView.frame.height)
                    
                    if min_dst < max_dst {
                        self.autohideTextDisposable.set(nil)
                        if self.lockedTransition == false {
                            captionView._change(opacity: 1.0)
                        }
                    } else {
                        if self.lockedTransition == false {
                            captionView._change(opacity: 0.0)
                        }
                    }
                }
            }

            self.configureTextAutohide()

            
            (self.controller.selectedViewController?.view as? GMagnifyView)?.hideOrShowControls(hasPrev: self.hasPrev, hasNext: self.hasNext, animated: true)
            return .rejected
        }, with: self, for: .mouseMoved)
        
        
        window.set(mouseHandler: { [weak self] (_) -> KeyHandlerResult in
            if let view = self?.controller.selectedViewController?.view as? GMagnifyView, let window = view.window {
                
                let point = window.mouseLocationOutsideOfEventStream
                let hitTestView = window.contentView?.hitTest(point)
                if view.contentView == hitTestView || hitTestView == view.recognition?.view {
                    if let event = Control.currentInteractionEvent, let menu = interactions.contextMenu() {
                        AppMenu.show(menu: menu, event: event, for: view)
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
        if let navigation {
            return navigation
        }
        guard let context, let navigation = GalleryNavigationArrows(context: context, frame: navigationFrame) else {
            return nil
        }
        navigation.onPrev = { [weak self] in
            self?.prev()
        }
        navigation.onNext = { [weak self] in
            self?.next()
        }
        navigation.updateAvailability(hasPrev: hasPrev, hasNext: hasNext)
        self.navigation = navigation
        if navigationInstalled, let content = window.contentView, navigation.view.superview == nil {
            content.addSubview(navigation.view)
        }
        return navigation
    }

    private func ensureCaptionPanel(context: any AccountContextProtocol) -> GalleryCaptionPanel? {
        if let captionPanel {
            return captionPanel
        }
        guard let panel = GalleryCaptionPanel(context: context) else {
            return nil
        }
        panel.view._change(opacity: 0, animated: false)
        panel.revealBlockAtIndex = { [weak self] index in
            self?.toggleQuoteBlock(index)
        }
        captionPanel = panel
        return panel
    }

    private func releaseDistantItems(around index: Int) {
        for (itemIndex, item) in self.items.enumerated() where abs(itemIndex - index) > 1 {
            item.releaseResources()
        }
    }

    private func configureTextAutohide() {
        let view = controller.selectedViewController?.view as? MagnifyView
        if let panel = captionPanel, panel.hasContent, panel.view.superview != controller.view {
            panel.view.removeFromSuperview()
            controller.view.addSubview(panel.view)
        }
        if let view = publicPhotoBadge?.view, view.superview != nil {
            view.removeFromSuperview()
            controller.view.addSubview(view)
        }
        if let view = adButton?.view, view.superview != nil {
            view.removeFromSuperview()
            controller.view.addSubview(view)
        }
        if let view = livePhotoButton?.view, view.superview != nil {
            view.removeFromSuperview()
            controller.view.addSubview(view)
        }
        autohideTextDisposable.set((Signal<Void, NoError>.single(Void()) |> delay(view?.mouseInContent == true ? 5.0 : 1.5, queue: Queue.mainQueue())).start(next: { [weak self] in
            guard let `self` = self else {
                return
            }
            if let view = self.captionPanel?.view {
                view._change(opacity: view._mouseInside() ? 1 : 0)
            }
        }))
    }
    
    private var isClosing: Bool = false

    public func prepareForShow() {
        isClosing = false
    }

    public func prepareForClose() {
        isClosing = true
    }

    private func appearSelectedItem(for view: NSView?) {
        guard !isClosing else {
            return
        }
        selectedItem?.appear(for: view)
    }

    public var items: [MGalleryItem] {
        return controller.arrangedObjects.map {$0 as! MGalleryItem}
    }
    
    private var afterTransaction:(()->Void)? = nil
    
    public func merge(with transition:UpdateTransition<MGalleryItem>, afterTransaction:(()->Void)? = nil) -> Bool {
        queuedTransitions.append(transition)
        self.afterTransaction = afterTransaction
        return enqueueTransitions()
    }
    
    public var isFullScreen: Bool {
        if let view = controller.selectedViewController?.view as? MagnifyView {
            if view.contentView.window !== window {
                return true
            }
        }
        return false
    }
    
    public func exitFullScreen() {
        self.selectedItem?.toggleFullScreen()
    }
    
    public func toggleFullScreen() {
        self.selectedItem?.toggleFullScreen()
    }
    
    public var itemView:NSView? {
        return (controller.selectedViewController?.view as? MagnifyView)?.contentView
    }
    
    public func enqueueTransitions() -> Bool {
        if !lockedTransition {
            
            let wasInited = !controller.arrangedObjects.isEmpty
            let item: MGalleryItem? = !controller.arrangedObjects.isEmpty ? self.item(at: controller.selectedIndex) : nil
            let animated = !self.items.isEmpty
            
            var items:[MGalleryItem] = controller.arrangedObjects as! [MGalleryItem]
            items = reversed ? items.reversed() : items
            while !queuedTransitions.isEmpty {
                let transition = queuedTransitions[0]
                
                let searchItem:(AnyHashable, [MGalleryItem])->MGalleryItem? = { stableId, items in
                    for item in items {
                        if item.stableId == stableId {
                            return item
                        }
                    }
                    return nil
                }
                
                var removedItems: [MGalleryItem] = []
                for rdx in transition.deleted.reversed() {
                    if items.count > rdx {
                        let item = items[rdx]
                        identifiers.removeValue(forKey: item.identifier)
                        cache.removeObject(forKey: item.identifier as AnyObject)
                        removedItems.append(item)
                        items.remove(at: rdx)
                    }
                }
                for (idx,item) in transition.inserted {
                    let item = searchItem(item.stableId, items) ?? searchItem(item.stableId, removedItems) ?? item
                    identifiers[item.identifier] = item
                    items.insert(item, at: min(idx, items.count))
                }
                for (idx,item) in transition.updated {
                    let item = searchItem(item.stableId, items) ?? item
                    identifiers[item.identifier] = item
                    cache.removeObject(forKey: item.identifier as AnyObject)
                    if idx < items.count {
                        items[idx] = item
                    }
                }
                queuedTransitions.removeFirst()
            }
            
            items = reversed ? items.reversed() : items
            
            if self.items != items {
                
                if items.count > 0 {
                    
                    let previousSelected = self.selectedItem
                    
                    controller.arrangedObjects = items
                    controller.completeTransition()
                    
                    if let item = item {
                        for i in 0 ..< items.count {
                            if item.identifier == items[i].identifier {
                                if controller.selectedIndex != i {
                                    controller.selectedIndex = i
                                }
                                break
                            }
                        }
                    }
                    if wasInited {
                        items[controller.selectedIndex].request(immediately: false)
                        if previousSelected != self.selectedItem {
                            self.appearSelectedItem(for: controller.selectedViewController?.view)
                        }
                    }
                }
                if wasInited {
                    transitionCallFunc?(self.thumbsControl.layoutItems(with: self.items, selectedIndex: controller.selectedIndex, animated: animated), selectedItem)
                }
            }
            if let item = selectedItem {
                (controller.selectedViewController?.view as? GMagnifyView)?.updateStatus(item.status)
            }
            navigation?.updateAvailability(hasPrev: hasPrev, hasNext: hasNext)
            afterTransaction?()

            return items.isEmpty
        }
        return false
    }
    
    public var hasNext: Bool {
        return controller.selectedIndex < controller.arrangedObjects.count - 1
    }
    public var hasPrev: Bool {
        return controller.selectedIndex > 0
    }
    
    public var boundaryReached: ((Bool) -> Void)?

    public func next() {
        if !lockedTransition, !controller.arrangedObjects.isEmpty {
            if let item = self.selectedItem as? MGalleryVideoItem, item.isFullscreen {
                return
            }
            if controller.selectedIndex >= controller.arrangedObjects.count - 1 {
                boundaryReached?(false)
            }
            let item = self.item(at: min(controller.selectedIndex + 1, controller.arrangedObjects.count - 1))
            item.request()
            
            if let index = self.items.firstIndex(of: item) {
                self.set(index: index, animated: false)
            }
        }
    }
    
    public func prev() {
        if !lockedTransition, !controller.arrangedObjects.isEmpty {
            if let item = self.selectedItem as? MGalleryVideoItem, item.isFullscreen {
                return
            }
            if controller.selectedIndex <= 0 {
                boundaryReached?(true)
            }
            let item = self.item(at: max(controller.selectedIndex - 1, 0))
            item.request()
            if let index = self.items.firstIndex(of: item) {
                self.set(index: index, animated: false)
            }
        }
    }
    
    public var currentIndex: Int {
        return controller.selectedIndex
    }
    
    public func zoomIn() {
        if let magnigy = controller.selectedViewController?.view as? MagnifyView {
            magnigy.zoomIn()
        }
    }
    
    public func zoomOut() {
        if let magnigy = controller.selectedViewController?.view as? MagnifyView {
            magnigy.zoomOut()
        }
    }
    
    private func gotoLastItem() {
        if !lockedTransition {
            if let item = self.selectedItem as? MGalleryVideoItem, item.isFullscreen {
                return
            }
            let item = self.item(at: controller.arrangedObjects.count - 1)
            item.request()
            if let index = self.items.firstIndex(of: item) {
                self.set(index: index, animated: true)
            }
        }
    }
    
    
    
    public func decreaseSpeed() {
        
    }
    
    public func increaseSpeed() {
        
    }
    
    
    public func rotateLeft() {
        guard let item = self.selectedItem else {return}
        item.disableAnimations = true
        
        _ = (item.rotate.get() |> take(1)).start(next: { [weak item] orientation in
            if let orientation = orientation {
                switch orientation {
                case .right:
                    item?.rotate.set(.down)
                case .down:
                    item?.rotate.set(.left)
                default:
                    item?.rotate.set(nil)
                }
            } else {
                item?.rotate.set(.right)
            }
        })
    }
    
    public func set(index:Int, animated:Bool) {
        
        _ = enqueueTransitions()
        
        if queuedTransitions.isEmpty, !self.controller.arrangedObjects.isEmpty {
            let controller = self.controller
            let index = min(max(0,index),controller.arrangedObjects.count - 1)
            
            if animated {
                NSAnimationContext.runAnimationGroup({ (context) in
                    controller.animator().selectedIndex = index
                }) {
                    self.pageControllerDidEndLiveTransition(controller)
                }
            } else {
                let updated = controller.selectedIndex != index
                if controller.selectedIndex != index {
                    controller.selectedIndex = index
                    pageControllerDidEndLiveTransition(controller, force: updated)
                } else if currentController == nil {
                    selectedIndex.set(index)
                    pageControllerDidEndLiveTransition(controller, force: updated)
                }
                currentController = controller.selectedViewController
            }
            
            if items.count > 1, hasInited {
                items[min(max(self.controller.selectedIndex - 1, 0), items.count - 1)].request()
                items[index].request()
                items[min(max(self.controller.selectedIndex + 1, 0), items.count - 1)].request()
            }
        } 
    }
    

    public func pageController(_ pageController: NSPageController, prepare viewController: NSViewController, with object: Any?) {
        if let object = object, let view = viewController.view as? MagnifyView {
            let item = self.item(for: object)
            view.contentSize = item.sizeValue
            view.minMagnify = item.minMagnify
            view.maxMagnify = item.maxMagnify
            
        
            item.size.set(.single(item.sizeValue))
            
            item.view.set(.single(view.contentView))
            
//            smartUpdaterDisposable.set(view.smartUpdaterValue.start(next: { size in
//                item.size.set(.single(size))
//            }))
            
        }
    }
    
    
    public func pageControllerWillStartLiveTransition(_ pageController: NSPageController) {
        lockedTransition = true
        captionPanel?.view._change(opacity: 0)
        startItem = selectedItem
        
        if items.count > 1 {
            items[min(max(pageController.selectedIndex - 1, 0), items.count - 1)].request()
            items[min(max(pageController.selectedIndex + 1, 0), items.count - 1)].request()
        }
    }
    
    public func pageControllerDidEndLiveTransition(_ pageController: NSPageController, force:Bool) {
        let previousView = currentController?.view as? MagnifyView

        if let captionView = captionPanel?.view {
            captionView._change(opacity: 0, animated: captionView.superview != nil, completion: { [weak captionView] completed in
                if completed {
                    captionView?.removeFromSuperview()
                }
            })
        }
        
        
        if startItem !== selectedItem || force {
            startItem?.disappear(for: previousView?.contentView)
            startItem = selectedItem
            
            

            pageController.completeTransition()
            if  let controllerView = pageController.selectedViewController?.view as? GMagnifyView, previousView != controllerView || force {
                controllerView.hideOrShowControls(hasPrev: hasPrev, hasNext: hasNext, animated: !force)
                if hasInited {
                    self.appearSelectedItem(for: controllerView.contentView)
                }
                controllerView.frame = view.focus(contentFrame.size, inset:contentInset)
                magnifyDisposable.set(controllerView.magnifyUpdaterValue.start(next: { [weak self] value in
                    self?.captionPanel?.view.isHidden = value > 1.0
                    self?.livePhotoButton?.view.isHidden = value > 1.0
                }))
                
            }
        }
        
        let item = self.item(at: pageController.selectedIndex)
        let panel: GalleryCaptionPanel? = item.caption != nil || item.photoCaption != nil ? ensureCaptionPanel(context: item.context) : captionPanel
        var captionSize: CGSize?
        var photoCaptionView: NSView?
        if let panel, let text = item.caption {
            text.measure(width: captionWidth(item))
            panel.show(message: text, animated: false)
            captionSize = text.size
        } else if let panel, let caption = item.photoCaption {
            caption.measure(width: captionWidth(item))
            panel.show(photo: caption)
            captionSize = caption.size
            photoCaptionView = panel.view
        }
        if let panel, let captionSize {
            controller.view.addSubview(panel.view)
            panel.view.setFrameSize(GalleryCaptionScroll.panelSize(content: captionSize))
            if photoCaptionView == nil {
                panel.view.centerX(y: 100)
            }
        } else if let panel {
            panel.view.removeFromSuperview()
            panel.clear()
        }
        
        if let photo = item.publicPhoto {
            let current: GalleryPublicPhotoBadge?
            if let badge = self.publicPhotoBadge {
                current = badge
            } else if let badge = GalleryPublicPhotoBadge(context: item.context) {
                current = badge
                self.publicPhotoBadge = badge
                controller.view.addSubview(badge.view)
                badge.onOpen = { [weak self] in
                    self?.gotoLastItem()
                }
                badge.view.layer?.animateAlpha(from: 0, to: 1, duration: 0.2)
            } else {
                current = nil
            }
            current?.update(image: photo.image, peer: photo.peer)
        } else if let badge = self.publicPhotoBadge {
            performSubviewRemoval(badge.view, animated: true)
            self.publicPhotoBadge = nil
        }
        GalleryControlsOverlayLayout.place(badge: publicPhotoBadge?.view, caption: photoCaptionView, in: view, above: controlsView)
        
        if let message = item.entry.message, let adAttribute = message.adAttribute {
            if adButton == nil, !adAttribute.buttonText.isEmpty, let button = GallerySponsoredButton(context: item.context) {
                adButton = button
                controller.view.addSubview(button.view)
            }
            if let button = adButton {
                button.onActivate = { [weak self] in
                    self?.interactions.invokeAd(message.id.peerId, adAttribute)
                }
                button.update(title: adAttribute.buttonText)
                button.view.centerX(y: 30)
            }
        } else {
            removeSponsoredButton()
        }

        if let item = item as? MGalleryPhotoItem, item.isLivePhoto {
            if self.livePhotoButton == nil, let badge = GalleryLivePhotoBadge(context: item.context) {
                self.livePhotoButton = badge
                controller.view.addSubview(badge.view)
                badge.view.layer?.animateAlpha(from: 0, to: 1, duration: 0.25)
            }
            if let badge = self.livePhotoButton {
                badge.onToggle = { [weak item] in item?.toggleLivePlayback() }
                badge.update(isPlaying: item.isLivePlaying)
                livePhotoButtonDisposable.set(item.livePlayingValue.start(next: { [weak badge] isPlaying in
                    badge?.update(isPlaying: isPlaying)
                }))
                let rect = view.focus(item.sizeValue.fitted(contentFrame.size), inset: contentInset)
                badge.view.setFrameOrigin(NSMakePoint(rect.minX + 16, rect.maxY - 10 - badge.view.frame.height))
            }
        } else if let badge = self.livePhotoButton {
            livePhotoButtonDisposable.set(nil)
            performSubviewRemoval(badge.view, animated: true)
            self.livePhotoButton = nil
        }
        
        configureTextAutohide()
    }
    
    private func removeSponsoredButton() {
        if let button = adButton {
            performSubviewRemoval(button.view, animated: true)
            adButton = nil
        }
    }

    private func startLivePhotoHold(_ event: NSEvent) {
        _ = finishLivePhotoHold()
        guard let item = selectedItem as? MGalleryPhotoItem, item.isLivePhoto, !item.isLivePlaybackActive, !hasModals(window) else {
            return
        }
        guard let magnify = controller.selectedViewController?.view as? GMagnifyView, magnify.magnify == 1.0, magnify.recognition?.hasRecognition != true else {
            return
        }
        guard event.locationInWindow.x > 80 && event.locationInWindow.x < window.frame.width - 80 else {
            return
        }
        guard magnify.mouseInContent else {
            return
        }
        let hitTestView = window.contentView?.hitTest(event.locationInWindow)
        if hitTestView is Control || hitTestView is GalleryMessageCaptionBlock {
            return
        }
        if let panel = captionPanel?.view, let hitTestView, hitTestView === panel || hitTestView.isDescendant(of: panel) {
            return
        }
        if let controlsView, let hitTestView, hitTestView.isDescendant(of: controlsView) {
            return
        }
        if let button = adButton?.view, let hitTestView, hitTestView === button || hitTestView.isDescendant(of: button) {
            return
        }
        if let badge = livePhotoButton?.view, let hitTestView, hitTestView === badge || hitTestView.isDescendant(of: badge) {
            return
        }
        if let badge = publicPhotoBadge?.view, let hitTestView, hitTestView === badge || hitTestView.isDescendant(of: badge) {
            return
        }
        livePhotoHoldLocation = event.locationInWindow
        livePhotoHoldTimer = SwiftSignalKit.Timer(timeout: 0.3, repeat: false, completion: { [weak self, weak item] in
            guard let self = self, let item = item else {
                return
            }
            self.livePhotoHoldTimer = nil
            self.livePhotoHoldItem = item
            item.setLivePlayback(true)
        }, queue: .mainQueue())
        livePhotoHoldTimer?.start()
    }
    
    private func cancelPendingLivePhotoHold(_ event: NSEvent) {
        guard let timer = livePhotoHoldTimer, let location = livePhotoHoldLocation else {
            return
        }
        if abs(location.x - event.locationInWindow.x) >= 10 || abs(location.y - event.locationInWindow.y) >= 10 {
            timer.invalidate()
            livePhotoHoldTimer = nil
            livePhotoHoldLocation = nil
        }
    }
    
    private func finishLivePhotoHold() -> Bool {
        livePhotoHoldTimer?.invalidate()
        livePhotoHoldTimer = nil
        livePhotoHoldLocation = nil
        guard let item = livePhotoHoldItem else {
            return false
        }
        livePhotoHoldItem = nil
        item.setLivePlayback(false)
        return true
    }
    
    private func captionWidth(_ item: MGalleryItem) -> CGFloat {
        return min(item.sizeValue.width + 240, min(item.pagerSize.width - 200, 600))
    }

    private func toggleQuoteBlock(_ index: Int) {
        guard let panel = captionPanel, let item = self.selectedItem, let caption = item.caption else {
            return
        }
        let prevSize = panel.contentSize
        caption.toggle(index)
        let dif = caption.size.height - prevSize.height
        panel.fold(to: GalleryCaptionFold.target(base: panel.layoutFrame, delta: dif))
    }
    
    private var currentController:NSViewController?
    
    public func pageControllerDidEndLiveTransition(_ pageController: NSPageController) {
        pageControllerDidEndLiveTransition(pageController, force:false)
        currentController = pageController.selectedViewController
      //  if let view = pageController.view as? MagnifyView {
           // window.makeFirstResponder(view)
       // }
        lockedTransition = false
    }
    
    public func pageController(_ pageController: NSPageController, didTransitionTo object: Any) {
        if pageController.selectedIndex >= 0 && pageController.selectedIndex < pageController.arrangedObjects.count {
            selectedIndex.set(pageController.selectedIndex)
        }
    }
    


    public func pageController(_ pageController: NSPageController, identifierFor object: Any) -> NSPageController.ObjectIdentifier {
        return item(for: object).identifier
    }
    
    
    public var contentFrame:NSRect {
        let rect = NSMakeRect(frame.minX + contentInset.left, frame.minY + contentInset.top, frame.width - contentInset.left - contentInset.right, frame.height - contentInset.top - contentInset.bottom)
        
        return rect
    }
    
    public func pageController(_ pageController: NSPageController, frameFor object: Any?) -> NSRect {
        if let object = object {
            let item = self.item(for: object)
            let size = item.sizeValue
            
            return view.focus(size.fitted(contentFrame.size), inset:self.contentInset)
        }
        return view.bounds
    }
    
    public func pageController(_ pageController: NSPageController, viewControllerForIdentifier identifier: NSPageController.ObjectIdentifier) -> NSViewController {
        if let controller = cache.object(forKey: identifier as AnyObject)   {
            return controller
        } else {
            let controller = NSViewController()
            let item = identifiers[identifier]!
            let view = item.singleView()
            
            let magnify = GMagnifyView(view, contentSize:item.sizeValue, navigation: ensureNavigation(context: item.context), fillFrame: { [weak self] view in
                guard let `self` = self else {return NSZeroRect}
                
                return self.view.focus(self.contentFrame.size, inset: self.contentInset)
            }, prevAction: { [weak self] in
                self?.prev()
            }, nextAction: { [weak self] in
                self?.next()
            }, hasPrev: { [weak self] in
                return self?.hasPrev ?? false
            }, hasNext: { [weak self] in
                return self?.hasNext ?? false
            }, dismiss: { [weak self] in
                if let event = Control.currentInteractionEvent {
                    _ = self?.interactions.dismiss(event)
                }
            })
            magnify.accessibilityText = item.accessibilityText
            magnify.accessibilityIsVideo = item.accessibilityIsVideo
            
            magnify.recognition = GalleryRecognition(item)
            magnify.recognition?.openLink = { [weak self] url in
                self?.interactions.openLink(url)
            }
            
            item.magnify.set(magnify.magnifyUpdaterValue |> deliverOnPrepareQueue)
            controller.view = magnify
            if hasInited {
                item.request()
            }
            magnify.updateStatus(item.status)
            cache.setObject(controller, forKey: identifier as AnyObject)
            
            return controller
        }
    }
    
    
    public var frame:NSRect {
        return view.frame
    }
    
    public var count: Int {
        return controller.arrangedObjects.count
    }
    
    public func item(for object:Any) -> MGalleryItem {
        return object as! MGalleryItem
    }
    
    public func select(by item: MGalleryItem) -> Void {
        if let index = index(for: item), !lockedTransition {
            set(index: index, animated: false)
        }
    }
    
    public func index(for item:MGalleryItem) -> Int? {
        for i in 0 ..< controller.arrangedObjects.count {
            if let _item = controller.arrangedObjects[i] as? MGalleryItem {
                if _item.stableId == item.stableId {
                    return i
                }
            }
        }
        return nil
    }
    
    public func item(at index:Int) -> MGalleryItem {
        return controller.arrangedObjects[index] as! MGalleryItem
    }
    
    public var selectedItem:MGalleryItem? {
        if controller.arrangedObjects.count > 0 {
            return controller.arrangedObjects[controller.selectedIndex] as? MGalleryItem
        }
        return nil
    }
    
    public func copySelectedText() -> Bool {
        if let view = self.controller.selectedViewController?.view as? GMagnifyView {
            if let recognition = view.recognition {
                return recognition.copySelectedText()
            }
        }
        return false
    }
    
    public var selectedText: String? {
        if let view = self.controller.selectedViewController?.view as? GMagnifyView {
            if let recognition = view.recognition {
                return recognition.selectedText
            }
        }
        return nil
    }
    
    public func animateIn( from:@escaping(AnyHashable)->NSView?, completion:(()->Void)? = nil, addAccesoryOnCopiedView:(((AnyHashable?, NSView))->Void)? = nil, addVideoTimebase:(((AnyHashable, NSView))->Void)? = nil, showBackground:(()->Void)? = nil) ->Void {
        
        navigationInstalled = true
        if let navigation = ensureNavigation(context: selectedItem?.context), navigation.view.superview == nil {
            window.contentView?.addSubview(navigation.view)
        }
        captionPanel?.view._change(opacity: 0, animated: false)
        if let selectedView = controller.selectedViewController?.view as? MagnifyView, let item = self.selectedItem {
            item.request()
            lockedTransition = true
            if let oldView = from(item.stableId), let oldWindow = oldView.window, let oldScreen = oldWindow.screen {
                selectedView.isHidden = true
                
                ioDisposabe.set((item.image.get() |> map { $0.value } |> take(1) |> timeout(0.7, queue: Queue.mainQueue(), alternate: .single(.image(nil, nil)))).start(next: { [weak self, weak oldView, weak selectedView] value in
                    
                    
                    if let view = self?.view, let contentInset = self?.contentInset, let contentFrame = self?.contentFrame, let oldView = oldView {
                        let newRect = view.focus(item.sizeValue.fitted(contentFrame.size), inset: contentInset)
                        var oldRect = oldWindow.convertToScreen(oldView.convert(oldView.bounds, to: nil))
                        oldRect.origin = oldRect.origin.offsetBy(dx: -oldScreen.frame.minX, dy: -oldScreen.frame.minY)
                        selectedView?.contentSize = item.sizeValue.fitted(contentFrame.size)
                        
                        let value = value
                        
                        if value.hasValue, let strongSelf = self {
                            self?.animate(oldRect: oldRect, newRect: newRect, newAlphaFrom: 0, newAlphaTo:1, oldAlphaFrom: 1, oldAlphaTo:0, contents: value, oldView: oldView, completion: { [weak strongSelf, weak selectedView] in
                                selectedView?.isHidden = false
                                strongSelf?.hasInited = true
                                strongSelf?.appearSelectedItem(for: selectedView?.contentView)
                                strongSelf?.lockedTransition = false
                            }, stableId: item.stableId, addAccesoryOnCopiedView: addAccesoryOnCopiedView)
                        } else {
                            selectedView?.isHidden = false
                            self?.hasInited = true
                            self?.appearSelectedItem(for: selectedView?.contentView)
                            self?.lockedTransition = false
                        }
                        if let selectedView = selectedView {
                            addVideoTimebase?((item.stableId, selectedView.contentView))
                        }
                    }
                    
                    showBackground?()

                    completion?()

                }))
            } else {
                ioDisposabe.set((item.image.get() |> take(1)).start(next: { [weak self, weak selectedView] image in
                    if let selectedView = selectedView {
                        selectedView.isHidden = false
                        selectedView.swapView(selectedView.contentView)
                        self?.lockedTransition = false
                        self?.hasInited = true
                        self?.appearSelectedItem(for: selectedView.contentView)
                        if let completion = completion {
                            completion()
                            self?.window.applyResponderIfNeeded()
                        }
                    }
                    
                }))
            }
        }
    }
    
    public func animate(oldRect:NSRect, newRect:NSRect, newAlphaFrom:CGFloat, newAlphaTo:CGFloat, oldAlphaFrom:CGFloat, oldAlphaTo:CGFloat, contents:GPreviewValue, oldView:NSView, completion:@escaping ()->Void, stableId: AnyHashable, addAccesoryOnCopiedView:(((AnyHashable?, NSView))->Void)? = nil) {
        
        lockedTransition = true
        
        
        let view = self.view
        
        
        let newView:NSView //

        switch contents {
        case let .image(contents, _):
            newView = NSView(frame: newRect)
            newView.wantsLayer = true
            newView.layer?.contents = contents
        case let .view(view):
            newView = view ?? NSView(frame: newRect)
            newView.frame = newRect
        }
        
        
        let copyView = oldView.copy() as! NSView
        addAccesoryOnCopiedView?((stableId, copyView))

        copyView.frame = NSMakeRect(oldRect.minX, oldRect.minY, oldAlphaFrom == 0 ? newRect.width : oldRect.width, oldAlphaFrom == 0 ? newRect.height : oldRect.height)
        copyView.wantsLayer = true
        view.addSubview(newView)
        view.addSubview(copyView)
        

        
        CATransaction.begin()
        
        let duration:Double = 0.25
        
        let timingFunction: CAMediaTimingFunctionName = .spring
        
        
        
        
        newView.layer?.animatePosition(from: oldRect.origin, to: newRect.origin, duration: duration, timingFunction: timingFunction, removeOnCompletion: false)
        newView.layer?.animateAlpha(from: newAlphaFrom, to: newAlphaTo, duration: duration / 2, timingFunction: timingFunction, removeOnCompletion: false)
        
        
        newView.layer?.animateScaleX(from: oldRect.width / newRect.width, to: 1, duration: duration, timingFunction: timingFunction, removeOnCompletion: false)
        newView.layer?.animateScaleY(from: oldRect.height / newRect.height, to: 1, duration: duration, timingFunction: timingFunction, removeOnCompletion: false)

        
        copyView.layer?.animatePosition(from: oldRect.origin, to: newRect.origin, duration: duration, timingFunction: timingFunction, removeOnCompletion: false)
        copyView.layer?.animateScaleX(from: oldAlphaFrom == 0 ? oldRect.width / newRect.width : 1, to: oldAlphaFrom != 0 ? newRect.width / oldRect.width : 1, duration: duration, timingFunction: timingFunction, removeOnCompletion: false)
        copyView.layer?.animateScaleY(from: oldAlphaFrom == 0 ? oldRect.height / newRect.height : 1, to: oldAlphaFrom != 0 ? newRect.height / oldRect.height : 1, duration: duration, timingFunction: timingFunction, removeOnCompletion: false)

        copyView.layer?.animateAlpha(from: oldAlphaFrom , to: oldAlphaTo, duration: duration, timingFunction: timingFunction, removeOnCompletion: false, completion: { [weak self, weak copyView, weak newView] _ in
            completion()
            self?.lockedTransition = false
            newView?.removeFromSuperview()
            copyView?.removeFromSuperview()
        })
        CATransaction.commit()


    }
    
    public func animateOut( to:@escaping(AnyHashable)->NSView?, completion:(((Bool, AnyHashable?))->Void)? = nil, addAccesoryOnCopiedView:(((AnyHashable?, NSView))->Void)? = nil, addVideoTimebase:(((AnyHashable, NSView))->Void)? = nil) ->Void {
        
        lockedTransition = true
        
        
        captionPanel?.view._change(opacity: 0, animated: true)
        
        if let badge = publicPhotoBadge {
            performSubviewRemoval(badge.view, animated: true)
            self.publicPhotoBadge = nil
        }
        removeSponsoredButton()
        _ = finishLivePhotoHold()
        if let badge = livePhotoButton {
            livePhotoButtonDisposable.set(nil)
            performSubviewRemoval(badge.view, animated: true)
            self.livePhotoButton = nil
        }
        
        if let selectedView = controller.selectedViewController?.view as? MagnifyView, let item = selectedItem {
            selectedView.isHidden = true
            item.disappear(for: selectedView.contentView)
            if let oldView = to(item.stableId), let window = oldView.window, let screen = window.screen {
                var newRect = window.convertToScreen(oldView.convert(oldView.bounds, to: nil))
                newRect.origin = newRect.origin.offsetBy(dx: -screen.frame.minX, dy: -screen.frame.minY)
                let oldRect = view.focus(item.sizeValue.fitted(contentFrame.size), inset:contentInset)
                
                ioDisposabe.set((item.image.get() |> map { $0.value } |> take(1) |> timeout(0.1, queue: Queue.mainQueue(), alternate: .single(.image(nil, nil)))).start(next: { [weak self, weak item] value in
                    if let item = item {
                        self?.animate(oldRect: oldRect, newRect: newRect, newAlphaFrom: 1, newAlphaTo:0, oldAlphaFrom: 0, oldAlphaTo: 1, contents: value, oldView: oldView, completion: { [weak item] in
                            if let item = item {
                                completion?((true, item.stableId))
                            }
                        }, stableId: item.stableId, addAccesoryOnCopiedView: addAccesoryOnCopiedView)
                    }
                }))
                
                addVideoTimebase?((item.stableId, selectedView.contentView))


            } else {
                view._change(opacity: 0, completion: { (_) in
                    completion?((false, item.stableId))
                })
            }
        } else {
            view._change(opacity: 0, completion: { (_) in
                completion?((false, nil))
            })
        }
    }
    
    public var recognition: GalleryRecognition? {
        return (self.controller.selectedViewController?.view as? GMagnifyView)?.recognition
    }
    
    deinit {
        window.removeAllHandlers(for: self)
        ioDisposabe.dispose()
        autohideTextDisposable.dispose()
        magnifyDisposable.dispose()
        indexDisposable.dispose()
        livePhotoButtonDisposable.dispose()
        livePhotoHoldTimer?.invalidate()
        cache.removeAllObjects()
    }

}

#if DEBUG
extension GalleryPageController {
    static func labRestoreTemplateImageCache() {
        let selector = NSSelectorFromString("_updateTemplateImageCache")
        guard let original = class_getInstanceMethod(NSPageController.self, selector) else {
            return
        }
        class_replaceMethod(PageController.self, selector, method_getImplementation(original), method_getTypeEncoding(original))
    }

    private func labPageControllerIvar(_ name: String) -> NSDictionary? {
        guard let ivar = class_getInstanceVariable(NSPageController.self, name) else {
            return nil
        }
        return object_getIvar(self.controller, ivar) as? NSDictionary
    }

    var labTemplateImageCount: Int {
        return self.labPageControllerIvar("_templateCache")?.count ?? 0
    }

    var labReusableViewControllerCount: Int {
        guard let queue = self.labPageControllerIvar("_reuseQueue") else {
            return 0
        }
        var count = 0
        for value in queue.allValues {
            if let set = value as? NSSet {
                count += set.count
            } else if let array = value as? NSArray {
                count += array.count
            } else {
                count += 1
            }
        }
        return count
    }
}
#endif

