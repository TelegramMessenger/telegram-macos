import InputDataUI; import LoomUI; import FoundationUtils; import Colors; import PlatformServices
import Foundation
import SwiftSignalKit
import MediaPlayerCore
import TelegramCore

private final class PictureInPictureSession {
    private let panel: PlatformAuxiliaryWindow
    private let events: HandlerWindow
    private let stage = LoomLayerSlot(interactive: true)
    let control: SVideoController
    private var videoSize: CGSize
    private let restoreRect: CGRect
    private var isQuarterTurn = false
    private let rotateDisposable = MetaDisposable()
    var forcePaused = false
    private let item: MGalleryItem
    let viewer: GalleryViewer
    private var eventLocalMonitor: PlatformObservation?
    private var eventGlobalMonitor: PlatformObservation?
    private let lookAtMessageDisposable = MetaDisposable()

    init(_ control: SVideoController, panel: PlatformAuxiliaryWindow, item: MGalleryItem, viewer: GalleryViewer, origin: CGPoint) {
        self.viewer = viewer
        self.control = control
        videoSize = item.notFittedSize
        restoreRect = CGRect(origin: origin, size: control.view.frame.size)
        self.item = item
        self.panel = panel
        panel.setFrame(restoreRect)
        events = Hosts.current.popupWindow(restoreRect)
        let host = stage.view
        host.frame = CGRect(origin: .zero, size: restoreRect.size)
        host.layer?.cornerRadius = 4
        if #available(macOS 10.15, *) { host.layer?.cornerCurve = .continuous }
        panel.content = host
        control.view.frame = host.bounds
        host.addSubview(control.view)
        stage.onResize = { [weak host, weak video = control.view] _ in
            if let host, let video, video.superview === host { video.frame = host.bounds }
        }
        control.floating = (panel, events)
        panel.onClose = { [weak self] in self?.didDismiss() }
        let cursorEvents: [PlatformEventKind] = [.mouseMoved, .mouseEntered]
        for event in cursorEvents {
            events.set(event, with: self, priority: .low) { _ in
                Platform.current.cursor.set(.arrow)
                return .invoked
            }
        }

        events.set(.mouseExited, with: self, priority: .low) { _ in .invoked }

        events.set(.mouseDown, with: self, priority: .low) { [weak self] event in
            if let self, event.clickCount == 2,
               Platform.current.application.windowHit(at: Platform.current.input.mouseLocation)?.window === self.panel,
               self.isFilm(at: event.locationInWindow) {
                self.hide()
            }
            return .invoked
        }

        events.set(.mouseUp, with: self, priority: .low) { [weak self] _ in
            self?.findAndMoveToCorner()
            return .rejected
        }

        let tracked = cursorEvents + [.mouseExited, .mouseDown, .mouseUp]
        let mask = tracked.reduce(UInt64(0)) { $0 | DesktopInputEvent.mask(for: $1) }
        let forward: (PlatformInputEvent) -> Void = { [weak events] in events?.sendEvent($0) }
        eventLocalMonitor = Platform.current.input.monitorLocal(mask: mask) { event in
            forward(event)
            return event
        }
        eventGlobalMonitor = Platform.current.input.monitorGlobal(mask: mask, handler: forward)

        if let message = item.entry.message {
            let stored = item.context.engine.data.subscribe(TelegramEngine.EngineData.Item.Messages.Message(id: message.id)) |> deliverOnMainQueue
            lookAtMessageDisposable.set(stored.start(next: { [weak self] message in
                if message == nil {
                    self?.hide()
                }
            }))
        }

        rotateDisposable.set((item.rotate.get() |> deliverOnMainQueue).start(next: { [weak self] orientation in
            self?.updateQuarterTurn(orientation?.isQuarterTurn == true)
        }))

        self.control.setPipMode(true)
    }

    private func isFilm(at point: CGPoint) -> Bool {
        let host = panel.host(at: point)
        if panel.isManagedBySystem, let page = host as? any LoomPageView { return page.interactiveRegion(at: page.point(point, fromHost: nil)) == nil }
        return host is MediaPlayerView
    }

    private func updateQuarterTurn(_ quarter: Bool) {
        guard quarter != isQuarterTurn else { return }
        isQuarterTurn = quarter
        videoSize = CGSize(width: videoSize.height, height: videoSize.width)
        guard panel.isVisible, let screen = panel.monitor else { return }
        updateSizeLimits(for: screen)
        panel.glide(to: pipRotatedFrame(panel.frame))
    }

    func hide() {
        LoomKeyframePlayer.host.play("fade", [1, 0, 0.1, "linear"], [.hold("fade", on: stage.view.layer)])
        let frame = panel.frame
        panel.glide(to: CGRect(x: frame.midX, y: frame.midY, width: 0, height: 0))
        panel.hide()
    }

    private func didDismiss() {
        panel.onClose = nil
        control.floating = nil
        events.removeAllHandlers(for: self)
        eventLocalMonitor?.cancel()
        eventGlobalMonitor?.cancel()
        if window === self { window = nil }
        if control.isPictureInPicture {
            control.pause()
            control.deactivateMediaControls()
        }
    }

    func openGallery() {
        (item as? MGalleryVideoItem)?.pausedOnPipReturn = !forcePaused && !control.isPlaying()
        viewer.isReached.set(false)
        panel.makeWay(for: viewer.window, landing: restoreRect, while: { [viewer] in GalleryUI.viewer === viewer }) { [viewer] in viewer.isReached.set(true) }
        if GalleryUI.viewer?.window.isPutAway == true { closeGalleryViewer(false) }
        if GalleryUI.viewer == nil { viewer.show(ignoreStableId: item.stableId) }
    }

    deinit {
        lookAtMessageDisposable.dispose()
        rotateDisposable.dispose()
        if control.isPictureInPicture {
            control.pause()
        }
        self.control.setPipMode(false)
    }

    private func findAndMoveToCorner() {
        guard let visible = panel.visibleScreenFrame.map(panel.screenFrame) else { return }
        let frame = panel.screenFrame(pipAdjustedFrame(panel.screenFrame(panel.frame), in: visible))
        if frame != panel.frame { panel.glide(to: frame) }
    }

    private func updateSizeLimits(for screen: PlatformScreen) {
        let limit = screen.frame.width * 0.3
        let bounds = CGSize(width: limit, height: limit)
        panel.aspectRatio = videoSize.fitted(bounds)
        panel.minimumContentSize = videoSize.aspectFitted(bounds).aspectFilled(CGSize(width: 120, height: 120))
        panel.maximumContentSize = videoSize.aspectFitted(screen.frame.size)
    }

    func show() {
        if panel.isManagedBySystem { takeCorner() }
        panel.show(makingKey: true)
        if !panel.isManagedBySystem { takeCorner() }
    }

    private func takeCorner() {
        if let screen = viewer.window.monitor {
            let limit = min(screen.frame.width * 0.3, 250)
            let initialSize = videoSize.aspectFilled(CGSize(width: limit, height: limit))
            updateSizeLimits(for: screen)
            let origin = pipOrigin(in: screen.frame, size: initialSize)
            panel.glide(to: panel.screenFrame(CGRect(origin: origin, size: initialSize)))
        }
    }
}

private var window: PictureInPictureSession?

public var hasPictureInPicture: Bool {
    return window != nil
}

func showPipVideo(control: SVideoController, panel: PlatformAuxiliaryWindow, viewer: GalleryViewer, item: MGalleryItem, origin: CGPoint) {
    closePipVideo()
    window = PictureInPictureSession(control, panel: panel, item: item, viewer: viewer, origin: origin)
    window?.show()
}

func exitPictureInPicture() {
    window?.openGallery()
}

@discardableResult func pausepip() -> Bool {
    guard let window, window.control.isPlaying() else { return false }
    window.control.pause()
    window.forcePaused = true
    return true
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
