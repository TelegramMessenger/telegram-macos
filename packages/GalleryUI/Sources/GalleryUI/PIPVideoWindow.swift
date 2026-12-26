import InputDataUI; import LoomUI; import FoundationUtils; import Colors; import PlatformServices
import Foundation
import SwiftSignalKit
import MediaPlayerCore
import Postbox
import TelegramCore

public enum PictureInPictureControlMode {
    case normal
    case pip
}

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
        let minSize = control.view.frame.size.aspectFilled(CGSize(width: 120, height: 120))
        let size = item.notFittedSize.aspectFilled(CGSize(width: 250, height: 250)).aspectFilled(minSize)
        videoSize = size
        restoreRect = CGRect(origin: origin, size: control.view.frame.size)
        self.item = item
        let frame = CGRect(origin: origin, size: size)
        self.panel = panel
        panel.setFrame(frame)
        events = Hosts.current.popupWindow(frame)
        let host = stage.view
        host.frame = CGRect(origin: .zero, size: size)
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
            let messageView = item.context.account.postbox.messageView(message.id) |> deliverOnMainQueue
            lookAtMessageDisposable.set(messageView.start(next: { [weak self] view in
                if view.message == nil {
                    self?.hide()
                }
            }))
        }

        rotateDisposable.set((item.rotate.get() |> deliverOnMainQueue).start(next: { [weak self] orientation in
            self?.updateQuarterTurn(orientation?.isQuarterTurn == true)
        }))

        self.control.setMode(.pip)
    }

    private func isFilm(at point: CGPoint) -> Bool {
        let host = panel.host(at: point)
        if panel.isManagedBySystem, let page = host as? LoomView { return !page.hasControl(at: page.point(point, fromHost: nil)) }
        return host is MediaPlayerView
    }

    private func updateQuarterTurn(_ quarter: Bool) {
        guard quarter != isQuarterTurn else { return }
        isQuarterTurn = quarter
        videoSize = CGSize(width: videoSize.height, height: videoSize.width)
        guard panel.isVisible, let screen = Platform.current.screens.main else { return }
        updateSizeLimits(for: screen)
        panel.glide(to: pipRotatedFrame(panel.frame))
    }

    func hide(animated: Bool = true) {
        if animated {
            LoomHostMotion.host.play("fade", [1, 0, 0.1, "linear"], [.hold("fade", on: stage.view.layer)])
            let frame = panel.frame
            panel.glide(to: CGRect(x: frame.midX, y: frame.midY, width: 0, height: 0))
        }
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
            control.didExit()
        }
    }

    func openGallery() {
        panel.glide(to: restoreRect)
        hide(animated: false)
        showGalleryFromPip(item: item, gallery: viewer)
    }

    deinit {
        lookAtMessageDisposable.dispose()
        rotateDisposable.dispose()
        if control.isPictureInPicture {
            control.pause()
        }
        self.control.setMode(.normal)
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
        let screens = Platform.current.screens
        if let screen = screens.screen(for: viewer.window.screenFrame(viewer.window.frame)) ?? screens.main {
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

func pausepip() {
    guard let window, window.control.isPlaying() else { return }
    window.control.pause()
    window.forcePaused = true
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
