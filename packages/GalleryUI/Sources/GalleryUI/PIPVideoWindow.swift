import LoomAppKit; import FoundationUtils; import Colors; import PlatformServices
import AVKit
import SwiftSignalKit
import MediaPlayerCore
import Postbox
import TelegramCore

public enum PictureInPictureControlMode {
    case normal
    case pip
}

private final class PictureInPictureContentView: NSView {
    private weak var __window: Window?

    init(frame: NSRect, window: Window) {
        __window = window
        super.init(frame: frame)
        wantsLayer = true
        layer?.masksToBounds = true
        if #available(macOS 10.15, *) {
            layer?.cornerCurve = .continuous
        }
    }

    required init?(coder decoder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var isFlipped: Bool { true }

    override var window: NSWindow? { __window }

    override var mouseDownCanMoveWindow: Bool { true }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

fileprivate class ModernPictureInPictureVideoWindow: NSPanel {
    private let saver: WindowSaver
    fileprivate let __window: Window
    fileprivate let control: SVideoController
    private var videoSize: NSSize
    private let restoreRect: NSRect
    private var isQuarterTurn: Bool = false
    private let rotateDisposable = MetaDisposable()
    fileprivate var forcePaused: Bool = false
    fileprivate let item: MGalleryItem
    fileprivate let viewer: GalleryViewer
    fileprivate var eventLocalMonitor: PlatformObservation?
    fileprivate var eventGlobalMonitor: PlatformObservation?
    private var hideAnimated: Bool = true
    private let lookAtMessageDisposable = MetaDisposable()
    init(_ control: SVideoController, item: MGalleryItem, viewer: GalleryViewer, origin: NSPoint) {
        self.viewer = viewer
        self.control = control
        let minSize = control.view.frame.size.aspectFilled(NSMakeSize(120, 120))
        let size = item.notFittedSize.aspectFilled(NSMakeSize(250, 250)).aspectFilled(minSize)
        let newRect = NSMakeRect(origin.x, origin.y, size.width, size.height)
        self.videoSize = size
        self.restoreRect = NSMakeRect(origin.x, origin.y, control.view.frame.width, control.view.frame.height)
        self.item = item
        __window = Window(contentRect: newRect, styleMask: [.resizable], backing: .buffered, defer: true)
        __window.name = "pip"
        self.saver = .find(for: __window)
        __window.setFrame(NSMakeRect(3000, 3000, saver.rect.width, saver.rect.height), display: true)
        super.init(contentRect: newRect, styleMask: [.resizable, .nonactivatingPanel], backing: .buffered, defer: true)

        self.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary];

        let view = PictureInPictureContentView(frame: bounds, window: __window)
        self.contentView = view

        self.contentView?.layer?.cornerRadius = 4;

        self.backgroundColor = .clear;
        control.view.frame = NSMakeRect(0, 0, newRect.width, newRect.height)
        contentView?.addSubview(control.view)

        let cursorEvents: [PlatformEventKind] = [.mouseMoved, .mouseEntered]
        for event in cursorEvents {
            __window.set(mouseHandler: { _ in
                Platform.current.cursor.set(.arrow)
                return .invoked
            }, with: self, for: event, priority: .low)
        }

        __window.set(mouseHandler: { event -> KeyHandlerResult in
            return .invoked
        }, with: self, for: .mouseExited, priority: .low)

        __window.set(mouseHandler: { [weak self] event -> KeyHandlerResult in
            if event.clickCount == 2, let strongSelf = self {
                let inner = strongSelf.control.view.convert(event.locationInWindow, from: nil)                
                if Platform.current.application.windowHit(at: Platform.current.input.mouseLocation)?.window === strongSelf, strongSelf.control.view.hitTest(inner) is MediaPlayerView {
                    strongSelf.hide()
                }
            }
            return .invoked
        }, with: self, for: .mouseDown, priority: .low)

        __window.set(mouseHandler: { [weak self] event -> KeyHandlerResult in
            self?.findAndMoveToCorner()
            return .rejected
        }, with: self, for: .mouseUp, priority: .low)

        self.level = .modalPanel
        self.isMovableByWindowBackground = true

        let trackedEvents: NSEvent.EventTypeMask = [.mouseMoved, .mouseEntered, .mouseExited, .leftMouseDown, .leftMouseUp]
        let forwardEvent: (PlatformInputEvent) -> Void = { [weak self] event in
            (event as? NSEvent).map { self?.__window.sendEvent($0) }
        }
        eventLocalMonitor = Platform.current.input.monitorLocal(matching: trackedEvents, handler: { event in
            forwardEvent(event)
            return event
        })
        eventGlobalMonitor = Platform.current.input.monitorGlobal(matching: trackedEvents, handler: forwardEvent)

        if let message = item.entry.message {
            let messageView = item.context.account.postbox.messageView(message.id) |> deliverOnMainQueue
            lookAtMessageDisposable.set(messageView.start(next: { [weak self] view in
                if view.message == nil {
                    self?.hideAnimated = true
                    self?.hide()
                }
            }))
        }

        rotateDisposable.set((item.rotate.get() |> deliverOnMainQueue).start(next: { [weak self] orientation in
            self?.updateQuarterTurn(orientation?.isQuarterTurn == true)
        }))

        self.control.setMode(.pip)
    }

    private func updateQuarterTurn(_ quarter: Bool) {
        guard quarter != isQuarterTurn else { return }
        isQuarterTurn = quarter
        videoSize = NSMakeSize(videoSize.height, videoSize.width)
        guard isVisible, let screen = Platform.current.screens.main else { return }
        updateSizeLimits(for: screen)
        let current = self.frame
        let size = NSMakeSize(current.height, current.width)
        let origin = NSMakePoint(current.midX - size.width / 2, current.midY - size.height / 2)
        self.setFrame(NSMakeRect(origin.x, origin.y, size.width, size.height), display: true, animate: true)
    }

    func hide() {
        if hideAnimated {
            contentView?._change(opacity: 0, animated: true, duration: 0.1, timingFunction: .linear)
            setFrame(NSMakeRect(frame.minX + (frame.width - 0) / 2, frame.minY + (frame.height - 0) / 2, 0, 0), display: true, animate: true)
        }

        orderOut(nil)
        __window.removeAllHandlers(for: self)
        eventLocalMonitor?.cancel()
        eventGlobalMonitor?.cancel()
    }

    override func orderOut(_ sender: Any?) {
        super.orderOut(sender)
        window = nil
        if control.isPictureInPicture {
            control.pause()
            control.didExit()
        }
    }

    func openGallery() {
        setFrame(restoreRect, display: true, animate: true)
        hideAnimated = false
        hide()
        showGalleryFromPip(item: item, gallery: viewer)
    }

    deinit {
        lookAtMessageDisposable.dispose()
        rotateDisposable.dispose()
        if control.isPictureInPicture {
            control.pause()
        }
        self.control.setMode(.normal)
        NotificationCenter.default.removeObserver(self)
    }

    override func animationResizeTime(_ newFrame: NSRect) -> TimeInterval { 0.2 }

    private func findAndMoveToCorner() {
        guard let screen else { return }
        let visible = screen.visibleFrame
        let point = frame.offsetBy(dx: -visible.minX, dy: -visible.minY)
        var adjusted = frame
        if point.maxX > screen.frame.width && point.minX < screen.frame.width {
            adjusted.origin.x = visible.maxX - adjusted.width - 30
        }
        if point.minY < 0 {
            adjusted.origin.y = visible.minY + 30
        }
        if point.minX < 0 {
            adjusted.origin.x = visible.minX + 30
        }
        setFrame(adjusted, display: true, animate: true)
    }

    override var isResizable: Bool { true }
    override func setFrame(_ frameRect: NSRect, display flag: Bool, animate animateFlag: Bool) {
        super.setFrame(frameRect, display: flag, animate: animateFlag)
        saver.rect = frameRect
        saver.save()
    }

    private func updateSizeLimits(for screen: PlatformScreen) {
        let limit = screen.frame.width * 0.3
        let bounds = NSMakeSize(limit, limit)
        aspectRatio = videoSize.fitted(bounds)
        minSize = videoSize.aspectFitted(bounds).aspectFilled(NSMakeSize(120, 120))
        maxSize = videoSize.aspectFitted(screen.frame.size)
    }

    override func makeKeyAndOrderFront(_ sender: Any?) {
        super.makeKeyAndOrderFront(sender)
        if let screen = Platform.current.screens.main {
            let limit = min(screen.frame.width * 0.3, 250)
            let initialSize = videoSize.aspectFilled(NSMakeSize(limit, limit))
            updateSizeLimits(for: screen)
            let origin = pipOrigin(in: screen.frame, size: initialSize)
            setFrame(NSRect(origin: origin, size: initialSize), display: true, animate: true)
        }
    }
}

func pipOrigin(in screen: NSRect, size: NSSize) -> NSPoint {
    return NSMakePoint(screen.maxX - size.width - 30, screen.maxY - size.height - 50)
}

private var window: ModernPictureInPictureVideoWindow?

public var hasPictureInPicture: Bool {
    return window != nil
}

func showPipVideo(control: SVideoController, viewer: GalleryViewer, item: MGalleryItem, origin: NSPoint) {
    closePipVideo()
    window = ModernPictureInPictureVideoWindow(control, item: item, viewer: viewer, origin: origin)
    window?.makeKeyAndOrderFront(nil)
}

func exitPictureInPicture() {
    window?.openGallery()
}

func pausepip() {
    guard let window, window.control.isPlaying() else { return }
    window.control.pause()
    window.forcePaused = true
}

func shouldResumePip(forcePaused: Bool, isPlaying: Bool) -> Bool {
    return forcePaused && !isPlaying
}

func playPipIfNeeded() {
    if let window, shouldResumePip(forcePaused: window.forcePaused, isPlaying: window.control.isPlaying()) {
        window.control.play()
        window.forcePaused = false
    }
}

public func closePipVideo() {
    guard let window else { return }
    window.hide()
    window.control.pause()
}

public func closePipVideo(accountId: AccountRecordId) {
    if window?.viewer.accountId == accountId { closePipVideo() }
}
